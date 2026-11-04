# Contributing

Thanks for taking a look. This is a small, deliberately boring tool — a single
zsh entrypoint, one file per package manager, and three short Python helpers.
Most contributions are "add a manager" or "make an existing one less wrong on
my setup", and both are welcome.

## Getting set up

There is nothing to install. The project uses what already ships with macOS —
zsh and `python3` — and that constraint applies to the tests too.

```sh
git clone https://github.com/isstiaung/real-tool-updater.git
cd real-tool-updater
./tests/run-tests
```

Run the tool straight out of the checkout without installing it:

```sh
./bin/tool-update --dry-run
```

## Running the tests

```sh
./tests/run-tests          # everything: syntax, zsh suites, python suites
./tests/cli_test.zsh       # end-to-end CLI behavior
./tests/lib_test.zsh       # src/lib.zsh helpers
python3 tests/python_test.py -v   # audit.py / security.py / report.py
```

The suite is **hermetic and safe to run on your own machine**. Every package
manager is replaced by a fake in `tests/fakes/` that records how it was called
and prints canned output, and `$HOME` is a throwaway directory. No test ever
upgrades, installs, or removes anything real.

`tests/fakes/` is placed *first* on `PATH`. `bin/tool-update` only ever appends
to `path`, so a real `brew` in `/opt/homebrew/bin` can't shadow a fake.

CI runs the same suite on `macos-latest`, plus a `--dry-run` against the
runner's genuine Homebrew to catch anything the fakes paper over.

## Adding a package manager

1. Create `src/updaters/<name>.sh` defining a single `upd_<id>` function.
   Copy an existing one — `gh-extensions.sh` is the smallest complete example.
2. Register it in `bin/tool-update`'s `REG_ID` / `REG_GROUP` arrays. The two
   arrays are positional and must stay the same length. `REG_GROUP` is the name
   users type in `--only` / `--skip`; several entries may share a group, the way
   the three brew steps all answer to `brew`.
3. Add the group name to the `MANAGERS` line in `show_help`.
4. Add a fake to `tests/fakes/` and cover it in `tests/cli_test.zsh`. Make the
   fake print what the real tool prints (paste captured output) — a fake
   shaped to fit your parser will pass while the parser is wrong.

Every updater must:

- **Skip silently when the manager isn't installed.** Start with
  `have <cmd> || { result <id> "<label>" skip "not installed"; return }`.
  A missing manager is not a warning — most users won't have most of them.
- **Honor `DRY_RUN`.** Read-only probes are fine; nothing may mutate. The test
  suite asserts this per manager, and it's the promise the tool is built on.
- **Never abort the run.** On error, call `result ... fail "…see log"` and
  return. One broken manager must not stop the other twelve; the run carries
  on and exits 1 at the end. `warn` is for "needs attention, nothing broke".
- **Decide success from the exit code, then re-check.** Never infer success
  from the absence of an error string, and report "N updated" from the
  outdated list *after* the upgrade (`upgrade_detail before after`), not the
  one before — a pinned package would otherwise be "updated" every run.
- **Don't read stdin.** Updaters already run with stdin closed, because a
  prompt into a log file hangs invisibly; prefer non-interactive flags.
- **Write raw output to its log** via `logfile_for <id>`, and report one
  human-sized line via `result`. Before a step that can run for minutes, call
  `progress $log "upgrading N thing(s)…"` — with output in a log, the screen
  otherwise looks frozen.
- **Never uninstall, pin, or reboot.** `--audit` only ever *prints* suggested
  uninstall commands; it must not run them.

## Style

- zsh for orchestration, Python only where text processing gets awkward
  (audit, security scan, report). No other languages, no dependencies.
- Match the surrounding code. Comments explain *why* a workaround exists —
  several updaters have subtle notes about version managers and cron PATHs
  that were expensive to learn; keep that context if you touch those lines.
- Keep `--help`, `README.md`, and `CLAUDE.md` in sync with behavior. `--help`
  is the authoritative option list.

## Filing a bug

Include your macOS version, `zsh --version`, and which manager misbehaved.
Logs from the failing run live in
`~/.local/state/tool-update/last-run/logs/<manager>.log`.

**Before pasting a log or a `--report` file:** both embed raw package-manager
output, which contains absolute `/Users/<you>/…` paths and your full installed
package list. Skim and redact as needed.

## Scope

Some things are intentionally out of scope — see the bottom of `CLAUDE.md`.
The short version: macOS only, no auto-rollback, no per-project dependency
scanning, and macOS system updates are listed but never installed. If you want
to build on top of those, a fork is a fine answer.

## License

By contributing you agree that your contributions are licensed under the
[MIT License](LICENSE) that covers the project.
