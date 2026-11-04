# The Real Tool Updater

A single CLI command that updates every package manager on your Mac, surfaces what changed, flags security updates, and audits unused tools. Replaces your current `tool-update` alias (which only does brew + uv) with comprehensive coverage.

## Tech Stack

- **Language:** zsh (one main script) + Python for the audit/report features
  - zsh is chosen because this tool is macOS-only and zsh ships on every modern Mac; macOS's bundled bash is the ancient 3.2.
- **No external dependencies** — uses what's already installed
- **Output:** Terminal report (default) + optional markdown report saved to `~/tool-update-reports/YYYY-MM-DD.md`

## Project Structure

```
real-tool-updater/
├── bin/
│   └── tool-update              # Main entry point
├── src/
│   ├── lib.zsh                  # Shared helpers (colors, result recording, formatting)
│   ├── updaters/                # One file per package manager
│   │   ├── brew.sh
│   │   ├── brew-cask.sh
│   │   ├── uv.sh
│   │   ├── npm-global.sh
│   │   ├── pip-global.sh
│   │   ├── pipx.sh
│   │   ├── cargo.sh
│   │   ├── rbenv-gems.sh
│   │   ├── gh-extensions.sh
│   │   ├── vscode-extensions.sh
│   │   └── claude-code.sh
│   ├── audit.py                 # Detects unused CLI tools
│   ├── security.py              # Flags CVE-tagged updates
│   └── report.py                # Builds the markdown report
├── tests/
│   ├── run-tests                # Entry point — runs every suite
│   ├── helpers.zsh              # Assertion framework (dependency-free)
│   ├── lib_test.zsh             # Unit tests for src/lib.zsh
│   ├── cli_test.zsh             # End-to-end tests for bin/tool-update
│   ├── python_test.py           # unittest for the three Python modules
│   └── fakes/                   # Stub package managers used by cli_test
├── .github/workflows/ci.yml     # macos-latest: suite + real --dry-run
├── CLAUDE.md
├── README.md
├── CONTRIBUTING.md
└── LICENSE                      # MIT
```

## Testing

`./tests/run-tests` runs everything and is the same command CI runs. No setup
step — the suite uses only stock macOS zsh and `python3`, because the project's
"no external dependencies" rule has to hold for contributors too.

The suite is **hermetic**: `tests/fakes/` holds stub package managers that
record their invocation to `$CALLS_LOG` and print canned output, and `$HOME`
is a `mktemp -d` directory. Nothing real is ever upgraded, and running the
suite on your own Mac is safe.

Two properties are load-bearing and worth preserving:

- `tests/fakes` goes **first** on `PATH`. `bin/tool-update` only appends to
  `path`, so a real `brew` can never shadow a fake — but a manager with no fake
  *would* resolve to the real binary. Any new updater needs a fake.
- `cli_test.zsh` asserts that `--dry-run` produces **no** mutating call for any
  manager — every one, opt-in `pip` and `--macos` included — by grepping the
  recorded invocations. This is the executable form of the "no surprises"
  principle — don't weaken it.

Fakes take `FAKE_*` environment variables to steer one-off scenarios
(`FAKE_BREW_FAIL`, `FAKE_BREW_UPDATE_FAIL`, `FAKE_BREW_PINNED`, `FAKE_PIPX_FAIL`, `FAKE_CLAUDE_FAIL`,
`FAKE_RBENV_LOCAL`, `FAKE_GEM_PROMPT`, `FAKE_CODE_OLD`, `FAKE_SWU_OFFLINE`,
`FAKE_UV_BROKEN`, …)
so error paths are testable without a second set of stubs. Fakes print the
real tools' output formats (gh's `[name]:` lines, cargo-update's table, uv's
"on the latest version") — a fake shaped to fit the parser hides parser bugs.
Outdated lists go empty once the calls log shows the matching upgrade, so the
post-upgrade re-check is exercised too.

## Core Command

```bash
tool-update                       # Update everything, show summary
tool-update --dry-run             # Show what would update, don't change anything
                                  #   (still runs `brew update` to refresh brew's index)
tool-update --report              # Save full report to ~/tool-update-reports/
tool-update --audit               # Show tools installed but unused for 90+ days
tool-update --only brew,npm       # Update specific managers only
tool-update --skip cargo,pip      # Update everything except these
tool-update --security-only       # Full update, with CVE-tagged changes highlighted
tool-update --macos               # Also list macOS software updates (never installs)
tool-update --quiet               # Print only problems; pair with --report for cron
tool-update --no-color            # Disable colored output
tool-update --version             # Print version and exit
```

`--security-only` is a **highlighting** flag, not a filter. Package managers
don't expose per-CVE upgrades — security fixes ship bundled inside ordinary
version bumps — so it runs a normal update and surfaces anything CVE-tagged.
`--help` is the authoritative option list; keep it and this section in sync.

Manager names accepted by `--only` / `--skip`:
`brew uv npm pipx pip cargo rbenv gh vscode claude`.
`pip` is opt-in — it's skipped unless named explicitly in `--only`.
An unknown name, or `--only`/`--skip` with no list, is a usage error (exit 2):
falling through would update the very thing a typo'd `--skip` meant to protect.

Exit status: `0` every updater ran (warnings allowed), `1` an updater failed
or another run holds the lock, `2` bad usage. Updater errors are `fail` rows —
the run still continues to the end (fail-soft), then exits 1. `warn` is for
"needs your attention, nothing broke" (pending macOS updates) and exits 0.
Success is decided by exit codes and a post-upgrade re-check, never by the
absence of an error string.

## What Gets Updated (in order)

1. **brew** formulas (`brew update && brew upgrade`). If `brew update` fails
   (offline, or one broken third-party tap) the upgrade still goes ahead, but
   the step is a `fail` marked "may be stale" — an unrefreshed index can't
   vouch for "already latest"
2. **brew casks** (`brew upgrade --cask`)
3. **brew cleanup** (`brew cleanup -s`), always with
   `HOMEBREW_NO_AUTOREMOVE=1` (exported by `brew.sh` for every brew call).
   Homebrew's cleanup otherwise *uninstalls* orphaned dependencies, and it
   can't see users outside Homebrew: it once removed the `python@3.x` that uv
   tools were built on. Orphans are listed (`brew autoremove --dry-run`) in
   the cleanup line instead — never removed
4. **uv tools** (`uv tool upgrade --all`). Tools whose environment lost its
   Python are named, with `uv tool install --reinstall <name>` as the fix
5. **uv self** (`uv self update`)
6. **npm globals** (`npm update -g`)
7. **pipx packages** (`pipx upgrade-all`)
8. **pip user packages** (if any — usually skip unless explicitly configured)
9. **cargo packages** (`cargo install-update -a` via `cargo-update`)
10. **rbenv gems** (`gem update` for rbenv's *global* Ruby — never a
    `.ruby-version` in the current directory, never the system Ruby)
11. **gh extensions** (`gh extension upgrade --all`)
12. **VS Code extensions** (`code --update-extensions`, VS Code 1.86+; older
    editors are probed via `--help` and only reported on)
13. **Claude Code** (check version + update if needed)
14. **macOS softwareupdate** (opt-in via `--macos`; **lists only, never installs** — these often want reboots)

## Output Format

```
🔧 Real Tool Updater — 2026-05-14 09:42

  brew formulas ........ ✓ 4 updated (ffmpeg, ripgrep, node, sqlite)
  brew casks ........... ✓ 2 updated (visual-studio-code, iterm2)
  brew cleanup ......... ✓ 412 MB reclaimed
  uv tools ............. ✓ 1 updated (ruff)
  uv self .............. ✓ already latest
  npm globals .......... ✓ 3 updated
  pipx ................. ✓ already latest
  cargo ................ ⚠ skipped (cargo-update not installed)
  gh extensions ........ ✓ 1 updated (gh-copilot)
  vscode extensions .... ✓ 2 updated
  claude code .......... ✓ already latest
  
🔐 Security notes:
  - ffmpeg: CVE-2026-1234 (medium) — patched in this update
  
📊 Audit suggestions (run 'tool-update --audit' for detail):
  - 3 brew CLIs not run in 90+ days
  - 2 npm globals possibly unused
  
✓ Completed in 2m 14s
```

## Audit Feature

`tool-update --audit` runs a separate inspection (no updates) and exits before
any updater runs. `audit.py --summary` is *also* invoked at the end of every
non-quiet update run to print the one-line counts — so the history scan happens
on ordinary runs too, and `--quiet` is what suppresses it. Keep that in mind
when changing `audit.py`'s cost: it's on the hot path, not just `--audit`.

It reads shell history for the last 90 days — `~/.zsh_history`, plus
`$ZDOTDIR`, prezto's `.zhistory`, an exported `$HISTFILE`, and
`~/.bash_history` (zsh extended-history timestamps are honored; undated lines
are kept rather than dropped) — **and** the shell startup files (`~/.zshrc`,
`~/.zprofile`, `~/.zshenv`, `~/.bashrc`, …), and builds a set of every word in
them. The startup files matter: tools reached through an alias (`alias
ls=eza`), a keybinding (`source <(fzf --zsh)`) or an env var (`MANPAGER=…bat`)
never appear in history, and flagging them would tell you to uninstall your
`ls`. Then:

- **Coverage:** the output says what the verdict actually spans. macOS's
  default zsh keeps 1000 undated lines, so "90 days" is often false — without
  timestamps it says "not run in your shell history (N lines, no timestamps)"
  and suggests `setopt EXTENDED_HISTORY`. With **no** history at all, nothing
  is flagged: an empty set would make every tool look unused.
- **brew:** considers `brew leaves` only, so dependencies are never flagged. A
  formula is reported only when it exposes an executable in
  `<prefix>/opt/<name>/{bin,sbin}` that is linked onto PATH (`<prefix>/bin`)
  **and** neither its name nor any command it provides appears in the
  evidence. Header/library-only and keg-only formulas are un-auditable — you
  can't invoke them from a prompt — so they're counted and skipped. A small
  `KNOWN_INDIRECT` allowlist in `audit.py` excludes tools driven by editors or
  other tooling rather than typed by hand (`pipx`, `black`, `mypy`, …).
- **npm globals:** judged by the commands in each package's `package.json`
  `bin` (typescript → `tsc`, @anthropic-ai/claude-code → `claude`), not its
  name. Packages that install no command are skipped, as are `npm`, `npx`, and
  `corepack`. The npm used is the one the npm updater resolved (nvm's default
  node), handed over as `$TOOL_UPDATE_NPM`, so the audit and the update look
  at the same node's globals.
- **VS Code extensions:** counted, never flagged. VS Code exposes no
  per-extension usage signal — directory mtime tracks updates, not use — so any
  staleness guess would be noise. The audit says how many are installed and
  points at the Extensions panel.
- **Disk hogs:** `du -sm` over the Cellar, flagging formulas over 500 MB (full
  mode only, not `--summary`).

Output suggests `brew uninstall <package>` / `npm uninstall -g <package>` commands you can copy-paste.

These are heuristics, not certainties, and the tool says so on every run. Never
turn `--audit` into anything that uninstalls on its own.

## Report Mode

`tool-update --report` writes a full markdown report:
- Stored at `~/tool-update-reports/YYYY-MM-DD.md`; later runs that day get
  `-2`, `-3`… and dry runs get `YYYY-MM-DD-dry-run.md` (titled as a dry run),
  so no run ever overwrites the record of an earlier one
- A status table per manager, a security-notes section, and one collapsible
  `<details>` block per updater holding the tail of its raw log (last 6000
  chars, truncation marked)
- Useful for change-tracking your local environment over time
- Can be opened with `bat ~/tool-update-reports/$(date +%F).md`

Because the report embeds raw updater output, it contains absolute `/Users/…`
paths and the full installed-package list. It is a local artifact, not
something to paste into an issue unskimmed — the README says so too.

## Run State

Each run writes to `${XDG_STATE_HOME:-~/.local/state}/tool-update/last-run/`:
`results.tsv` (one `id⇥label⇥status⇥detail` row per step, consumed by
`report.py`) and `logs/<id>.log` per updater. The directory is wiped at the
start of every run and deliberately kept afterward — including on Ctrl-C,
which is exactly when you want to read it. `security.py` and `report.py` both
read this directory rather than re-running any package manager (`report.py`
imports `security.scan`, so the two never disagree).

`tool-update/lock` (beside `last-run/`, so the wipe never touches it) is held
with `zsystem flock` for the whole run; a second concurrent run exits 1 rather
than deleting the first one's logs mid-flight. The kernel releases it when the
process exits, so a crash can't leave it stale.

Updaters run with stdin closed (`</dev/null`). Their output goes to the log,
so a prompt (gem's "Overwrite the executable? [yN]") would otherwise wait on a
question nobody can see; sudo reads `/dev/tty` directly, so cask password
prompts still work.

## Key Design Principles

- **Idempotent** — safe to run daily. If nothing needs updating, output is brief.
- **Fail-soft** — if one updater errors (e.g., npm offline), continue with the rest. Don't abort — but do record it as `fail` and exit 1 at the end.
- **No surprises** — never auto-uninstall, never auto-pin, never push macOS updates without explicit flag.
- **Fast skip** — if a manager isn't installed (e.g., no cargo), silently skip without warning every time.
- **Cron-friendly** — `tool-update --quiet --report` prints nothing unless something needs you (cron mails any output), exits 1 on failure, and leaves the full report on disk. Add to weekly cron.

## Out of Scope

- Windows/Linux support (macOS only)
- macOS softwareupdate handling beyond an opt-in flag
- Dependency vulnerability scanning of project repos (use `npm audit` / `cargo audit` per-project)
- Auto-rollback on failure
- Multi-machine sync (each Mac runs independently)
