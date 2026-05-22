# gh-extensions.sh — GitHub CLI extensions

upd_gh() {
  have gh || { result gh "gh extensions" skip "not installed"; return }
  local log=$(logfile_for gh)

  local list
  list=$(gh extension list 2>>$log)
  local n=$(nonempty_lines "$list")

  if (( n == 0 )); then
    result gh "gh extensions" ok "no extensions"
    return
  fi

  if (( DRY_RUN )); then
    result gh "gh extensions" dryrun "would check $n extension(s)"
    return
  fi

  local out
  out=$(gh extension upgrade --all 2>&1)
  print -r -- "$out" >> $log

  local upg
  upg=$(print -r -- "$out" | grep -oiE 'gh-[A-Za-z0-9_-]+' | sort -u)
  local u=$(nonempty_lines "$upg")

  if print -r -- "$out" | grep -qiE 'no installed extensions|already up.?to.?date|no updates'; then
    result gh "gh extensions" ok "already latest"
  elif (( u > 0 )); then
    result gh "gh extensions" ok "$u updated ($(short_list "$upg"))"
  else
    result gh "gh extensions" ok "checked $n extension(s)"
  fi
}
