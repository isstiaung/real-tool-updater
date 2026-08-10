# helpers.zsh — minimal assertion framework for the tool-update suite.
#
# Deliberately dependency-free: the project's promise is "uses what's already
# installed", and that has to hold for contributors too. Plain zsh means
# `tests/run-tests` works on a bare Mac with nothing installed.
#
# Suites set TESTS_RUN / TESTS_FAILED; run-tests aggregates them via exit code.

TESTS_RUN=0
TESTS_FAILED=0

if [[ -t 1 ]]; then
  _T_GREEN=$'\e[32m'; _T_RED=$'\e[31m'; _T_DIM=$'\e[2m'; _T_BOLD=$'\e[1m'; _T_RESET=$'\e[0m'
else
  _T_GREEN=""; _T_RED=""; _T_DIM=""; _T_BOLD=""; _T_RESET=""
fi

suite() { print -r -- "${_T_BOLD}$1${_T_RESET}" }

_pass() {
  (( TESTS_RUN++ ))
  print -r -- "  ${_T_GREEN}✓${_T_RESET} $1"
}

_fail() {
  (( TESTS_RUN++ )); (( TESTS_FAILED++ ))
  local label=$1; shift
  print -r -- "  ${_T_RED}✗${_T_RESET} $label"
  local line
  for line in "$@"; do
    print -r -- "      ${_T_DIM}$line${_T_RESET}"
  done
}

# assert_eq <actual> <expected> <label>
assert_eq() {
  if [[ $1 == "$2" ]]; then
    _pass "$3"
  else
    _fail "$3" "expected: '$2'" "actual:   '$1'"
  fi
}

# assert_contains <haystack> <needle> <label>
assert_contains() {
  if [[ $1 == *"$2"* ]]; then
    _pass "$3"
  else
    _fail "$3" "expected to contain: '$2'" "actual: '${1:0:400}'"
  fi
}

# assert_not_contains <haystack> <needle> <label>
assert_not_contains() {
  if [[ $1 != *"$2"* ]]; then
    _pass "$3"
  else
    _fail "$3" "expected NOT to contain: '$2'" "actual: '${1:0:400}'"
  fi
}

# assert_file <path> <label>
assert_file() {
  if [[ -f $1 ]]; then
    _pass "$2"
  else
    _fail "$2" "expected file to exist: $1"
  fi
}

finish() {
  print
  if (( TESTS_FAILED )); then
    print -r -- "${_T_RED}✗ $TESTS_FAILED of $TESTS_RUN failed${_T_RESET}"
    exit 1
  fi
  print -r -- "${_T_GREEN}✓ $TESTS_RUN passed${_T_RESET}"
  exit 0
}
