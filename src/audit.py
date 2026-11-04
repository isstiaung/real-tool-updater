#!/usr/bin/env python3
"""Audit installed CLI tools for disuse and disk hogs (macOS).

Modes:
  audit.py            full report — unused tools, uninstall commands, disk hogs
  audit.py --summary  brief counts only (used by `tool-update` normal runs)

Heuristics, not certainties: "unused" is inferred from shell history plus
shell startup files, so review every suggested command before running it.

To keep the signal honest:
- a tool counts as used if any command it provides appears in history OR in
  ~/.zshrc & co., because aliases (`alias ls=eza`), keybindings
  (`source <(fzf --zsh)`) and env vars (`MANPAGER=… bat`) never show up in
  history as typed commands;
- brew formulas are flagged only when they put a command on PATH — pure
  libraries and keg-only formulas expose nothing you could have typed;
- npm globals are judged by the commands in their package.json `bin`, not by
  package name (typescript runs as `tsc`, @anthropic-ai/claude-code as
  `claude`);
- the verdict says how far back the history actually reaches, and with no
  history at all nothing is flagged — otherwise everything would look unused.
"""
import json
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

# Shell startup files read for aliases, keybindings and env vars.
CONFIG_FILES = (".zshrc", ".zprofile", ".zshenv", ".zlogin",
                ".bashrc", ".bash_profile", ".profile")

# Splits shell text into words on whitespace, operators and quotes, plus the
# `=` `$` `{}` `:` of assignments and PATH lists — so `alias ls="eza"` and
# `MANPAGER="sh -c '… bat -l man'"` both surface the tool's name.
SPLIT = re.compile(r"""[\s|&;()<>"'`=${}:]+""")


def sh(*args: str, timeout: int = 90, env: dict = None) -> str:
    """Run a command, return stdout, swallow every failure."""
    try:
        return subprocess.run(
            args, capture_output=True, text=True, timeout=timeout, env=env
        ).stdout
    except (subprocess.SubprocessError, OSError):
        return ""


def have(cmd: str) -> bool:
    return shutil.which(cmd) is not None


def tilde(path: Path) -> str:
    home = str(Path.home())
    return "~" + str(path)[len(home):] if str(path).startswith(home + "/") else str(path)


def words_in(text: str) -> set:
    """Every word in a line of shell, reduced to its basename (/x/bin/rg → rg)."""
    words: set = set()
    for tok in SPLIT.split(text):
        base = os.path.basename(tok.rstrip("/"))
        if base:
            words.add(base)
    return words


class History:
    """What shell history says was run, and how far back it actually reaches."""

    def __init__(self) -> None:
        self.words: set = set()
        self.files: list = []
        self.lines = 0       # non-blank history lines read
        self.dated = 0       # ...of which carried a zsh extended-history timestamp
        self.undated_old = 0  # undated lines before a file's first timestamp
        self.oldest = None   # earliest timestamp seen, inside the window or not

    def window(self, days: int = DAYS) -> str:
        """The span an "unused" verdict really covers, in words."""
        if not self.dated:
            return f"your shell history ({self.lines} lines, no timestamps)"
        covered = int((time.time() - self.oldest) // 86400)
        if covered >= days:
            return f"{days}+ days"
        since = "today" if covered == 0 else f"{covered} day(s) ago"
        if self.undated_old:
            # EXTENDED_HISTORY switched on recently: older undated history
            # still counts as evidence, reaching back an unknown span.
            return (f"your shell history ({self.lines} lines; "
                    f"timestamped only since {since})")
        return f"your history, which only reaches back to {since}"


def history_files() -> list:
    """Every shell history file that exists. zsh's location varies — an
    exported $HISTFILE, $ZDOTDIR, prezto's .zhistory — and missing the real
    one would make every tool look unused, so look in all of them."""
    home = Path.home()
    zdot = Path(os.environ.get("ZDOTDIR") or home)
    candidates = []
    if os.environ.get("HISTFILE"):
        candidates.append(Path(os.environ["HISTFILE"]).expanduser())
    candidates += [zdot / ".zsh_history", zdot / ".zhistory",
                   home / ".zsh_history", home / ".zhistory", home / ".bash_history"]
    found: list = []
    for p in candidates:
        if p not in found and p.is_file():
            found.append(p)
    return found


def read_history(days: int = DAYS) -> History:
    """Collect command words invoked within `days` from shell history."""
    cutoff = time.time() - days * 86400
    h = History()
    extended = re.compile(r"^: (\d+):\d+;(.*)")
    for hist in history_files():
        try:
            raw = hist.read_text(errors="ignore")
        except OSError:
            continue
        h.files.append(hist)
        seen_stamp = False
        for line in raw.splitlines():
            if not line.strip():
                continue
            h.lines += 1
            cmd = line
            m = extended.match(line)
            # Undated lines *after* a timestamp are multi-line continuations;
            # only those before the first one are genuinely undated history.
            if not m and not seen_stamp:
                h.undated_old += 1
            if m:
                seen_stamp = True
                # zsh extended-history line: honor the timestamp.
                ts = int(m.group(1))
                h.dated += 1
                h.oldest = ts if h.oldest is None else min(h.oldest, ts)
                if ts < cutoff:
                    continue
                cmd = m.group(2)
            # bash_history has no timestamps by default — those lines
            # are kept unconditionally rather than dropped.
            h.words |= words_in(cmd)
    return h


def config_commands() -> tuple:
    """(words, files) from shell startup files. Commented-out lines are
    skipped — a disabled alias is not evidence of use."""
    home = Path.home()
    dirs = [home]
    zdot = Path(os.environ.get("ZDOTDIR") or home)
    if zdot != home:
        dirs.append(zdot)
    words: set = set()
    files: list = []
    for d in dirs:
        for name in CONFIG_FILES:
            p = d / name
            try:
                text = p.read_text(errors="ignore")
            except OSError:
                continue
            files.append(p)
            for line in text.splitlines():
                if not line.lstrip().startswith("#"):
                    words |= words_in(line)
    return words, files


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


def on_path(prefix: str, bins: list) -> bool:
    """True if any of the commands is linked into <prefix>/bin or sbin.
    Keg-only formulas (libarchive, libxml2, curl…) keep their binaries in
    opt/ only, so "never typed" says nothing about whether they're needed."""
    return any((Path(prefix) / d / b).exists() for b in bins for d in ("bin", "sbin"))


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


def package_bins(pkg_dir: str, name: str) -> list:
    """Commands a global npm package puts on PATH: its package.json `bin`."""
    try:
        with open(os.path.join(pkg_dir, "package.json")) as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        return []
    bin_field = data.get("bin") if isinstance(data, dict) else None
    if isinstance(bin_field, str):
        return [name.split("/")[-1]]   # a bare string installs the package's own name
    if isinstance(bin_field, dict):
        return sorted(bin_field)
    return []


def npm_command() -> str:
    """The npm whose globals to audit. tool-update exports the one its npm
    updater resolved (nvm's default node, not just whatever is first on PATH)
    as TOOL_UPDATE_NPM, so the audit judges the same packages it updates."""
    npm = os.environ.get("TOOL_UPDATE_NPM", "")
    if npm and os.access(npm, os.X_OK):
        return npm
    return "npm" if have("npm") else ""


def npm_globals(npm: str = "npm") -> dict:
    """{package name: [commands it installs]} for every global npm package."""
    # npm is `#!/usr/bin/env node`: with its own directory first on PATH it
    # runs on its own node and lists that node's globals, not PATH's node's.
    env = None
    if os.path.isabs(npm):
        env = dict(os.environ, PATH=os.path.dirname(npm) + os.pathsep + os.environ.get("PATH", ""))
    pkgs: dict = {}
    marker = "node_modules/"
    for line in sh(npm, "ls", "-g", "--depth=0", "--parseable", env=env).splitlines():
        idx = line.find(marker)
        if idx >= 0:
            name = line[idx + len(marker):].strip()
            if name:
                pkgs[name] = package_bins(line.strip(), name)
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
    hist = read_history()
    config_words, config_files = config_commands()
    invoked = hist.words | config_words
    span = hist.window()
    usable = hist.lines > 0

    summary: list = []
    notes: list = []   # what the verdicts rest on
    full: list = []    # findings

    if not usable:
        summary.append("unused-tool check skipped: no shell history found")
        notes.append("No shell history found, so nothing can be judged unused — "
                     "skipping the brew and npm usage checks.")
    else:
        sources = ", ".join(tilde(p) for p in hist.files + config_files)
        notes.append(f"Usage evidence: {sources}")
        if not hist.dated:
            notes.append(f"   History has no timestamps, so the {DAYS}-day window can't be "
                         "applied — `setopt EXTENDED_HISTORY` in ~/.zshrc fixes that "
                         "going forward.")
        elif hist.undated_old:
            notes.append(f"   {hist.undated_old} older history lines have no timestamps; "
                         f"the {DAYS}-day window takes over once timestamped history "
                         "reaches back that far.")

    if have("brew"):
        if usable:
            prefix = sh("brew", "--prefix").strip()
            skipped = 0
            unused: list = []  # (formula, [command names])
            for f in brew_leaves():
                name_root = f.split("/")[-1].split("@")[0]
                if name_root in KNOWN_INDIRECT:
                    continue
                bins = formula_binaries(prefix, f)
                if not bins or not on_path(prefix, bins):
                    skipped += 1      # library or keg-only — nothing typed to judge by
                    continue
                # Used if the formula name or ANY command it provides is mentioned.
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
                summary.append(f"{len(unused)} brew CLIs not run in {span}")
                full.append(f"## brew — {len(unused)} command-line formula(s) not run in {span}")
                full.append(f"   ({skipped} libraries/keg-only formulas skipped: "
                            "nothing of theirs is on PATH to run)")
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

    npm = npm_command()
    if npm and usable:
        ignore = {"npm", "corepack", "npx"}
        unused = []
        for p, bins in sorted(npm_globals(npm).items()):
            if p in ignore or not bins:
                continue  # installs no command — nothing to have run
            if os.path.basename(p) in invoked or any(b in invoked for b in bins):
                continue
            unused.append((p, bins))
        if unused:
            summary.append(f"{len(unused)} npm globals possibly unused")
            full.append("")
            full.append(f"## npm globals — {len(unused)} not run in {span}")
            for p, bins in unused:
                full.append(f"   npm uninstall -g {p:<26} # commands: {', '.join(bins[:4])}")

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
        for line in notes:
            print(line)
        print()
        if not full:
            print("Everything installed looks actively used — nothing to suggest. ✓"
                  if usable else "Nothing else to report.")
        else:
            for line in full:
                print(line)
            print("\nThese are heuristics — review each command before running it.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
