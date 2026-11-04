# rbenv-gems.sh — gems for rbenv's global Ruby
#
# Always goes through `rbenv exec gem` so it targets the rbenv-managed Ruby,
# never whatever `gem` happens to resolve to on PATH. macOS's /usr/bin/gem is
# the system Ruby (SIP-protected, needs sudo) — we deliberately never touch it.

upd_rbenv() {
  have rbenv || { result rbenv "rbenv gems" skip "not installed"; return }
  local log=$(logfile_for rbenv)

  # Pin rbenv's global Ruby. Left alone, rbenv honors a .ruby-version in the
  # *current directory*, so running tool-update inside a project would update
  # that project's Ruby instead. An explicit RBENV_VERSION (`rbenv shell`) is
  # a deliberate choice, so it still wins.
  local -x RBENV_VERSION=${RBENV_VERSION:-$(rbenv global 2>>$log)}

  # If rbenv points at "system", there is no rbenv-managed Ruby to update.
  local rb_ver
  rb_ver=$(rbenv version-name 2>>$log)
  if [[ -z $rb_ver || $rb_ver == system ]]; then
    result rbenv "rbenv gems" skip "no rbenv-managed Ruby selected (set: ${rb_ver:-none})"
    return
  fi

  local outdated
  outdated=$(rbenv exec gem outdated 2>>$log | awk '{print $1}')
  local n=$(nonempty_lines "$outdated")

  if (( n == 0 )); then
    result rbenv "rbenv gems" ok "already latest (ruby $rb_ver)"
    return
  fi

  if (( DRY_RUN )); then
    result rbenv "rbenv gems" dryrun "$n would update ($(short_list "$outdated"))"
    return
  fi

  progress $log "updating $n gem(s) ($(short_list "$outdated"))…"
  if rbenv exec gem update >>$log 2>&1; then
    rbenv rehash >>$log 2>&1
    local after
    after=$(rbenv exec gem outdated 2>>$log | awk '{print $1}')
    result rbenv "rbenv gems" ok "$(upgrade_detail "$outdated" "$after")"
  else
    result rbenv "rbenv gems" fail "$n attempted, some errors — see log"
  fi
}
