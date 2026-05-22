# claude-code.sh — the Claude Code CLI

upd_claude() {
  have claude || { result claude "claude code" skip "not installed"; return }
  local log=$(logfile_for claude)

  local before
  before=$(claude --version 2>>$log | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)

  if (( DRY_RUN )); then
    result claude "claude code" dryrun "installed ${before:-unknown}; would check for update"
    return
  fi

  local out
  out=$(claude update 2>&1)
  print -r -- "$out" >> $log

  local after
  after=$(claude --version 2>>$log | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)

  if print -r -- "$out" | grep -qiE 'unknown command|no such|usage:|invalid'; then
    result claude "claude code" skip "self-managed (no update subcommand)"
  elif [[ -n $before && -n $after && $before != $after ]]; then
    result claude "claude code" ok "updated $before → $after"
  elif print -r -- "$out" | grep -qiE 'latest|up.?to.?date'; then
    result claude "claude code" ok "already latest (${after:-$before})"
  else
    result claude "claude code" ok "already latest (${after:-$before})"
  fi
}
