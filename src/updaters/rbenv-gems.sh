# rbenv-gems.sh — gems for the active rbenv Ruby

upd_rbenv() {
  have rbenv || { result rbenv "rbenv gems" skip "not installed"; return }
  have gem   || { result rbenv "rbenv gems" skip "gem not available"; return }
  local log=$(logfile_for rbenv)

  local outdated
  outdated=$(gem outdated 2>>$log | awk '{print $1}')
  local n=$(nonempty_lines "$outdated")

  if (( n == 0 )); then
    result rbenv "rbenv gems" ok "already latest"
    return
  fi

  if (( DRY_RUN )); then
    result rbenv "rbenv gems" dryrun "$n would update ($(short_list "$outdated"))"
    return
  fi

  if gem update >>$log 2>&1; then
    rbenv rehash >>$log 2>&1
    result rbenv "rbenv gems" ok "$n updated ($(short_list "$outdated"))"
  else
    result rbenv "rbenv gems" warn "$n attempted, some errors — see log"
  fi
}
