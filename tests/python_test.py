#!/usr/bin/env python3
"""Unit tests for src/audit.py, src/security.py and src/report.py.

Uses only the standard library's unittest — the project's "no external
dependencies" rule applies to contributors too, so `python3 tests/python_test.py`
works on a stock Mac with no pip install step.

Nothing here shells out to a real package manager: `audit.sh` is monkeypatched
and every filesystem fixture lives in a TemporaryDirectory.
"""
import importlib.util
import io
import os
import sys
import tempfile
import time
import unittest
from contextlib import redirect_stdout
from pathlib import Path

SRC = Path(__file__).resolve().parent.parent / "src"


def load(name):
    """Import a src/*.py module by path (they're scripts, not a package)."""
    spec = importlib.util.spec_from_file_location(name, SRC / f"{name}.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


audit = load("audit")
security = load("security")
report = load("report")


class HistoryParsing(unittest.TestCase):
    """audit.history_commands — the basis of every 'unused' verdict."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)
        self._old_home = os.environ.get("HOME")
        os.environ["HOME"] = str(self.home)

    def tearDown(self):
        if self._old_home is not None:
            os.environ["HOME"] = self._old_home
        self.tmp.cleanup()

    def write_zsh(self, text):
        (self.home / ".zsh_history").write_text(text)

    def test_extended_history_honors_timestamps(self):
        now = int(time.time())
        old = now - 200 * 86400
        self.write_zsh(f": {now}:0;ripgrep --files\n: {old}:0;ancienttool --help\n")
        cmds = audit.history_commands(days=90)
        self.assertIn("ripgrep", cmds)
        self.assertNotIn("ancienttool", cmds, "entries older than the window must drop out")

    def test_plain_lines_without_timestamps_are_kept(self):
        self.write_zsh("undatedtool run\n")
        self.assertIn("undatedtool", audit.history_commands(days=90))

    def test_splits_on_pipes_and_operators(self):
        now = int(time.time())
        self.write_zsh(f": {now}:0;cat f | jq .name && bat f\n")
        cmds = audit.history_commands(days=90)
        for expected in ("cat", "jq", "bat"):
            self.assertIn(expected, cmds)

    def test_reduces_paths_to_basenames(self):
        now = int(time.time())
        self.write_zsh(f": {now}:0;/opt/homebrew/bin/ffmpeg -i in.mov\n")
        self.assertIn("ffmpeg", audit.history_commands(days=90))

    def test_missing_history_files_are_not_fatal(self):
        self.assertEqual(audit.history_commands(days=90), set())

    def test_bash_history_is_read_too(self):
        (self.home / ".bash_history").write_text("legacytool --version\n")
        self.assertIn("legacytool", audit.history_commands(days=90))


class FormulaBinaries(unittest.TestCase):
    """audit.formula_binaries — decides whether a formula is auditable at all."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.prefix = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def make_formula(self, name, executables=(), plain_files=()):
        d = self.prefix / "opt" / name / "bin"
        d.mkdir(parents=True)
        for exe in executables:
            p = d / exe
            p.write_text("#!/bin/sh\n")
            p.chmod(0o755)
        for f in plain_files:
            (d / f).write_text("data")

    def test_lists_executables(self):
        self.make_formula("ripgrep", executables=["rg"])
        self.assertEqual(audit.formula_binaries(str(self.prefix), "ripgrep"), ["rg"])

    def test_ignores_non_executable_files(self):
        self.make_formula("weird", executables=["real"], plain_files=["README"])
        self.assertEqual(audit.formula_binaries(str(self.prefix), "weird"), ["real"])

    def test_library_only_formula_reports_nothing(self):
        # No opt/<name> directory at all — a headers-only library.
        self.assertEqual(audit.formula_binaries(str(self.prefix), "libfoo"), [])

    def test_strips_tap_prefix(self):
        self.make_formula("mytool", executables=["mytool"])
        self.assertEqual(
            audit.formula_binaries(str(self.prefix), "someorg/tap/mytool"), ["mytool"]
        )

    def test_reads_sbin_as_well_as_bin(self):
        d = self.prefix / "opt" / "netthing" / "sbin"
        d.mkdir(parents=True)
        p = d / "netd"
        p.write_text("#!/bin/sh\n")
        p.chmod(0o755)
        self.assertEqual(audit.formula_binaries(str(self.prefix), "netthing"), ["netd"])


class NpmGlobalParsing(unittest.TestCase):
    """audit.npm_globals — parses `npm ls -g --parseable` output."""

    def run_with(self, output):
        original = audit.sh
        audit.sh = lambda *a, **k: output
        try:
            return audit.npm_globals()
        finally:
            audit.sh = original

    def test_extracts_package_names(self):
        out = (
            "/opt/homebrew/lib\n"
            "/opt/homebrew/lib/node_modules/npm\n"
            "/opt/homebrew/lib/node_modules/typescript\n"
        )
        self.assertEqual(self.run_with(out), ["npm", "typescript"])

    def test_handles_scoped_packages(self):
        out = "/x/node_modules/@anthropic-ai/claude-code\n"
        self.assertEqual(self.run_with(out), ["@anthropic-ai/claude-code"])

    def test_empty_output(self):
        self.assertEqual(self.run_with(""), [])


class AuditReporting(unittest.TestCase):
    """The end-to-end shape of audit.py's output."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name) / "home"
        self.home.mkdir()
        self.prefix = Path(self.tmp.name) / "brew"
        self._old_home = os.environ.get("HOME")
        os.environ["HOME"] = str(self.home)
        self._orig_sh, self._orig_have = audit.sh, audit.have

    def tearDown(self):
        audit.sh, audit.have = self._orig_sh, self._orig_have
        if self._old_home is not None:
            os.environ["HOME"] = self._old_home
        self.tmp.cleanup()

    def stub_brew(self, leaves):
        def fake_sh(*args, **kwargs):
            if args[:2] == ("brew", "--prefix"):
                return str(self.prefix) + "\n"
            if args[:2] == ("brew", "leaves"):
                return "\n".join(leaves) + "\n"
            return ""
        audit.sh = fake_sh
        audit.have = lambda cmd: cmd == "brew"

    def make_formula(self, name, exe):
        d = self.prefix / "opt" / name / "bin"
        d.mkdir(parents=True)
        p = d / exe
        p.write_text("#!/bin/sh\n")
        p.chmod(0o755)

    def capture(self, summary):
        audit.SUMMARY = summary
        buf = io.StringIO()
        with redirect_stdout(buf):
            audit.main()
        return buf.getvalue()

    def test_flags_a_formula_whose_binary_was_never_run(self):
        self.make_formula("ripgrep", "rg")
        self.stub_brew(["ripgrep"])
        out = self.capture(summary=False)
        self.assertIn("brew uninstall ripgrep", out)
        self.assertIn("rg", out)

    def test_does_not_flag_a_formula_whose_binary_was_used(self):
        (self.home / ".zsh_history").write_text(f": {int(time.time())}:0;rg pattern\n")
        self.make_formula("ripgrep", "rg")
        self.stub_brew(["ripgrep"])
        out = self.capture(summary=False)
        self.assertNotIn("brew uninstall ripgrep", out)

    def test_library_only_formulas_are_never_flagged(self):
        # openssl@3 exposes no bin/ here — it must be skipped, not suggested.
        self.stub_brew(["openssl@3"])
        out = self.capture(summary=False)
        self.assertNotIn("brew uninstall", out)
        self.assertIn("nothing to suggest", out)

    def test_known_indirect_tools_are_excluded(self):
        self.make_formula("pipx", "pipx")
        self.stub_brew(["pipx"])
        out = self.capture(summary=False)
        self.assertNotIn("brew uninstall pipx", out)

    def test_summary_mode_prints_counts_not_commands(self):
        self.make_formula("ripgrep", "rg")
        self.stub_brew(["ripgrep"])
        out = self.capture(summary=True)
        self.assertIn("1 brew CLIs not run", out)
        self.assertNotIn("brew uninstall", out)

    def test_output_always_warns_that_this_is_a_heuristic(self):
        self.make_formula("ripgrep", "rg")
        self.stub_brew(["ripgrep"])
        out = self.capture(summary=False)
        self.assertIn("heuristics", out)

    def test_vscode_extensions_are_counted_but_never_flagged(self):
        ext = self.home / ".vscode" / "extensions" / "ms-python.python-2024.1"
        ext.mkdir(parents=True)
        self.stub_brew([])
        out = self.capture(summary=False)
        self.assertIn("1 extension(s) installed", out)
        self.assertNotIn("uninstall", out)


class SecurityScanning(unittest.TestCase):
    """security.py — CVE extraction from a run's logs."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.run_dir = Path(self.tmp.name)
        (self.run_dir / "logs").mkdir()

    def tearDown(self):
        self.tmp.cleanup()

    def log(self, name, text):
        (self.run_dir / "logs" / f"{name}.log").write_text(text)

    def capture(self):
        buf = io.StringIO()
        old = sys.argv
        sys.argv = ["security.py", str(self.run_dir)]
        try:
            with redirect_stdout(buf):
                security.main()
        finally:
            sys.argv = old
        return buf.getvalue()

    def test_finds_and_attributes_a_cve(self):
        self.log("brew_formulas", "Upgrading ffmpeg (CVE-2026-1234)")
        out = self.capture()
        self.assertIn("brew_formulas", out)
        self.assertIn("CVE-2026-1234", out)

    def test_silent_when_no_cve_present(self):
        self.log("npm", "changed 3 packages")
        self.assertEqual(self.capture().strip(), "")

    def test_deduplicates_and_uppercases(self):
        self.log("brew", "cve-2026-1234 ... CVE-2026-1234 ... cve-2026-9999")
        out = self.capture()
        self.assertEqual(out.count("CVE-2026-1234"), 1)
        self.assertIn("CVE-2026-9999", out)
        self.assertNotIn("cve-2026", out)

    def test_no_logs_directory_is_not_fatal(self):
        empty = tempfile.TemporaryDirectory()
        sys.argv = ["security.py", empty.name]
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = security.main()
        self.assertEqual(rc, 0)
        empty.cleanup()

    def test_rejects_malformed_cve_ids(self):
        self.log("brew", "CVE-20-1 and CVE-2026-12 are not valid ids")
        self.assertEqual(self.capture().strip(), "")


class ReportBuilding(unittest.TestCase):
    """report.py — the markdown artifact."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.run_dir = Path(self.tmp.name) / "run"
        (self.run_dir / "logs").mkdir(parents=True)
        self.out = Path(self.tmp.name) / "out" / "report.md"

    def tearDown(self):
        self.tmp.cleanup()

    def build(self, rows=(), logs=()):
        if rows:
            (self.run_dir / "results.tsv").write_text(
                "".join("\t".join(r) + "\n" for r in rows)
            )
        for name, text in logs:
            (self.run_dir / "logs" / f"{name}.log").write_text(text)
        sys.argv = [
            "report.py", str(self.run_dir), str(self.out), "2026-08-10 09:42", "2m 14s"
        ]
        rc = report.main()
        self.assertEqual(rc, 0)
        return self.out.read_text()

    def test_writes_summary_table_rows(self):
        body = self.build(rows=[("brew_formulas", "brew formulas", "ok", "4 updated")])
        self.assertIn("| brew formulas | ✅ ok | 4 updated |", body)

    def test_includes_header_metadata(self):
        body = self.build(rows=[("gh", "gh extensions", "ok", "already latest")])
        self.assertIn("# Tool Update Report — 2026-08-10 09:42", body)
        self.assertIn("2m 14s", body)

    def test_creates_missing_output_directory(self):
        self.build(rows=[("gh", "gh extensions", "ok", "fine")])
        self.assertTrue(self.out.exists())

    def test_security_section_says_so_when_clean(self):
        body = self.build(rows=[("gh", "gh extensions", "ok", "fine")])
        self.assertIn("_No CVE-tagged changes detected in this run._", body)

    def test_security_section_lists_cves(self):
        body = self.build(
            rows=[("brew_formulas", "brew formulas", "ok", "1 updated")],
            logs=[("brew_formulas", "patched CVE-2026-1234")],
        )
        self.assertIn("**brew_formulas**: CVE-2026-1234", body)

    def test_embeds_logs_in_collapsible_blocks(self):
        body = self.build(logs=[("npm", "changed 3 packages")])
        self.assertIn("<details><summary><code>npm</code> log</summary>", body)
        self.assertIn("changed 3 packages", body)

    def test_truncates_long_logs_and_marks_it(self):
        body = self.build(logs=[("brew", "x" * (report.LOG_TAIL + 500))])
        self.assertIn("...(truncated)...", body)
        self.assertLess(len(body), report.LOG_TAIL + 2000)

    def test_empty_logs_are_skipped(self):
        body = self.build(logs=[("empty", "   \n  ")])
        self.assertNotIn("<code>empty</code>", body)

    def test_missing_results_file_still_produces_a_report(self):
        body = self.build(logs=[("npm", "changed 3 packages")])
        self.assertIn("# Tool Update Report", body)

    def test_all_status_icons_are_mapped(self):
        rows = [
            ("a", "alpha", "ok", "-"), ("b", "beta", "warn", "-"),
            ("c", "gamma", "skip", "-"), ("d", "delta", "fail", "-"),
            ("e", "eps", "dryrun", "-"),
        ]
        body = self.build(rows=rows)
        for icon in ("✅", "⚠️", "⬜", "❌", "🔵"):
            self.assertIn(icon, body)


if __name__ == "__main__":
    unittest.main(verbosity=2)
