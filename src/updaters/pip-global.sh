# pip-global.sh — pip --user packages
# Skipped by default (see CLAUDE.md). Runs only when named in --only pip.

upd_pip() {
  local PIP=""
  if have pip3; then PIP=pip3
  elif have pip; then PIP=pip
  else
    result pip "pip user" skip "not installed"
    return
  fi
  local log=$(logfile_for pip)

  local outdated
  outdated=$($PIP list --user --outdated --format=freeze 2>>$log | sed -E 's/==.*//')
  local n=$(nonempty_lines "$outdated")

  if (( n == 0 )); then
    result pip "pip user" ok "already latest"
    return
  fi

  if (( DRY_RUN )); then
    result pip "pip user" dryrun "$n would update ($(short_list "$outdated"))"
    return
  fi

  local failed=0 line
  while IFS= read -r line; do
    [[ -z $line ]] && continue
    $PIP install --user --upgrade "$line" >>$log 2>&1 || failed=1
  done <<< "$outdated"

  if (( failed )); then
    result pip "pip user" warn "$n attempted, some errors — see log"
  else
    result pip "pip user" ok "$n updated ($(short_list "$outdated"))"
  fi
}
