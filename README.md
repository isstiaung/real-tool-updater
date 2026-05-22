# The Real Tool Updater

One command to update every package manager on your Mac — brew, uv, npm,
pipx, cargo, rbenv gems, gh extensions, VS Code, Claude Code — then surface
what changed, flag CVE-tagged updates, and audit tools you no longer use.

## Install

```sh
git clone <this-repo> ~/real-tool-updater
ln -s ~/real-tool-updater/bin/tool-update /usr/local/bin/tool-update
```

Replaces a `brew + uv`-only `tool-update` alias with full coverage.
macOS only; needs `zsh` (default shell) and `python3`.

## Usage

```sh
tool-update                    # update everything, print a summary
tool-update --dry-run          # show what would change, change nothing
tool-update --report           # also save a markdown report under ~/tool-update-reports/
tool-update --audit            # list tools unused 90+ days & disk hogs (no updates)
tool-update --only brew,npm    # only these managers
tool-update --skip cargo,pip   # everything except these
tool-update --macos            # also list macOS software updates (never installs them)
tool-update --quiet --report   # cron-friendly: minimal stdout, full report on disk
tool-update --help             # all options
```

## Layout

| Path | Role |
|---|---|
| `bin/tool-update`     | entrypoint — arg parsing, orchestration, output |
| `src/lib.zsh`         | shared helpers (formatting, result recording) |
| `src/updaters/*.sh`   | one module per package manager |
| `src/audit.py`        | detects unused tools and disk hogs |
| `src/security.py`     | scans run logs for CVE references |
| `src/report.py`       | builds the markdown report |

## Design notes

- **Fail-soft** — one updater erroring never aborts the rest.
- **Idempotent** — safe to run daily; "already latest" when nothing's due.
- **No surprises** — never uninstalls, never applies macOS updates automatically.
- `--security-only` runs a full update and highlights CVE-tagged changes:
  package managers bundle security fixes into normal version bumps, so
  "only security" cannot be applied in isolation.
- The `--audit` "unused" verdict is a shell-history heuristic — review every
  suggested `uninstall` command before running it.
