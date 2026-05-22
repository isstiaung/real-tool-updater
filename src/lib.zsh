# lib.zsh — shared helpers, sourced by bin/tool-update
# zsh only (macOS). Provides: setup_colors, have, nonempty_lines,
# short_list, logfile_for, result, human_time.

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
# Prints a formatted line (unless quiet) and records a TSV row for the report.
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
  if (( ! QUIET )); then
    local line="  ${label} "
    while (( ${#line} < 24 )); do line+="."; done
    print -r -- "${line} ${color}${icon}${C_RESET} ${detail}"
  fi
  print -r -- "${id}"$'\t'"${label}"$'\t'"${state}"$'\t'"${detail}" >> $RESULTS_FILE
}
