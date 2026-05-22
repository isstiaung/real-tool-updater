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
└── CLAUDE.md
```

## Core Command

```bash
tool-update                       # Update everything, show summary
tool-update --dry-run             # Show what would update, don't change anything
tool-update --report              # Save full report to ~/tool-update-reports/
tool-update --audit               # Show tools installed but unused for 90+ days
tool-update --only brew,npm       # Update specific managers only
tool-update --skip cargo,pip      # Update everything except these
tool-update --security-only       # Apply only security-tagged updates
```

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
14. **macOS softwareupdate** (optional, behind a flag — these often want reboots)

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
  
📊 Audit suggestions (use --audit for detail):
  - 3 brew formulas not used in 90+ days
  - 2 vscode extensions not activated in 60+ days
  
✓ Completed in 2m 14s
```

## Audit Feature

`tool-update --audit` runs a separate inspection (no updates):

- **brew:** parses `~/.zsh_history` and `~/.bash_history` for the last 90 days, finds installed formulas never invoked
- **npm globals:** lists global packages, checks if their binaries have been called recently
- **VS Code extensions:** reads `~/.vscode/extensions/` and cross-references with extension activation logs
- **Disk hogs:** flags any tool taking >500MB

Output suggests `brew uninstall <package>` / `npm uninstall -g <package>` commands you can copy-paste.

## Report Mode

`tool-update --report` writes a full markdown report:
- Stored at `~/tool-update-reports/YYYY-MM-DD.md`
- Includes everything from terminal output plus full version diffs per package
- Useful for change-tracking your local environment over time
- Can be opened with `bat ~/tool-update-reports/$(date +%F).md`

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
