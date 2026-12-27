# The Real Tool Updater

[![CI](https://github.com/isstiaung/real-tool-updater/actions/workflows/ci.yml/badge.svg)](https://github.com/isstiaung/real-tool-updater/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

One command to update every package manager on your Mac — brew, uv, npm,
pipx, cargo, rbenv gems, gh extensions, VS Code, Claude Code — then surface
what changed, flag CVE-tagged updates, and audit tools you no longer use.

https://github.com/user-attachments/assets/94a7b8dd-0cf3-428b-a242-263db7dac2f6

A 41-second video with no sound: the nine separate update commands this
replaces, then one `tool-update` run on sample data, a line per package
manager, ending on twelve green ticks.

## Install

```sh
git clone https://github.com/isstiaung/real-tool-updater.git ~/real-tool-updater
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
tool-update --quiet --report   # cron-friendly: prints only problems, full report on disk
tool-update --help             # all options
```

Exit status is `0` when every updater ran (warnings such as pending macOS
updates are fine), `1` when an updater failed — the rest still run — or
another run is already in progress, and `2` for bad usage.

## Layout

| Path | Role |
|---|---|
| `bin/tool-update`     | entrypoint — arg parsing, orchestration, output |
| `src/lib.zsh`         | shared helpers (formatting, result recording) |
| `src/updaters/*.sh`   | one module per package manager |
| `src/audit.py`        | detects unused tools and disk hogs |
| `src/security.py`     | scans run logs for CVE references |
| `src/report.py`       | builds the markdown report |
| `tests/`              | the test suite — `./tests/run-tests` |

## Design notes

- **Fail-soft** — one updater erroring never aborts the rest; the run is
  still marked failed (exit 1) so cron can tell.
- **Idempotent** — safe to run daily; "already latest" when nothing's due.
- **No surprises** — never uninstalls, never applies macOS updates automatically.
- `--security-only` runs a full update and highlights CVE-tagged changes:
  package managers bundle security fixes into normal version bumps, so
  "only security" cannot be applied in isolation.
- The `--audit` "unused" verdict is a heuristic over your shell history and
  startup files — review every suggested `uninstall` command before running
  it. It says how far back your history actually reaches; turn on
  `setopt EXTENDED_HISTORY` for a real 90-day window.

## What it reads and writes

Everything stays on your machine — the tool makes no network calls of its own
and sends nothing anywhere. It only shells out to the package managers you
already have installed, which reach the network on their own terms.

Your shell history and shell startup files are read on every ordinary run, not
just under `--audit`: a normal run ends with a one-line audit summary, which
needs the same scan. They're parsed in-process to a set of command names,
never stored or copied into logs or reports. `--quiet` skips the summary
entirely, so a cron run (`tool-update --quiet --report`) never touches them.

| Path | Access | Why |
|---|---|---|
| `~/.zsh_history`, `~/.zhistory`, `~/.bash_history` (and `$ZDOTDIR`'s) | read | infers which installed tools you actually invoke |
| `~/.zshrc`, `~/.zprofile`, `~/.zshenv`, `~/.bashrc`, … | read | tools you use through an alias, keybinding or env var count as used |
| `~/.local/state/tool-update/last-run/` | write | per-updater logs and results for the current run, wiped at the start of each run (honors `$XDG_STATE_HOME`) |
| `~/.local/state/tool-update/lock` | write | stops two runs overlapping |
| `~/tool-update-reports/YYYY-MM-DD.md` | write (`--report` only) | the markdown report; later runs that day add `-2`, `-3`…, dry runs write `-dry-run.md` |

**Before sharing a report:** `--report` embeds the tail of each updater's raw
output, which routinely contains `/Users/<you>/…` paths and your installed
package list. Skim it before attaching one to a bug report or a gist.

## Contributing

Bug reports and new package managers are welcome — see
[CONTRIBUTING.md](CONTRIBUTING.md).

```sh
./tests/run-tests
```

No setup and nothing to install: the suite runs on stock macOS zsh and
`python3`. It's hermetic — every package manager is replaced by a fake and
`$HOME` is a throwaway directory — so it's safe to run on your own machine.

## License

MIT — see [LICENSE](LICENSE).
