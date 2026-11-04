# brew-cask.sh — Homebrew casks

upd_brew_cask() {
  have brew || { result brew_cask "brew casks" skip "not installed"; return }
  local log=$(logfile_for brew_cask)

  # Casks read the index the formulas step refreshed (or failed to). That
  # step already reports the failure, so here it's a note, not a second fail.
  local stale=""
  (( ${BREW_INDEX_STALE:-0} )) && stale=" (stale index — see brew formulas)"

  # Non-greedy: skips casks that auto-update themselves, avoiding churn.
  local outdated
  outdated=$(brew outdated --cask --quiet 2>>$log)
  local n=$(nonempty_lines "$outdated")

  if (( n == 0 )); then
    result brew_cask "brew casks" ok "already latest$stale"
    return
  fi

  if (( DRY_RUN )); then
    result brew_cask "brew casks" dryrun "$n would update ($(short_list "$outdated"))$stale"
    return
  fi

  progress $log "upgrading $n cask(s) ($(short_list "$outdated"))…"
  if brew upgrade --cask >>$log 2>&1; then
    local after
    after=$(brew outdated --cask --quiet 2>>$log)
    result brew_cask "brew casks" ok "$(upgrade_detail "$outdated" "$after")$stale"
  else
    result brew_cask "brew casks" fail "$n attempted, some errors — see log"
  fi
}
