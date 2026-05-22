# npm-global.sh — globally installed npm packages

upd_npm() {
  have npm || { result npm "npm globals" skip "not installed"; return }
  local log=$(logfile_for npm)

  local outdated names
  outdated=$(npm outdated -g --parseable 2>>$log)
  names=$(print -r -- "$outdated" | awk -F: '{print $2}' | sed -E 's/@[^@]+$//')
  local n=$(nonempty_lines "$names")

  if (( n == 0 )); then
    result npm "npm globals" ok "already latest"
    return
  fi

  if (( DRY_RUN )); then
    result npm "npm globals" dryrun "$n would update ($(short_list "$names"))"
    return
  fi

  if npm update -g >>$log 2>&1; then
    result npm "npm globals" ok "$n updated ($(short_list "$names"))"
  else
    result npm "npm globals" warn "$n attempted, some errors — see log"
  fi
}
