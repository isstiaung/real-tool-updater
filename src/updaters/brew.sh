# brew.sh — Homebrew formulas + cleanup

upd_brew_formulas() {
  have brew || { result brew_formulas "brew formulas" skip "not installed"; return }
  local log=$(logfile_for brew_formulas)

  # `brew update` is a silent git fetch that can take 30-60s. Without a hint
  # the whole tool looks frozen on its very first step.
  (( QUIET )) || print -r -- "${C_DIM}  refreshing Homebrew database (~30s, first run only)…${C_RESET}"
  brew update >>$log 2>&1

  local outdated
  outdated=$(brew outdated --formula --quiet 2>>$log)
  local n=$(nonempty_lines "$outdated")

  if (( n == 0 )); then
    result brew_formulas "brew formulas" ok "already latest"
    return
  fi

  if (( DRY_RUN )); then
    result brew_formulas "brew formulas" dryrun "$n would update ($(short_list "$outdated"))"
    return
  fi

  if brew upgrade --formula >>$log 2>&1; then
    result brew_formulas "brew formulas" ok "$n updated ($(short_list "$outdated"))"
  else
    result brew_formulas "brew formulas" warn "$n attempted, some errors — see log"
  fi
}

upd_brew_cleanup() {
  have brew || { result brew_cleanup "brew cleanup" skip "not installed"; return }
  local log=$(logfile_for brew_cleanup)

  if (( DRY_RUN )); then
    brew cleanup -ns >>$log 2>&1
    result brew_cleanup "brew cleanup" dryrun "would prune old versions & caches"
    return
  fi

  brew cleanup -s >>$log 2>&1
  local freed
  freed=$(grep -iE 'freed approximately' $log | tail -1 \
    | sed -E 's/.*approximately ([0-9.]+ ?[KMGT]?i?B).*/\1/')
  if [[ -n $freed && $freed != *approximately* ]]; then
    result brew_cleanup "brew cleanup" ok "$freed reclaimed"
  else
    result brew_cleanup "brew cleanup" ok "nothing to clean"
  fi
}
