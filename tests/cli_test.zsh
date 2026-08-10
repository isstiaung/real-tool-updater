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
mkdir -p $FAKE_HOME

# run_tool <args...> — run the real entrypoint against the fakes.
# Prefix with FAKE_* env vars to steer a fake's behavior for one test.
run_tool() {
  : > $CALLS
  (
    export HOME=$FAKE_HOME
    export PATH=$TEST_DIR/fakes:/usr/bin:/bin:/usr/sbin:/sbin
    export CALLS_LOG=$CALLS
    unset XDG_STATE_HOME NO_COLOR
    zsh $ROOT/bin/tool-update "$@" 2>&1
  )
}

calls() { cat $CALLS }

# ---------------------------------------------------------------------------
suite "cli — --help / --version / bad flags"

out=$(run_tool --help); rc=$?
assert_eq $rc 0 "--help exits 0"
for flag in --dry-run --report --audit --only --skip --security-only --macos --quiet --no-color --version; do
  assert_contains "$out" "$flag" "--help documents $flag"
done
assert_contains "$out" "brew  uv  npm" "--help lists the manager names"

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

out=$(run_tool --dry-run)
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
assert_not_contains "$c" "cargo install-update -a" "dry run never runs cargo install-update -a"
assert_not_contains "$c" "gem update"             "dry run never updates gems"
assert_not_contains "$c" "extension upgrade"      "dry run never upgrades gh extensions"
assert_not_contains "$c" "claude update"          "dry run never updates claude"
# Read-only probes are still expected, so the report has something to say.
assert_contains "$c" "brew outdated --formula" "dry run still queries outdated formulas"
assert_contains "$c" "brew cleanup -ns"        "dry run uses cleanup's own no-op flag"

# ---------------------------------------------------------------------------
suite "cli — a real run does perform upgrades"

out=$(run_tool --only brew,npm)
c=$(calls)
assert_contains "$c" "brew upgrade --formula" "real run upgrades formulas"
assert_contains "$c" "npm update -g"          "real run updates npm globals"

# ---------------------------------------------------------------------------
suite "cli — fail-soft"

out=$(FAKE_BREW_FAIL=1 run_tool); rc=$?
assert_contains "$out" "some errors" "a failing upgrade is reported as a warning"
assert_contains "$out" "gh extensions" "a brew failure does not abort later managers"
assert_contains "$out" "claude code"   "the run still reaches the last manager"
assert_eq $rc 0 "a warn-level problem still exits 0"

# ---------------------------------------------------------------------------
suite "cli — --quiet"

out=$(run_tool --quiet)
assert_eq "$out" "" "--quiet prints nothing on a clean run"
out=$(run_tool -q)
assert_eq "$out" "" "-q is accepted as the short form"

# ---------------------------------------------------------------------------
suite "cli — color handling"

out=$(run_tool)
assert_not_contains "$out" $'\e[' "no ANSI escapes when stdout is a pipe"
out=$(run_tool --no-color)
assert_not_contains "$out" $'\e[' "--no-color emits no ANSI escapes"

# ---------------------------------------------------------------------------
suite "cli — run state and logs"

run_tool --only brew >/dev/null
RUN=$FAKE_HOME/.local/state/tool-update/last-run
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

out=$(run_tool --report --only brew)
REPORT=$FAKE_HOME/tool-update-reports/$(date +%F).md
assert_file $REPORT "writes the dated markdown report"
assert_contains "$out" "Report saved to" "tells the user where the report went"
body=$(cat $REPORT)
assert_contains "$body" "# Tool Update Report" "report has a title"
assert_contains "$body" "| Manager | Status | Detail |" "report has the summary table"
assert_contains "$body" "CVE-2026-1234" "report carries the security note"
assert_contains "$body" "<details>" "report embeds collapsible logs"

# Cron form: no stdout, but the report still lands on disk.
rm -f $REPORT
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

# ---------------------------------------------------------------------------
suite "cli — pip respects externally-managed Python"

out=$(FAKE_PIP_MANAGED=1 run_tool --only pip)
assert_contains "$out" "externally-managed" "detects PEP-668 environments"
c=$(calls)
assert_not_contains "$c" "install --user --upgrade" "never fights an externally-managed Python"

# ---------------------------------------------------------------------------
suite "cli — missing managers are skipped quietly"

# An empty fakes dir means nothing is installed; the tool should still succeed.
out=$(
  export HOME=$FAKE_HOME PATH=/usr/bin:/bin CALLS_LOG=$CALLS
  unset XDG_STATE_HOME
  zsh $ROOT/bin/tool-update --only cargo 2>&1
); rc=$?
assert_eq $rc 0 "a run with nothing installed still exits 0"
assert_contains "$out" "not installed" "says the manager is absent"

finish
