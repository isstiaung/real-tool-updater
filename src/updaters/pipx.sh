# pipx.sh — pipx-managed packages

upd_pipx() {
  have pipx || { result pipx "pipx" skip "not installed"; return }
  local log=$(logfile_for pipx)

  if (( DRY_RUN )); then
    local list
    list=$(pipx list --short 2>>$log | awk '{print $1}')
    local n=$(nonempty_lines "$list")
    if (( n == 0 )); then
      result pipx "pipx" dryrun "no packages installed"
    else
      result pipx "pipx" dryrun "would check $n package(s) ($(short_list "$list"))"
    fi
    return
  fi

  # pipx keeps going past a package that fails, then exits non-zero — so the
  # exit code, not the absence of "upgraded" lines, decides success.
  local out rc
  out=$(pipx upgrade-all 2>&1); rc=$?
  print -r -- "$out" >> $log

  local upgraded
  upgraded=$(print -r -- "$out" | grep -oE 'upgraded package [A-Za-z0-9_.-]+' \
    | awk '{print $3}' | sort -u)
  local u=$(nonempty_lines "$upgraded")

  if (( rc != 0 )); then
    result pipx "pipx" fail "upgrade errored — see log"
  elif (( u == 0 )); then
    result pipx "pipx" ok "already latest"
  else
    result pipx "pipx" ok "$u updated ($(short_list "$upgraded"))"
  fi
}
