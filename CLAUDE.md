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
  manager, by grepping the recorded invocations. This is the executable form of
  the "no surprises" principle — don't weaken it.

Fakes take `FAKE_*` environment variables to steer one-off scenarios
(`FAKE_BREW_FAIL`, `FAKE_RBENV_VERSION`, `FAKE_PIP_MANAGED`, …) so error paths
are testable without a second set of stubs.

## Core Command

```bash
tool-update                       # Update everything, show summary
tool-update --dry-run             # Show what would update, don't change anything
tool-update --report              # Save full report to ~/tool-update-reports/
tool-update --audit               # Show tools installed but unused for 90+ days
tool-update --only brew,npm       # Update specific managers only
tool-update --skip cargo,pip      # Update everything except these
tool-update --security-only       # Full update, with CVE-tagged changes highlighted
tool-update --macos               # Also list macOS software updates (never installs)
tool-update --quiet               # Minimal stdout; pair with --report for cron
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

## What Gets Updated (in order)

1. **brew** formulas (`brew update && brew upgrade`)
2. **brew casks** (`brew upgrade --cask`)
3. **brew cleanup** (`brew cleanup -s`)
4. **uv tools** (`uv tool upgrade --all`)
5. **uv self** (`uv self update`)
6. **npm globals** (`npm update -g`)
7. **pipx packages** (`pipx upgrade-all`)
8. **pip user packages** (if any — usually skip unless explicitly configured)
9. **cargo packages** (`cargo install-update -a` via `cargo-update`)
10. **rbenv gems** (default gems via rbenv-default-gems)
11. **gh extensions** (`gh extension upgrade --all`)
12. **VS Code extensions** (`code --update-extensions`)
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

It parses `~/.zsh_history` and `~/.bash_history` for the last 90 days (zsh
extended-history timestamps are honored; undated `bash_history` lines are kept
rather than dropped) and builds a set of every command invoked. Then:

- **brew:** considers `brew leaves` only, so dependencies are never flagged. A
  formula is reported only when it exposes an executable in
  `<prefix>/opt/<name>/{bin,sbin}` **and** neither its name nor any command it
  provides appears in history. Header/library-only formulas are un-auditable —
  you can't invoke them from a prompt — so they're counted and skipped. A small
  `KNOWN_INDIRECT` allowlist in `audit.py` excludes tools driven by editors or
  other tooling rather than typed by hand (`pipx`, `black`, `mypy`, …).
- **npm globals:** flags global packages whose name never appears in history,
  ignoring `npm`, `npx`, and `corepack`.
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
- Stored at `~/tool-update-reports/YYYY-MM-DD.md`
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
read this directory rather than re-running any package manager.

## Key Design Principles

- **Idempotent** — safe to run daily. If nothing needs updating, output is brief.
- **Fail-soft** — if one updater errors (e.g., npm offline), continue with the rest. Don't abort.
- **No surprises** — never auto-uninstall, never auto-pin, never push macOS updates without explicit flag.
- **Fast skip** — if a manager isn't installed (e.g., no cargo), silently skip without warning every time.
- **Cron-friendly** — `tool-update --quiet --report` produces minimal stdout, full report on disk. Add to weekly cron.

## Out of Scope

- Windows/Linux support (macOS only)
- macOS softwareupdate handling beyond an opt-in flag
- Dependency vulnerability scanning of project repos (use `npm audit` / `cargo audit` per-project)
- Auto-rollback on failure
- Multi-machine sync (each Mac runs independently)
