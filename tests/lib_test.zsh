#!/usr/bin/env zsh
# lib_test.zsh — unit tests for the pure helpers in src/lib.zsh.

emulate -L zsh
setopt no_nomatch

TEST_DIR=${0:A:h}
ROOT=${TEST_DIR:h}
source $TEST_DIR/helpers.zsh

# lib.zsh expects these globals from the main script.
USE_COLOR=0
QUIET=1
source $ROOT/src/lib.zsh
setup_colors

suite "lib.zsh — nonempty_lines"
assert_eq "$(nonempty_lines '')"                0 "empty string counts 0"
assert_eq "$(nonempty_lines 'one')"             1 "single line counts 1"
assert_eq "$(nonempty_lines $'a\nb\nc')"        3 "three lines count 3"
assert_eq "$(nonempty_lines $'a\n\n\nb')"       2 "blank lines are not counted"
assert_eq "$(nonempty_lines $'\n\n')"           0 "only-blank input counts 0"

suite "lib.zsh — short_list"
assert_eq "$(short_list '')"                    ""  "empty input yields nothing"
assert_eq "$(short_list $'a\nb')"               "a, b" "joins with comma-space"
assert_eq "$(short_list $'a\nb\nc\nd')"         "a, b, c, d" "shows up to four"
assert_eq "$(short_list $'a\nb\nc\nd\ne')"      "a, b, c, d, +1 more" "truncates past four"
assert_eq "$(short_list $'a\nb\nc\nd\ne\nf\ng')" "a, b, c, d, +3 more" "counts the remainder"
assert_eq "$(short_list $'a\n\nb')"             "a, b" "skips blank entries"

suite "lib.zsh — human_time"
assert_eq "$(human_time 0)"    "0s"     "zero seconds"
assert_eq "$(human_time 9)"    "9s"     "sub-minute stays in seconds"
assert_eq "$(human_time 59)"   "59s"    "59s is not rounded up"
assert_eq "$(human_time 60)"   "1m 0s"  "exactly one minute"
assert_eq "$(human_time 134)"  "2m 14s" "minutes and seconds"
assert_eq "$(human_time 3600)" "60m 0s" "an hour is reported in minutes"

suite "lib.zsh — have"
have zsh    && _pass "finds a command that exists" || _fail "finds a command that exists"
have __nope || _pass "rejects a command that does not exist" || _fail "rejects a missing command"

suite "lib.zsh — setup_colors"
USE_COLOR=1; NO_COLOR=""; setup_colors
assert_eq "$C_GREEN" $'\e[32m' "emits ANSI when color is on"
USE_COLOR=0; setup_colors
assert_eq "$C_GREEN" "" "emits nothing when USE_COLOR=0"
USE_COLOR=1; NO_COLOR=1; setup_colors
assert_eq "$C_GREEN" "" "honors the NO_COLOR convention"
unset NO_COLOR
USE_COLOR=0; setup_colors

suite "lib.zsh — result records TSV rows"
TMP=$(mktemp -d)
RESULTS_FILE=$TMP/results.tsv
: > $RESULTS_FILE
QUIET=1
result brew_formulas "brew formulas" ok "4 updated"
result cargo "cargo" skip "not installed"
row1=$(sed -n 1p $RESULTS_FILE)
assert_eq "$row1" $'brew_formulas\tbrew formulas\tok\t4 updated' "writes a 4-column TSV row"
assert_eq "$(wc -l < $RESULTS_FILE | tr -d ' ')" 2 "appends rather than overwrites"

# The footer counts failures by grepping for a tab-delimited status, so the
# exact field separator matters — assert the shape the main script relies on.
: > $RESULTS_FILE
result npm "npm globals" fail "boom"
assert_eq "$(grep -c $'\tfail\t' $RESULTS_FILE)" 1 "fail rows are greppable as \\tfail\\t"

suite "lib.zsh — result prints a padded line when not quiet"
QUIET=0
USE_COLOR=0; setup_colors
: > $RESULTS_FILE
out=$(result uv_self "uv self" ok "already latest")
assert_contains "$out" "uv self ......" "pads the label with dots"
assert_contains "$out" "already latest" "includes the detail text"
assert_not_contains "$out" $'\e[' "no ANSI escapes when color is disabled"

suite "lib.zsh — logfile_for"
RUN_DIR=/tmp/run
assert_eq "$(logfile_for brew)" "/tmp/run/logs/brew.log" "builds the per-updater log path"

rm -rf $TMP
finish
