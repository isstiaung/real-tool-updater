#!/usr/bin/env python3
"""Audit installed CLI tools for disuse and disk hogs (macOS).

Modes:
  audit.py            full report — unused tools, uninstall commands, disk hogs
  audit.py --summary  brief counts only (used by `tool-update` normal runs)

Heuristics, not certainties: "unused" is inferred from shell history, so
review every suggested command before running it.

To keep the signal honest, the brew check only flags a formula when it
actually installs a command-line executable AND none of those commands
appear in your history. Pure libraries (no binaries) are never flagged —
you can't "use" them from a prompt — and a small set of tools known to be
driven by editors/other tooling rather than typed by hand is excluded.
"""
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

DAYS = 90
HOG_MB = 500
SUMMARY = "--summary" in sys.argv

# Formulas whose binaries are invoked by other tools/editors, not typed by a
# human — flagging them as "unused" is a false positive. (pipx, for instance,
# is run by tool-update itself on every invocation.)
KNOWN_INDIRECT = {
    "pipx",
    "rbenv-default-gems", "rbenv-gemset",
    "black", "mypy", "python-lsp-server", "ruff-lsp",
    "pkg-config", "pkgconf", "autoconf", "automake", "libtool",
}


def sh(*args: str, timeout: int = 90) -> str:
    """Run a command, return stdout, swallow every failure."""
    try:
        return subprocess.run(
            args, capture_output=True, text=True, timeout=timeout
        ).stdout
    except (subprocess.SubprocessError, OSError):
        return ""


def have(cmd: str) -> bool:
    return shutil.which(cmd) is not None


def history_commands(days: int = DAYS) -> set:
    """Collect command tokens invoked within `days` from shell history."""
    cutoff = time.time() - days * 86400
    words: set = set()
    home = Path.home()
    extended = re.compile(r"^: (\d+):\d+;(.*)")
    for hist in (home / ".zsh_history", home / ".bash_history"):
        if not hist.exists():
            continue
        try:
            raw = hist.read_text(errors="ignore")
        except OSError:
            continue
        for line in raw.splitlines():
            cmd = line
            m = extended.match(line)
            if m:
                # zsh extended-history line: honor the timestamp.
                if int(m.group(1)) < cutoff:
                    continue
                cmd = m.group(2)
            # bash_history has no timestamps by default — those lines
            # are kept unconditionally rather than dropped.
            for tok in re.split(r"[\s|&;()<>]+", cmd):
                tok = tok.strip()
                if tok:
                    words.add(os.path.basename(tok))
    return words


def brew_leaves() -> list:
    """Top-level formulas only — dependencies are never flagged."""
    return [l.strip() for l in sh("brew", "leaves").splitlines() if l.strip()]


def formula_binaries(prefix: str, formula: str) -> list:
    """Command names a formula exposes (its bin/ + sbin/ executables).

    Empty list ⇒ the formula is a library/headers-only and provides nothing
    to invoke from a shell. Reads the opt/ symlink dir straight off disk, so
    no per-formula `brew` call (40+ of those would be slow).
    """
    name = formula.split("/")[-1]  # drop any tap prefix (org/repo/name)
    bins: list = []
    for sub in ("bin", "sbin"):
        d = Path(prefix) / "opt" / name / sub
        if not d.is_dir():
            continue
        for f in d.iterdir():
            try:
                if f.is_file() and os.access(f, os.X_OK):
                    bins.append(f.name)
            except OSError:
                pass
    return bins


def cellar_sizes() -> dict:
    prefix = sh("brew", "--prefix").strip()
    if not prefix:
        return {}
    cellar = Path(prefix) / "Cellar"
    sizes: dict = {}
    if not cellar.is_dir():
        return sizes
    for entry in cellar.iterdir():
        if not entry.is_dir():
            continue
        out = sh("du", "-sm", str(entry), timeout=30)
        try:
            sizes[entry.name] = int(out.split()[0])
        except (ValueError, IndexError):
            pass
    return sizes


def npm_globals() -> list:
    pkgs: list = []
    for line in sh("npm", "ls", "-g", "--depth=0", "--parseable").splitlines():
        marker = "node_modules/"
        idx = line.find(marker)
        if idx >= 0:
            name = line[idx + len(marker):].strip()
            if name:
                pkgs.append(name)
    return pkgs


def vscode_extensions() -> list:
    """Installed extension directory names."""
    ext_dir = Path.home() / ".vscode" / "extensions"
    if not ext_dir.is_dir():
        return []
    return [
        sub.name for sub in ext_dir.iterdir()
        if sub.is_dir() and not sub.name.startswith(".")
    ]


def main() -> int:
    invoked = history_commands()
    summary: list = []
    full: list = []

    if have("brew"):
        prefix = sh("brew", "--prefix").strip()
        libs_skipped = 0
        unused: list = []  # (formula, [command names])
        for f in brew_leaves():
            name_root = f.split("/")[-1].split("@")[0]
            if name_root in KNOWN_INDIRECT:
                continue
            bins = formula_binaries(prefix, f)
            if not bins:
                libs_skipped += 1            # library — nothing to "use"
                continue
            # Used if the formula name or ANY command it provides is in history.
            if name_root in invoked or any(b in invoked for b in bins):
                continue
            # Display order: the command matching the formula name first (the
            # recognizable one), then the rest — so we don't lead with obscure
            # helper scripts like check_arm_indent.sh.
            lead = [b for b in sorted(bins) if b == name_root or b.startswith(name_root)]
            rest = [b for b in sorted(bins) if b not in lead]
            unused.append((f, lead + rest))
        unused.sort()

        if unused:
            summary.append(f"{len(unused)} brew CLIs not run in {DAYS}+ days")
            full.append(f"## brew — {len(unused)} command-line formula(s) unused for {DAYS}+ days")
            full.append(f"   (provides a binary you haven't run; {libs_skipped} "
                        "libraries skipped as un-auditable)")
            for f, bins in unused:
                cmds = ", ".join(bins[:4]) + (" …" if len(bins) > 4 else "")
                full.append(f"   brew uninstall {f:<28} # commands: {cmds}")

        if not SUMMARY:
            hogs = sorted(
                ((n, s) for n, s in cellar_sizes().items() if s > HOG_MB),
                key=lambda x: -x[1],
            )
            if hogs:
                full.append("")
                full.append(f"## disk hogs — formulas over {HOG_MB} MB")
                for name, mb in hogs:
                    full.append(f"   {name}: {mb} MB")

    if have("npm"):
        ignore = {"npm", "corepack", "npx"}
        unused = sorted(
            p for p in npm_globals()
            if os.path.basename(p) not in invoked and p not in ignore
        )
        if unused:
            summary.append(f"{len(unused)} npm globals possibly unused")
            full.append("")
            full.append(f"## npm globals — {len(unused)} possibly unused")
            for p in unused:
                full.append(f"   npm uninstall -g {p}")

    # VS Code intentionally omitted: it exposes no per-extension usage signal,
    # and "extension folder mtime" only tracks updates, not use — so any
    # staleness guess is noise. We report the count in full mode and stop there.
    if not SUMMARY:
        n_exts = len(vscode_extensions())
        if n_exts:
            full.append("")
            full.append(f"## vscode — {n_exts} extension(s) installed")
            full.append("   (VS Code provides no usage data, so none are flagged; "
                        "prune by hand in the Extensions panel)")

    if SUMMARY:
        for line in summary:
            print(f"  - {line}")
    else:
        print("🔍 Tool Audit\n")
        if not full:
            print("Everything installed looks actively used — nothing to suggest. ✓")
        else:
            for line in full:
                print(line)
            print("\nThese are heuristics — review each command before running it.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
