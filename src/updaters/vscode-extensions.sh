# vscode-extensions.sh — VS Code (and compatible) extensions
#
# `code --update-extensions` (VS Code 1.86+) updates every extension from the
# CLI. Older builds don't know the flag — and VS Code hands unknown flags to
# Electron and opens a window — so probe `--help` first, and fall back to just
# reporting the installed set (the editor auto-updates them in-app anyway).

upd_vscode() {
  local CODE="" c
  for c in code code-insiders cursor codium; do
    if have $c; then CODE=$c; break; fi
  done
  if [[ -z $CODE ]]; then
    result vscode "vscode extensions" skip "no code CLI found"
    return
  fi
  local log=$(logfile_for vscode)

  local exts
  exts=$($CODE --list-extensions 2>>$log)
  print -r -- "$exts" >> $log
  local n=$(nonempty_lines "$exts")

  if (( n == 0 )); then
    result vscode "vscode extensions" ok "no extensions"
    return
  fi

  if ! $CODE --help 2>>$log | grep -q -- '--update-extensions'; then
    result vscode "vscode extensions" ok "$n installed ($CODE can't update from the CLI; auto-updated in-app)"
    return
  fi

  if (( DRY_RUN )); then
    result vscode "vscode extensions" dryrun "would check $n extension(s) for updates"
    return
  fi

  local out rc
  out=$($CODE --update-extensions 2>&1); rc=$?
  print -r -- "$out" >> $log

  local upd
  upd=$(print -r -- "$out" | sed -nE "s/^Extension '([^']+)' v.* was successfully updated\.$/\1/p")
  local u=$(nonempty_lines "$upd")

  if (( rc != 0 )) || print -r -- "$out" | grep -q 'Error while updating extension'; then
    result vscode "vscode extensions" fail "update errored — see log"
  elif (( u > 0 )); then
    result vscode "vscode extensions" ok "$u updated ($(short_list "$upd"))"
  else
    result vscode "vscode extensions" ok "already latest"
  fi
}
