# cargo.sh — cargo-installed binaries (needs the cargo-update crate)

# _cargo_pending <install-update output> — names whose "Needs update" column
# says Yes. cargo-update prints this table for both -l and -a, which makes it
# the one reliable list: the rest of -a's output mixes in cargo's own
# "Updating crates.io index" lines, which are not packages.
_cargo_pending() {
  print -r -- "$1" | grep -iE '[[:space:]]yes[[:space:]]*$' | awk '{print $1}'
}

upd_cargo() {
  have cargo || { result cargo "cargo" skip "not installed"; return }
  local log=$(logfile_for cargo)

  if ! have cargo-install-update; then
    result cargo "cargo" skip "cargo-update not installed (cargo install cargo-update)"
    return
  fi

  if (( DRY_RUN )); then
    local pending
    pending=$(_cargo_pending "$(cargo install-update -l 2>>$log)")
    local n=$(nonempty_lines "$pending")
    if (( n == 0 )); then
      result cargo "cargo" ok "already latest"
    else
      result cargo "cargo" dryrun "$n would update ($(short_list "$pending"))"
    fi
    return
  fi

  # cargo builds updates from source, often for minutes; and unlike the
  # managers above there's no outdated list yet, so the hint shows every run.
  progress $log "checking for cargo updates (builds from source — can be slow)…"
  local out rc
  out=$(cargo install-update -a 2>&1); rc=$?
  print -r -- "$out" >> $log

  local upd=$(_cargo_pending "$out")
  local n=$(nonempty_lines "$upd")
  if (( rc != 0 )); then
    result cargo "cargo" fail "upgrade errored — see log"
  elif (( n == 0 )); then
    result cargo "cargo" ok "already latest"
  else
    result cargo "cargo" ok "$n updated ($(short_list "$upd"))"
  fi
}
