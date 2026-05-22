# cargo.sh — cargo-installed binaries (needs the cargo-update crate)

upd_cargo() {
  have cargo || { result cargo "cargo" skip "not installed"; return }
  local log=$(logfile_for cargo)

  if ! have cargo-install-update; then
    result cargo "cargo" skip "cargo-update not installed (cargo install cargo-update)"
    return
  fi

  if (( DRY_RUN )); then
    local pending
    pending=$(cargo install-update -l 2>>$log | grep -iE '[[:space:]]yes[[:space:]]*$' \
      | awk '{print $1}')
    local n=$(nonempty_lines "$pending")
    if (( n == 0 )); then
      result cargo "cargo" ok "already latest"
    else
      result cargo "cargo" dryrun "$n would update ($(short_list "$pending"))"
    fi
    return
  fi

  if cargo install-update -a >>$log 2>&1; then
    local upd
    upd=$(grep -E '^[[:space:]]*Updating' $log | awk '{print $2}' | sort -u)
    local n=$(nonempty_lines "$upd")
    if (( n == 0 )); then
      result cargo "cargo" ok "already latest"
    else
      result cargo "cargo" ok "$n updated ($(short_list "$upd"))"
    fi
  else
    result cargo "cargo" warn "upgrade errored — see log"
  fi
}
