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

  local out rc
  out=$(claude update 2>&1); rc=$?
  print -r -- "$out" >> $log

  local after
  after=$(claude --version 2>>$log | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)

  if print -r -- "$out" | grep -qiE 'unknown command|no such command'; then
    result claude "claude code" skip "self-managed (no update subcommand)"
  elif (( rc != 0 )); then
    result claude "claude code" fail "update failed — see log"
  elif [[ -n $before && -n $after && $before != $after ]]; then
    result claude "claude code" ok "updated $before → $after"
  else
    result claude "claude code" ok "already latest (${after:-$before})"
  fi
}
