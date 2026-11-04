# pip-global.sh — pip --user packages
# Skipped by default (see CLAUDE.md). Runs only when named in --only pip.
#
# Modern Homebrew/system Pythons are PEP-668 "externally managed": their
# packages belong to the OS/brew, and pip refuses to alter them (or a
# require-virtualenv policy blocks --user installs entirely). In that case
# upgrading via pip is the wrong tool — skip with guidance rather than error.

upd_pip() {
  local PIP=""
  if have pip3; then PIP=pip3
  elif have pip; then PIP=pip
  else
    result pip "pip user" skip "not installed"
    return
  fi
  local log=$(logfile_for pip)

  # Read-only probe: a --dry-run install surfaces externally-managed /
  # require-virtualenv policies without changing anything.
  local probe
  probe=$($PIP install --user --dry-run pip 2>&1)
  if print -r -- "$probe" | grep -qiE 'externally.managed|activated virtualenv|require.virtualenv'; then
    print -r -- "$probe" >> $log
    result pip "pip user" skip "externally-managed Python — upgrade via brew/pipx, not pip"
    return
  fi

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

  progress $log "upgrading $n pip package(s) ($(short_list "$outdated"))…"
  local failed=0 line
  while IFS= read -r line; do
    [[ -z $line ]] && continue
    $PIP install --user --upgrade "$line" >>$log 2>&1 || failed=1
  done <<< "$outdated"

  if (( failed )); then
    result pip "pip user" fail "$n attempted, some errors — see log"
  else
    result pip "pip user" ok "$n updated ($(short_list "$outdated"))"
  fi
}
