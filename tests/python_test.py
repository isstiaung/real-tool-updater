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
import json
import os
import sys
import tempfile
import time
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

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


class FakeHome(unittest.TestCase):
    """A throwaway $HOME with zsh's location overrides (and tool-update's npm
    hand-off) cleared, so the developer's own environment can't leak in."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name) / "home"
        self.home.mkdir()
        env = patch.dict(os.environ, {"HOME": str(self.home)})
        env.start()
        self.addCleanup(env.stop)
        for var in ("ZDOTDIR", "HISTFILE", "TOOL_UPDATE_NPM"):
            os.environ.pop(var, None)

    def write_zsh(self, text, where=None):
        ((where or self.home) / ".zsh_history").write_text(text)

    def write_zshrc(self, text, where=None):
        ((where or self.home) / ".zshrc").write_text(text)


class HistoryParsing(FakeHome):
    """audit.read_history — the basis of every 'unused' verdict."""

    def test_extended_history_honors_timestamps(self):
        now = int(time.time())
        old = now - 200 * 86400
        self.write_zsh(f": {now}:0;ripgrep --files\n: {old}:0;ancienttool --help\n")
        words = audit.read_history(days=90).words
        self.assertIn("ripgrep", words)
        self.assertNotIn("ancienttool", words, "entries older than the window must drop out")

    def test_plain_lines_without_timestamps_are_kept(self):
        self.write_zsh("undatedtool run\n")
        self.assertIn("undatedtool", audit.read_history(days=90).words)

    def test_splits_on_pipes_and_operators(self):
        now = int(time.time())
        self.write_zsh(f": {now}:0;cat f | jq .name && bat f\n")
        words = audit.read_history(days=90).words
        for expected in ("cat", "jq", "bat"):
            self.assertIn(expected, words)

    def test_reduces_paths_to_basenames(self):
        now = int(time.time())
        self.write_zsh(f": {now}:0;/opt/homebrew/bin/ffmpeg -i in.mov\n")
        self.assertIn("ffmpeg", audit.read_history(days=90).words)

    def test_missing_history_files_are_not_fatal(self):
        h = audit.read_history(days=90)
        self.assertEqual(h.words, set())
        self.assertEqual(h.lines, 0)

    def test_bash_history_is_read_too(self):
        (self.home / ".bash_history").write_text("legacytool --version\n")
        self.assertIn("legacytool", audit.read_history(days=90).words)

    def test_history_under_zdotdir_is_found(self):
        zdot = Path(self.tmp.name) / "zdot"
        zdot.mkdir()
        os.environ["ZDOTDIR"] = str(zdot)
        self.write_zsh("zdottool\n", where=zdot)
        self.assertIn("zdottool", audit.read_history(days=90).words)

    def test_prezto_zhistory_is_found(self):
        (self.home / ".zhistory").write_text("preztotool\n")
        self.assertIn("preztotool", audit.read_history(days=90).words)

    def test_window_is_the_full_span_when_history_reaches_back(self):
        now = int(time.time())
        self.write_zsh(f": {now - 200 * 86400}:0;old\n: {now}:0;new\n")
        self.assertEqual(audit.read_history(days=90).window(days=90), "90+ days")

    def test_window_admits_when_history_is_shorter(self):
        now = int(time.time())
        self.write_zsh(f": {now - 10 * 86400}:0;a\n: {now}:0;b\n")
        self.assertEqual(audit.read_history(days=90).window(days=90),
                         "your history, which only reaches back to 10 day(s) ago")

    def test_recently_enabled_timestamps_dont_shrink_the_window_to_zero(self):
        # EXTENDED_HISTORY switched on today: thousands of older undated lines
        # are still evidence, so the window is not "0 days".
        now = int(time.time())
        self.write_zsh("old1\nold2\nold3\n" + f": {now}:0;new\n")
        h = audit.read_history(days=90)
        self.assertEqual(h.undated_old, 3)
        self.assertEqual(h.window(days=90),
                         "your shell history (4 lines; timestamped only since today)")

    def test_multiline_continuations_are_not_old_undated_history(self):
        now = int(time.time())
        self.write_zsh(f": {now - 10 * 86400}:0;for x in a b; do\\\n  echo $x\\\ndone\n")
        self.assertEqual(audit.read_history(days=90).undated_old, 0)

    def test_window_admits_missing_timestamps(self):
        self.write_zsh("a\nb\n")
        self.assertIn("no timestamps", audit.read_history(days=90).window(days=90))


class ConfigScanning(FakeHome):
    """audit.config_commands — tools reached through aliases, keybindings and
    env vars never appear in history as typed commands."""

    def test_aliases_keybindings_and_env_vars_count_as_use(self):
        self.write_zshrc(
            'alias ls="eza"\n'
            "source <(fzf --zsh)\n"
            "export MANPAGER=\"sh -c 'col -bx | bat -l man -p'\"\n"
        )
        words, files = audit.config_commands()
        for tool in ("eza", "fzf", "bat"):
            self.assertIn(tool, words)
        self.assertEqual(files, [self.home / ".zshrc"])

    def test_commented_out_lines_are_not_evidence(self):
        self.write_zshrc("# alias cat=retiredtool\n")
        self.assertNotIn("retiredtool", audit.config_commands()[0])

    def test_config_under_zdotdir_is_read(self):
        zdot = Path(self.tmp.name) / "zdot"
        zdot.mkdir()
        os.environ["ZDOTDIR"] = str(zdot)
        self.write_zshrc("alias g=zdotgit\n", where=zdot)
        self.assertIn("zdotgit", audit.config_commands()[0])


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
    """audit.npm_globals / package_bins — what each global package installs."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name) / "lib" / "node_modules"

    def tearDown(self):
        self.tmp.cleanup()

    def make_pkg(self, name, manifest):
        d = self.root / name
        d.mkdir(parents=True)
        if manifest is not None:
            (d / "package.json").write_text(json.dumps(manifest))
        return str(d)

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
        self.assertEqual(list(self.run_with(out)), ["npm", "typescript"])

    def test_handles_scoped_packages(self):
        out = "/x/node_modules/@anthropic-ai/claude-code\n"
        self.assertEqual(list(self.run_with(out)), ["@anthropic-ai/claude-code"])

    def test_empty_output(self):
        self.assertEqual(self.run_with(""), {})

    def test_bin_map_names_the_commands(self):
        d = self.make_pkg("typescript", {"bin": {"tsc": "bin/tsc", "tsserver": "bin/tsserver"}})
        self.assertEqual(audit.package_bins(d, "typescript"), ["tsc", "tsserver"])

    def test_bin_string_installs_the_unscoped_name(self):
        d = self.make_pkg("@scope/tool", {"bin": "cli.js"})
        self.assertEqual(audit.package_bins(d, "@scope/tool"), ["tool"])

    def test_no_bin_or_no_manifest_means_no_commands(self):
        self.assertEqual(audit.package_bins(self.make_pkg("lib", {"main": "x.js"}), "lib"), [])
        self.assertEqual(audit.package_bins(self.make_pkg("bare", None), "bare"), [])

    def make_exe(self, path, body):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)
        return path

    def test_uses_the_npm_tool_update_resolved(self):
        npm = self.make_exe(Path(self.tmp.name) / "nvmbin" / "npm", "")
        with patch.dict(os.environ, {"TOOL_UPDATE_NPM": str(npm)}):
            self.assertEqual(audit.npm_command(), str(npm))
        with patch.dict(os.environ, {"TOOL_UPDATE_NPM": "/nonexistent/npm"}), \
             patch.object(audit, "have", lambda cmd: cmd == "npm"):
            self.assertEqual(audit.npm_command(), "npm", "a stale hand-off falls back to PATH")

    def test_a_resolved_npm_runs_on_its_own_node(self):
        # The stub npm reports which directory `node` resolved from, the way
        # real npm's global prefix follows the node it runs on.
        bindir = Path(self.tmp.name) / "nvmbin"
        self.make_exe(bindir / "node", "")
        npm = self.make_exe(bindir / "npm",
                            'echo "/x/node_modules/$(basename "$(dirname "$(command -v node)")")"\n')
        self.assertEqual(list(audit.npm_globals(str(npm))), ["nvmbin"])


class AuditReporting(FakeHome):
    """The end-to-end shape of audit.py's output."""

    def setUp(self):
        super().setUp()
        self.prefix = Path(self.tmp.name) / "brew"
        self.npm_ls = ""
        orig = (audit.sh, audit.have, audit.SUMMARY)
        self.addCleanup(lambda: setattr(audit, "sh", orig[0]))
        self.addCleanup(lambda: setattr(audit, "have", orig[1]))
        self.addCleanup(lambda: setattr(audit, "SUMMARY", orig[2]))
        # Some history must exist, or the audit (rightly) judges nothing.
        self.write_zsh(f": {int(time.time())}:0;ls\n")

    def stub(self, leaves, npm=False):
        def fake_sh(*args, **kwargs):
            if args[:2] == ("brew", "--prefix"):
                return str(self.prefix) + "\n"
            if args[:2] == ("brew", "leaves"):
                return "\n".join(leaves) + "\n"
            if args[:2] == ("npm", "ls"):
                return self.npm_ls
            return ""
        audit.sh = fake_sh
        audit.have = lambda cmd: cmd == "brew" or (npm and cmd == "npm")

    stub_brew = stub

    def make_formula(self, name, exe, linked=True):
        d = self.prefix / "opt" / name / "bin"
        d.mkdir(parents=True)
        p = d / exe
        p.write_text("#!/bin/sh\n")
        p.chmod(0o755)
        if linked:  # what `brew link` does for every non-keg-only formula
            (self.prefix / "bin").mkdir(exist_ok=True)
            (self.prefix / "bin" / exe).symlink_to(p)

    def make_npm_global(self, name, bins):
        d = Path(self.tmp.name) / "npm" / "node_modules" / name
        d.mkdir(parents=True)
        (d / "package.json").write_text(json.dumps({"bin": {b: "x.js" for b in bins}}))
        self.npm_ls += f"{d}\n"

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
        self.write_zsh(f": {int(time.time())}:0;rg pattern\n")
        self.make_formula("ripgrep", "rg")
        self.stub_brew(["ripgrep"])
        out = self.capture(summary=False)
        self.assertNotIn("brew uninstall ripgrep", out)

    def test_an_alias_in_zshrc_counts_as_use(self):
        self.write_zshrc('alias ls="eza"\n')
        self.make_formula("eza", "eza")
        self.stub_brew(["eza"])
        self.assertNotIn("brew uninstall eza", self.capture(summary=False))

    def test_library_only_formulas_are_never_flagged(self):
        # No opt/<name>/bin at all — nothing to invoke, so nothing to judge.
        self.stub_brew(["libfoo"])
        out = self.capture(summary=False)
        self.assertNotIn("brew uninstall", out)
        self.assertIn("nothing to suggest", out)

    def test_keg_only_formulas_are_never_flagged(self):
        # libarchive ships bsdtar, but keg-only: it's never linked onto PATH.
        self.make_formula("libarchive", "bsdtar", linked=False)
        self.stub_brew(["libarchive"])
        out = self.capture(summary=False)
        self.assertNotIn("brew uninstall", out)
        self.assertIn("nothing to suggest", out)

    def test_known_indirect_tools_are_excluded(self):
        self.make_formula("pipx", "pipx")
        self.stub_brew(["pipx"])
        out = self.capture(summary=False)
        self.assertNotIn("brew uninstall pipx", out)

    def test_no_history_means_nothing_is_flagged(self):
        (self.home / ".zsh_history").unlink()
        self.make_formula("ripgrep", "rg")
        self.stub_brew(["ripgrep"])
        out = self.capture(summary=False)
        self.assertNotIn("brew uninstall", out)
        self.assertIn("No shell history found", out)
        self.assertIn("skipped", self.capture(summary=True))

    def test_undated_history_is_called_out(self):
        self.write_zsh("ls\n")
        self.make_formula("ripgrep", "rg")
        self.stub_brew(["ripgrep"])
        out = self.capture(summary=False)
        self.assertIn("no timestamps", out)
        self.assertIn("EXTENDED_HISTORY", out)

    def test_npm_globals_are_judged_by_their_commands(self):
        self.write_zsh(f": {int(time.time())}:0;claude --help\n")
        self.make_npm_global("@anthropic-ai/claude-code", ["claude"])
        self.make_npm_global("typescript", ["tsc", "tsserver"])
        self.stub([], npm=True)
        out = self.capture(summary=False)
        self.assertNotIn("claude-code", out, "running `claude` is using @anthropic-ai/claude-code")
        self.assertIn("npm uninstall -g typescript", out)
        self.assertIn("commands: tsc, tsserver", out)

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

    def capture(self, run_dir=None):
        buf = io.StringIO()
        argv = ["security.py", str(run_dir or self.run_dir)]
        with patch.object(sys, "argv", argv), redirect_stdout(buf):
            rc = security.main()
        self.assertEqual(rc, 0)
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
        with tempfile.TemporaryDirectory() as empty:
            self.assertEqual(self.capture(run_dir=empty), "")

    def test_rejects_malformed_cve_ids(self):
        self.log("brew", "CVE-20-1 and CVE-2026-12 are not valid ids")
        self.assertEqual(self.capture().strip(), "")

    def test_scan_returns_structured_results(self):
        self.log("brew", "CVE-2026-0002 and CVE-2026-0001")
        self.assertEqual(security.scan(str(self.run_dir)),
                         [("brew", ["CVE-2026-0001", "CVE-2026-0002"])])


class ReportBuilding(unittest.TestCase):
    """report.py — the markdown artifact."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.run_dir = Path(self.tmp.name) / "run"
        (self.run_dir / "logs").mkdir(parents=True)
        self.out = Path(self.tmp.name) / "out" / "report.md"

    def tearDown(self):
        self.tmp.cleanup()

    def build(self, rows=(), logs=(), dry_run=False):
        if rows:
            (self.run_dir / "results.tsv").write_text(
                "".join("\t".join(r) + "\n" for r in rows)
            )
        for name, text in logs:
            (self.run_dir / "logs" / f"{name}.log").write_text(text)
        argv = ["report.py", str(self.run_dir), str(self.out), "2026-08-10 09:42", "2m 14s"]
        if dry_run:
            argv.append("--dry-run")
        with patch.object(sys, "argv", argv):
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
        self.assertNotIn("dry run", body.lower())

    def test_marks_a_dry_run(self):
        body = self.build(rows=[("gh", "gh extensions", "dryrun", "would check 1")], dry_run=True)
        self.assertIn("# Tool Update Report — 2026-08-10 09:42 (dry run)", body)
        self.assertIn("nothing was changed", body)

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
