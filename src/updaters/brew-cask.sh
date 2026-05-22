# brew-cask.sh — Homebrew casks

upd_brew_cask() {
  have brew || { result brew_cask "brew casks" skip "not installed"; return }
  local log=$(logfile_for brew_cask)

  # Non-greedy: skips casks that auto-update themselves, avoiding churn.
  local outdated
  outdated=$(brew outdated --cask --quiet 2>>$log)
  local n=$(nonempty_lines "$outdated")

  if (( n == 0 )); then
    result brew_cask "brew casks" ok "already latest"
    return
  fi

  if (( DRY_RUN )); then
    result brew_cask "brew casks" dryrun "$n would update ($(short_list "$outdated"))"
    return
  fi

  if brew upgrade --cask >>$log 2>&1; then
    result brew_cask "brew casks" ok "$n updated ($(short_list "$outdated"))"
  else
    result brew_cask "brew casks" warn "$n attempted, some errors — see log"
  fi
}
