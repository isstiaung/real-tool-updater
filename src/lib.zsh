# lib.zsh — shared helpers, sourced by bin/tool-update
# zsh only (macOS). Provides: setup_colors, have, nonempty_lines,
# short_list, upgrade_detail, progress, logfile_for, result, human_time.

# Globals expected from the main script:
#   USE_COLOR QUIET RUN_DIR RESULTS_FILE DRY_RUN

setup_colors() {
  if [[ -n ${NO_COLOR:-} ]] || (( ! USE_COLOR )); then
    C_RESET="" C_GREEN="" C_YELLOW="" C_RED="" C_BLUE="" C_DIM="" C_BOLD=""
  else
    C_RESET=$'\e[0m'
    C_GREEN=$'\e[32m'
    C_YELLOW=$'\e[33m'
    C_RED=$'\e[31m'
    C_BLUE=$'\e[34m'
    C_DIM=$'\e[2m'
    C_BOLD=$'\e[1m'
  fi
}

# have <cmd> — true if the command exists on PATH
have() { (( ${+commands[$1]} )) }

# nonempty_lines <text> — count non-blank lines
nonempty_lines() {
  local -a a
  a=(${(f)1})
  a=(${a:#})
  print -r -- ${#a}
}

# short_list <newline-text> — first 4 items, comma-joined, "+N more" suffix
short_list() {
  local -a a
  a=(${(f)1})
  a=(${a:#})
  local n=${#a}
  (( n == 0 )) && return
  local -a show
  show=(${a[1,4]})
  local out=${(j:, :)show}
  (( n > 4 )) && out+=", +$((n - 4)) more"
  print -r -- $out
}

# upgrade_detail <before> <after> — summarise an upgrade from the outdated
# lists taken before and after it: "N updated (a, b)", plus "; M held back (c)"
# for anything still outdated (pinned, or skipped by the manager). Trusting the
# pre-upgrade list alone would call a pinned package "updated" on every run.
upgrade_detail() {
  local -a before after upgraded held
  before=(${(f)1}); before=(${before:#})
  after=(${(f)2});  after=(${after:#})
  upgraded=(${before:|after})
  held=(${before:*after})
  local out="nothing upgraded"
  (( ${#upgraded} )) && out="${#upgraded} updated ($(short_list "${(F)upgraded}"))"
  (( ${#held} )) && out+="; ${#held} held back ($(short_list "${(F)held}"))"
  print -r -- $out
}

# progress <log> <message> — a dim "working on it" line before a step that can
# run for minutes while its output goes to a log. Without it the previous hint
# stays the last thing on screen and a slow download looks like a hang; naming
# the log gives a way to watch it live. Silent under --quiet.
progress() {
  (( QUIET )) && return
  print -r -- "${C_DIM}  $2 (follow: tail -f ${1/#$HOME/~})${C_RESET}"
}

# logfile_for <id> — path to that updater's log
logfile_for() { print -r -- "$RUN_DIR/logs/$1.log" }

# human_time <seconds> — "2m 14s" / "9s"
human_time() {
  local t=$1
  if (( t >= 60 )); then
    print -r -- "$((t / 60))m $((t % 60))s"
  else
    print -r -- "${t}s"
  fi
}

# result <id> <label> <status> <detail>
#   status: ok | warn | skip | fail | dryrun
#   fail = the updater errored (the run continues, then exits 1);
#   warn = needs your attention but nothing broke (e.g. macOS updates pending).
# Prints a formatted line and records a TSV row for the report. --quiet still
# prints warn/fail lines: cron mails any output, so a silent run means "nothing
# needs you" and a problem always reaches the inbox.
result() {
  local id=$1 label=$2 state=$3 detail=$4
  local icon color
  case $state in
    ok)     icon="✓"; color=$C_GREEN ;;
    warn)   icon="⚠"; color=$C_YELLOW ;;
    skip)   icon="–"; color=$C_DIM ;;
    fail)   icon="✗"; color=$C_RED ;;
    dryrun) icon="○"; color=$C_BLUE ;;
    *)      icon="?"; color="" ;;
  esac
  if (( ! QUIET )) || [[ $state == (warn|fail) ]]; then
    local line="  ${label} "
    while (( ${#line} < 24 )); do line+="."; done
    print -r -- "${line} ${color}${icon}${C_RESET} ${detail}"
  fi
  print -r -- "${id}"$'\t'"${label}"$'\t'"${state}"$'\t'"${detail}" >> $RESULTS_FILE
}
