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

  local out rc
  out=$(gh extension upgrade --all 2>&1); rc=$?
  print -r -- "$out" >> $log

  # gh prints one "[name]: …" line per extension — "upgraded from v1 to v2",
  # "already up to date", or an error. Only the upgraded lines count; any one
  # extension being current says nothing about the others.
  local upg
  upg=$(print -r -- "$out" | sed -nE 's/^\[([^]]+)\]: upgraded from.*/\1/p' | sort -u)
  local u=$(nonempty_lines "$upg")

  if (( rc != 0 )); then
    result gh "gh extensions" fail "some extensions failed to upgrade — see log"
  elif (( u > 0 )); then
    result gh "gh extensions" ok "$u updated ($(short_list "$upg"))"
  else
    result gh "gh extensions" ok "already latest"
  fi
}
