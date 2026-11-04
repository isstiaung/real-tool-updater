#!/usr/bin/env zsh
# cli_test.zsh — end-to-end tests for bin/tool-update.
#
# Hermetic by construction: every package manager is replaced by a fake in
# tests/fakes/ that records its invocation and prints canned output, and $HOME
# is a throwaway directory. Nothing here touches the real machine, so the suite
# is safe to run (and to re-run) on a developer's own Mac.
#
# The fakes directory is FIRST on PATH. bin/tool-update only ever *appends* to
# path, so a real brew in /opt/homebrew/bin can never shadow the fake.

emulate -L zsh
setopt no_nomatch

TEST_DIR=${0:A:h}
ROOT=${TEST_DIR:h}
source $TEST_DIR/helpers.zsh

SANDBOX=$(mktemp -d)
trap 'rm -rf $SANDBOX' EXIT INT TERM

FAKE_HOME=$SANDBOX/home
CALLS=$SANDBOX/calls.log
STATE=$FAKE_HOME/.local/state/tool-update
mkdir -p $FAKE_HOME

# run_tool <args...> — run the real entrypoint against the fakes.
# Prefix with FAKE_* env vars to steer a fake's behavior for one test.
run_tool() {
  : > $CALLS
  (
    export HOME=$FAKE_HOME
    export PATH=$TEST_DIR/fakes:/usr/bin:/bin:/usr/sbin:/sbin
    export CALLS_LOG=$CALLS
    unset XDG_STATE_HOME NO_COLOR RBENV_VERSION ZDOTDIR HISTFILE
    zsh $ROOT/bin/tool-update "$@" 2>&1
  )
}

calls() { cat $CALLS }

# line_of <output> <label> — the line(s) of a run's output mentioning <label>
line_of() { print -r -- "$1" | grep -F -- "$2" }

# ---------------------------------------------------------------------------
suite "cli — --help / --version / bad flags"

out=$(run_tool --help); rc=$?
assert_eq $rc 0 "--help exits 0"
for flag in --dry-run --report --audit --only --skip --security-only --macos --quiet --no-color --version; do
  assert_contains "$out" "$flag" "--help documents $flag"
done
assert_contains "$out" "brew  uv  npm" "--help lists the manager names"
assert_contains "$out" "EXIT STATUS" "--help documents the exit codes"

out=$(run_tool --version); rc=$?
assert_eq $rc 0 "--version exits 0"
[[ $out == "tool-update "[0-9]*.[0-9]*.[0-9]* ]] \
  && _pass "--version prints a semver" \
  || _fail "--version prints a semver" "got: $out"

out=$(run_tool --bogus); rc=$?
assert_eq $rc 2 "unknown flag exits 2"
assert_contains "$out" "unknown option" "unknown flag explains itself"
assert_contains "$out" "--help" "unknown flag points at --help"

# ---------------------------------------------------------------------------
suite "cli — --only / --skip need a valid list"

# Each of these used to fall through to "update everything" (or, for
# `--skip --dry-run`, to a real update with the --dry-run swallowed).
for args in "--only" "--skip" "--only=" "--skip=" "--skip --dry-run" "--only --dry-run"; do
  out=$(run_tool ${=args}); rc=$?
  assert_eq $rc 2 "'$args' is a usage error"
  assert_eq "$(calls)" "" "'$args' invokes no manager"
done

out=$(run_tool --skip claude-code); rc=$?
assert_eq $rc 2 "an unknown manager name is a usage error"
assert_contains "$out" "unknown manager 'claude-code'" "names the bad manager"
assert_contains "$out" "brew uv npm pipx pip cargo rbenv gh vscode claude" "lists the valid names"
assert_eq "$(calls)" "" "a typo'd --skip updates nothing"

out=$(run_tool --only "gh, pipx")
assert_contains "$out" "gh extensions" "spaces after commas are tolerated"
assert_contains "$out" "pipx ...."     "both listed managers run"

# ---------------------------------------------------------------------------
suite "cli — a full run reports every manager"

out=$(run_tool); rc=$?
assert_eq $rc 0 "clean run exits 0"
for label in "brew formulas" "brew casks" "brew cleanup" "uv tools" "uv self" \
             "npm globals" "pipx" "cargo" "rbenv gems" "gh extensions" \
             "vscode extensions" "claude code"; do
  assert_contains "$out" "$label" "reports $label"
done
assert_contains "$out" "Completed in" "prints the footer"
assert_contains "$out" "412MB reclaimed" "parses freed space out of brew cleanup"
assert_contains "$out" "3 updated (ffmpeg, ripgrep, node)" "names the upgraded formulas"
assert_contains "$(line_of "$out" "uv self")"   "already latest" "recognises uv's real 'on the latest version' message"
assert_contains "$(line_of "$out" "gh ext")"    "1 updated (copilot)" "counts upgraded gh extensions even when another is current"
assert_contains "$(line_of "$out" "cargo")"     "1 updated (ripgrep)" "reads cargo updates from cargo-update's table"
assert_not_contains "$out" "crates.io"          "cargo's own 'Updating crates.io index' is not a package"
assert_contains "$(line_of "$out" "vscode")"    "1 updated (rust-lang.rust-analyzer)" "updates VS Code extensions via --update-extensions"
assert_contains "$(line_of "$out" "pipx")"      "1 updated (httpie)" "names upgraded pipx packages"

# ---------------------------------------------------------------------------
suite "cli — pip is opt-in"

out=$(run_tool)
assert_not_contains "$out" "pip user" "pip is skipped by default"
out=$(run_tool --only pip)
assert_contains "$out" "pip user" "--only pip opts in"

# ---------------------------------------------------------------------------
suite "cli — --only / --skip"

out=$(run_tool --only gh)
assert_contains "$out" "gh extensions" "--only gh runs gh"
assert_not_contains "$out" "brew formulas" "--only gh excludes brew"
assert_not_contains "$out" "npm globals" "--only gh excludes npm"

out=$(run_tool --only brew,npm)
assert_contains "$out" "brew formulas" "--only brew,npm runs brew"
assert_contains "$out" "npm globals"   "--only brew,npm runs npm"
assert_not_contains "$out" "cargo"     "--only brew,npm excludes cargo"

out=$(run_tool --only=gh)
assert_contains "$out" "gh extensions" "--only=gh (equals form) works"

out=$(run_tool --skip brew)
assert_not_contains "$out" "brew formulas" "--skip brew excludes brew formulas"
assert_not_contains "$out" "brew casks"    "--skip brew excludes brew casks too"
assert_contains "$out" "uv tools"          "--skip brew keeps the rest"

out=$(run_tool --skip=cargo,pipx)
assert_not_contains "$out" "cargo" "--skip=cargo,pipx (equals form) excludes cargo"
assert_not_contains "$out" "pipx"  "--skip=cargo,pipx excludes pipx"

# brew is one group spanning three registry entries — make sure --only brew
# pulls in all three rather than just the first.
out=$(run_tool --only brew)
assert_contains "$out" "brew formulas" "--only brew includes formulas"
assert_contains "$out" "brew casks"    "--only brew includes casks"
assert_contains "$out" "brew cleanup"  "--only brew includes cleanup"

# ---------------------------------------------------------------------------
suite "cli — --dry-run changes nothing"

# Every manager, opt-in pip and --macos included: the promise covers them all.
out=$(run_tool --dry-run --macos --only brew,uv,npm,pipx,pip,cargo,rbenv,gh,vscode,claude)
assert_contains "$out" "dry run — nothing will be changed" "announces dry run"
assert_contains "$out" "would update" "describes pending changes"

# The core safety promise. Every mutating call must be absent from the log.
c=$(calls)
assert_not_contains "$c" "brew upgrade"           "dry run never runs brew upgrade"
assert_not_contains "$c" "brew cleanup -s"        "dry run never runs destructive cleanup"
assert_not_contains "$c" "npm update -g"          "dry run never runs npm update -g"
assert_not_contains "$c" "uv tool upgrade"        "dry run never upgrades uv tools"
assert_not_contains "$c" "uv self update"         "dry run never updates uv itself"
assert_not_contains "$c" "pipx upgrade-all"       "dry run never runs pipx upgrade-all"
assert_not_contains "$c" "install --user --upgrade" "dry run never upgrades pip packages"
assert_not_contains "$c" "cargo install-update -a" "dry run never runs cargo install-update -a"
assert_not_contains "$c" "gem update"             "dry run never updates gems"
assert_not_contains "$c" "extension upgrade"      "dry run never upgrades gh extensions"
assert_not_contains "$c" "--update-extensions"    "dry run never updates VS Code extensions"
assert_not_contains "$c" "claude update"          "dry run never updates claude"
assert_not_contains "$c" "softwareupdate -i"      "dry run never installs macOS updates"
# Read-only probes are still expected, so the report has something to say.
assert_contains "$c" "brew outdated --formula" "dry run still queries outdated formulas"
assert_contains "$c" "brew cleanup -ns"        "dry run uses cleanup's own no-op flag"

# ---------------------------------------------------------------------------
suite "cli — a real run does perform upgrades"

out=$(run_tool --only brew,npm)
c=$(calls)
assert_contains "$c" "brew upgrade --formula" "real run upgrades formulas"
assert_contains "$c" "npm update -g"          "real run updates npm globals"

# A long upgrade's output goes to its log, so without a line of its own the
# previous hint ("refreshing Homebrew's package index") looks like a hang.
assert_contains "$out" "upgrading 3 formula(s) (ffmpeg, ripgrep, node)…" "announces a formula upgrade before it starts"
assert_contains "$out" "tail -f ~/.local/state/tool-update/last-run/logs/brew_formulas.log" "...with the log to follow it live"
assert_contains "$out" "updating 1 npm global(s) (typescript)…" "announces npm updates too"
out=$(run_tool --dry-run --only brew)
assert_not_contains "$out" "upgrading" "a dry run announces no upgrades"

# "N updated" comes from re-checking after the upgrade, so a formula that's
# still outdated (pinned) is reported as held back rather than updated.
out=$(FAKE_BREW_PINNED=node run_tool --only brew)
assert_contains "$out" "2 updated (ffmpeg, ripgrep); 1 held back (node)" "a pinned formula is held back, not 'updated'"

# ---------------------------------------------------------------------------
suite "cli — brew never autoremoves"

# Homebrew's cleanup uninstalls orphaned dependencies by default. That once
# deleted the python@3.x a set of uv tools ran on; tool-update must keep them
# and only say they could go.
out=$(run_tool --only brew)
assert_not_contains "$(calls)" "AUTOREMOVED" "cleanup runs with Homebrew's autoremove turned off"
assert_contains "$(line_of "$out" "brew cleanup")" "1 unused dependency(ies) kept (python@3.14)" "names the orphans it kept"
assert_contains "$(line_of "$out" "brew cleanup")" "brew autoremove" "...and how to remove them yourself"

# ---------------------------------------------------------------------------
suite "cli — uv tools with a missing Python"

out=$(FAKE_UV_BROKEN=1 run_tool --only uv); rc=$?
assert_contains "$(line_of "$out" "uv tools")" "2 with a missing Python (httpx, yt-dlp)" "names the tools whose Python is gone"
assert_contains "$(line_of "$out" "uv tools")" "uv tool install --reinstall" "...and the command that fixes them"
assert_eq $rc 1 "...as a failure"

# ---------------------------------------------------------------------------
suite "cli — fail-soft"

out=$(FAKE_BREW_FAIL=1 run_tool); rc=$?
assert_contains "$(line_of "$out" "brew formulas")" "✗" "a failing upgrade is reported as a failure"
assert_contains "$out" "gh extensions" "a brew failure does not abort later managers"
assert_contains "$out" "claude code"   "the run still reaches the last manager"
assert_eq $rc 1 "a failed updater makes the run exit 1"
assert_contains "$out" "logs/brew_formulas.log" "points at the failing updater's log"

out=$(run_tool --macos --only gh); rc=$?
assert_eq $rc 0 "a warning alone (pending macOS updates) still exits 0"

# ---------------------------------------------------------------------------
suite "cli — failures are never reported as success"

out=$(FAKE_PIPX_FAIL=1 run_tool --only pipx); rc=$?
assert_contains "$(line_of "$out" "pipx ")" "✗" "a pipx upgrade-all error is a failure"
assert_eq $rc 1 "...and exits 1"

out=$(FAKE_CLAUDE_FAIL=1 run_tool --only claude); rc=$?
assert_contains "$(line_of "$out" "claude code")" "update failed" "a claude update error is not 'already latest'"
assert_eq $rc 1 "...and exits 1"

out=$(FAKE_SWU_OFFLINE=1 run_tool --macos --only gh)
assert_contains "$(line_of "$out" "macos updates")" "check failed" "an unreachable update server is not '0 available'"

# A failed `brew update` leaves a stale index: whatever brew then says can't
# be trusted as "latest". Upgrades still go ahead (one broken tap shouldn't
# block every formula), but the step is a failure and says why.
out=$(FAKE_BREW_UPDATE_FAIL=1 run_tool --only brew); rc=$?
assert_contains "$(line_of "$out" "brew formulas")" "✗" "a failed brew update fails the formulas step"
assert_contains "$(line_of "$out" "brew formulas")" "may be stale" "...and says the result may be stale"
assert_contains "$(line_of "$out" "brew casks")" "stale index" "casks, reading the same index, carry the note"
assert_contains "$(calls)" "brew upgrade --formula" "known upgrades still go ahead"
assert_eq $rc 1 "...and the run exits 1"

# ---------------------------------------------------------------------------
suite "cli — --quiet"

out=$(run_tool --quiet)
assert_eq "$out" "" "--quiet prints nothing on a clean run"
out=$(run_tool -q)
assert_eq "$out" "" "-q is accepted as the short form"

# Cron mails any output, so problems must still be printed.
out=$(FAKE_BREW_FAIL=1 run_tool --quiet); rc=$?
assert_contains "$out" "brew formulas" "--quiet still prints a failure"
assert_contains "$out" "Logs:" "--quiet points at the logs when something failed"
assert_not_contains "$out" "gh extensions" "--quiet still hides healthy lines"
assert_eq $rc 1 "--quiet keeps the failing exit code"

# ---------------------------------------------------------------------------
suite "cli — color handling"

out=$(run_tool)
assert_not_contains "$out" $'\e[' "no ANSI escapes when stdout is a pipe"
out=$(run_tool --no-color)
assert_not_contains "$out" $'\e[' "--no-color emits no ANSI escapes"

# ---------------------------------------------------------------------------
suite "cli — updaters never read your stdin"

# Updater output goes to a log, so a prompt there would hang invisibly. gem
# asks "Overwrite the executable? [yN]"; it must see closed stdin, not the
# caller's terminal (stood in for here by a pipe carrying "y").
out=$(print y | FAKE_GEM_PROMPT=1 run_tool --only rbenv)
c=$(calls)
assert_contains "$c" "gem prompt: no stdin" "a prompt sees closed stdin and takes its default"
assert_not_contains "$c" "gem prompt: read" "the caller's input never reaches an updater"

# ---------------------------------------------------------------------------
suite "cli — run state and logs"

run_tool --only brew >/dev/null
RUN=$STATE/last-run
assert_file $RUN/results.tsv "writes results.tsv under XDG state"
assert_file $RUN/logs/brew_formulas.log "writes a per-updater log"
assert_contains "$(cat $RUN/results.tsv)" $'\tok\t' "results.tsv records a status column"

# Each run must start from a clean slate rather than accumulating stale logs.
touch $RUN/logs/stale.log
run_tool --only gh >/dev/null
[[ -f $RUN/logs/stale.log ]] \
  && _fail "wipes the previous run's logs" "stale.log survived" \
  || _pass "wipes the previous run's logs"

# ---------------------------------------------------------------------------
suite "cli — one run at a time"

# Hold the lock from this test process; the tool runs in a child, which
# fcntl locks don't pass to, so it sees a run already in progress.
zmodload -F zsh/system b:zsystem
mkdir -p $STATE; : >> $STATE/lock
zsystem flock -f lock_fd $STATE/lock
out=$(run_tool --only gh); rc=$?
zsystem flock -u $lock_fd
assert_eq $rc 1 "a concurrent run exits 1"
assert_contains "$out" "already in progress" "and says why"
assert_not_contains "$out" "gh extensions" "without running any updater"
assert_file $RUN/results.tsv "nor wiping the running one's state"
out=$(run_tool --only gh); rc=$?
assert_eq $rc 0 "runs normally once the lock is released"

# ---------------------------------------------------------------------------
suite "cli — interrupt"

out=$(FAKE_BREW_SIGTERM=1 run_tool --only brew); rc=$?
assert_eq $rc 130 "SIGTERM exits 130"
assert_contains "$out" "interrupted — stopping" "announces the interruption"
assert_not_contains "$out" '\n' "prints a real newline, not a literal \\n"
assert_file $RUN/logs/brew_formulas.log "keeps the logs of the interrupted run"

# ---------------------------------------------------------------------------
suite "cli — security notes"

out=$(run_tool --only brew)
assert_contains "$out" "🔐 Security notes" "surfaces the security section when a CVE appears"
assert_contains "$out" "CVE-2026-1234" "names the CVE found in updater output"

out=$(run_tool --only gh)
assert_not_contains "$out" "🔐 Security notes" "stays silent when no CVE is mentioned"

out=$(run_tool --security-only --only brew)
assert_contains "$out" "security-only" "--security-only announces itself"
assert_contains "$out" "CVE-2026-1234" "--security-only still highlights CVEs"

# ---------------------------------------------------------------------------
suite "cli — --report"

REPORTS=$FAKE_HOME/tool-update-reports
rm -rf $REPORTS
out=$(run_tool --report --only brew)
REPORT=$REPORTS/$(date +%F).md
assert_file $REPORT "writes the dated markdown report"
assert_contains "$out" "Report saved to" "tells the user where the report went"
body=$(cat $REPORT)
assert_contains "$body" "# Tool Update Report" "report has a title"
assert_contains "$body" "| Manager | Status | Detail |" "report has the summary table"
assert_contains "$body" "CVE-2026-1234" "report carries the security note"
assert_contains "$body" "<details>" "report embeds collapsible logs"

# A later run the same day must not erase the record of the first.
run_tool --report --only gh >/dev/null
assert_file $REPORTS/$(date +%F)-2.md "a second run that day gets its own file"
assert_contains "$(cat $REPORT)" "brew formulas" "the first report is left intact"

out=$(run_tool --dry-run --report --only gh)
DRY=$REPORTS/$(date +%F)-dry-run.md
assert_file $DRY "a dry run's report is named as one"
assert_contains "$(cat $DRY)" "(dry run)" "and says so in its title"

# Cron form: no stdout, but the report still lands on disk.
rm -rf $REPORTS
out=$(run_tool --quiet --report --only brew)
assert_eq "$out" "" "--quiet --report prints nothing"
assert_file $REPORT "--quiet --report still writes the report"

# ---------------------------------------------------------------------------
suite "cli — --macos lists but never installs"

out=$(run_tool --macos --only gh)
assert_contains "$out" "macos updates" "reports macOS updates when asked"
c=$(calls)
assert_contains "$c" "softwareupdate -l" "queries the update list"
assert_not_contains "$c" "softwareupdate -i" "never installs macOS updates"
assert_contains "$out" "softwareupdate -i -a" "suggests the install command instead"

out=$(run_tool --only gh)
assert_not_contains "$out" "macos updates" "no macOS check without --macos"

# ---------------------------------------------------------------------------
suite "cli — rbenv skips the system Ruby"

out=$(FAKE_RBENV_VERSION=system run_tool --only rbenv)
assert_contains "$out" "no rbenv-managed Ruby" "refuses to touch the system Ruby"
c=$(calls)
assert_not_contains "$c" "gem update" "never updates system gems"

out=$(run_tool --only rbenv)
assert_contains "$out" "1 updated (rubocop)" "updates gems for the rbenv Ruby"

# The "already latest" path is the one that names the Ruby it targeted, so the
# user can tell which interpreter was actually inspected.
out=$(FAKE_RBENV_CURRENT=1 run_tool --only rbenv)
assert_contains "$out" "already latest (ruby 3.3.0)" "names the rbenv Ruby when nothing is due"

out=$(FAKE_RBENV_LOCAL=2.7.0 FAKE_RBENV_CURRENT=1 run_tool --only rbenv)
assert_contains "$out" "ruby 3.3.0" "targets rbenv's global Ruby, not the current directory's .ruby-version"

# ---------------------------------------------------------------------------
suite "cli — npm uses nvm's default node, even from cron"

# Stub nvm installs whose npm records which node it would run under.
NVM=$FAKE_HOME/.nvm
for v in 20.1.0 22.3.0 22.10.1; do
  bin=$NVM/versions/node/v$v/bin
  mkdir -p $bin
  print -r -- '#!/bin/sh
echo "nvm-npm $* node=$(command -v node)" >> "$CALLS_LOG"' > $bin/npm
  print -r -- '#!/bin/sh' > $bin/node
  chmod +x $bin/npm $bin/node
done
mkdir -p $NVM/alias
NEWEST_22=$NVM/versions/node/v22.10.1/bin

print 22 > $NVM/alias/default
print ls > $FAKE_HOME/.zsh_history   # the audit summary only lists npm globals given some history
run_tool --only npm >/dev/null
assert_contains "$(calls)" "nvm-npm outdated -g --parseable" "a partial default ('22') resolves to an nvm npm"
assert_contains "$(calls)" "node=$NEWEST_22/node" "...the newest v22, run on its own node rather than PATH's"
assert_contains "$(calls)" "nvm-npm ls -g --depth=0 --parseable node=$NEWEST_22/node" \
  "the audit lists the same node's globals the updater updates"
rm -f $FAKE_HOME/.zsh_history

print node > $NVM/alias/default
run_tool --only npm >/dev/null
assert_contains "$(calls)" "node=$NEWEST_22/node" "'node' means the newest installed version"
rm -rf $NVM

# ---------------------------------------------------------------------------
suite "cli — pip respects externally-managed Python"

out=$(FAKE_PIP_MANAGED=1 run_tool --only pip)
assert_contains "$out" "externally-managed" "detects PEP-668 environments"
c=$(calls)
assert_not_contains "$c" "install --user --upgrade" "never fights an externally-managed Python"

# ---------------------------------------------------------------------------
suite "cli — VS Code without --update-extensions"

out=$(FAKE_CODE_OLD=1 run_tool --only vscode)
assert_contains "$out" "can't update from the CLI" "an older editor is only reported on"
assert_not_contains "$(calls)" "--update-extensions" "...and never sent the unknown flag (it would open a window)"

# ---------------------------------------------------------------------------
suite "cli — missing managers are skipped quietly"

# An empty fakes dir means nothing is installed; the tool should still succeed.
# --dry-run because tool-update appends /opt/homebrew/bin to PATH: on a Mac
# with Homebrew's cargo + cargo-update this would otherwise reach the real one.
out=$(
  export HOME=$FAKE_HOME PATH=/usr/bin:/bin CALLS_LOG=$CALLS
  unset XDG_STATE_HOME
  zsh $ROOT/bin/tool-update --dry-run --only cargo 2>&1
); rc=$?
assert_eq $rc 0 "a run with nothing installed still exits 0"
assert_contains "$out" "not installed" "says the manager is absent"

finish
