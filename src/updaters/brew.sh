# brew.sh — Homebrew formulas + cleanup

upd_brew_formulas() {
  have brew || { result brew_formulas "brew formulas" skip "not installed"; return }
  local log=$(logfile_for brew_formulas)

  # `brew update` is a silent git/API fetch that can take 30-60s. Without a
  # hint the whole tool looks frozen on its very first step. It runs under
  # --dry-run too: it refreshes Homebrew's own index (never an installed
  # package), and without it "what would update" is answered from stale data.
  (( QUIET )) || print -r -- "${C_DIM}  refreshing Homebrew's package index (can take ~30s)…${C_RESET}"
  BREW_INDEX_STALE=0
  brew update >>$log 2>&1 || BREW_INDEX_STALE=1

  local outdated
  outdated=$(brew outdated --formula --quiet 2>>$log)
  local n=$(nonempty_lines "$outdated")

  local state detail
  if (( n == 0 )); then
    state=ok detail="already latest"
  elif (( DRY_RUN )); then
    state=dryrun detail="$n would update ($(short_list "$outdated"))"
  elif brew upgrade --formula >>$log 2>&1; then
    local after
    after=$(brew outdated --formula --quiet 2>>$log)
    state=ok detail="$(upgrade_detail "$outdated" "$after")"
  else
    state=fail detail="$n attempted, some errors — see log"
  fi

  # A failed refresh (offline, or one broken third-party tap) means the
  # outdated list above came from a stale index, so "already latest" may be
  # untrue. Upgrading what brew does know about still goes ahead — a broken
  # tap shouldn't block every other formula — but the step counts as failed
  # so a cron run hears about it.
  if (( BREW_INDEX_STALE )); then
    [[ $state == ok ]] && state=fail
    detail+=" — but \`brew update\` failed, so this may be stale; see log"
  fi
  result brew_formulas "brew formulas" $state "$detail"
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
