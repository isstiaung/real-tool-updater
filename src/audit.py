#!/usr/bin/env python3
"""Audit installed CLI tools for disuse and disk hogs (macOS).

Modes:
  audit.py            full report — unused tools, uninstall commands, disk hogs
  audit.py --summary  brief counts only (used by `tool-update` normal runs)

Heuristics, not certainties: "unused" is inferred from shell history, so
review every suggested command before running it.
"""
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

DAYS = 90
VSCODE_DAYS = 60
HOG_MB = 500
SUMMARY = "--summary" in sys.argv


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
    """(extension_dir_name, mtime) for each installed extension."""
    ext_dir = Path.home() / ".vscode" / "extensions"
    found: list = []
    if ext_dir.is_dir():
        for sub in ext_dir.iterdir():
            if sub.is_dir() and not sub.name.startswith("."):
                try:
                    found.append((sub.name, sub.stat().st_mtime))
                except OSError:
                    pass
    return found


def main() -> int:
    invoked = history_commands()
    summary: list = []
    full: list = []

    if have("brew"):
        leaves = brew_leaves()
        unused = sorted(
            f for f in leaves
            if f not in invoked and f.split("@")[0] not in invoked
        )
        if unused:
            summary.append(f"{len(unused)} brew formulas not used in {DAYS}+ days")
            full.append(f"## brew — {len(unused)} formula(s) unused for {DAYS}+ days")
            full.append("   (top-level formulas only; based on shell history)")
            for f in unused:
                full.append(f"   brew uninstall {f}")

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

    exts = vscode_extensions()
    if exts:
        cutoff = time.time() - VSCODE_DAYS * 86400
        stale = sorted(name for name, mtime in exts if mtime < cutoff)
        if stale:
            summary.append(
                f"{len(stale)} vscode extensions not updated in {VSCODE_DAYS}+ days"
            )
            full.append("")
            full.append(f"## vscode extensions — {len(stale)} possibly stale")
            full.append(
                "   (heuristic: extension folder untouched for "
                f"{VSCODE_DAYS}+ days; VS Code exposes no usage logs)"
            )
            for name in stale:
                ext_id = name.rsplit("-", 1)[0]
                full.append(f"   code --uninstall-extension {ext_id}")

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
