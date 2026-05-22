# vscode-extensions.sh — VS Code (and compatible) extensions
#
# Note: VS Code has no official bulk-update CLI command. Extensions
# auto-update inside the editor by default. This module reports the
# installed set rather than forcing a noisy reinstall of every extension.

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

  if (( DRY_RUN )); then
    result vscode "vscode extensions" dryrun "$n installed — VS Code auto-updates these in-app"
    return
  fi

  result vscode "vscode extensions" ok "$n installed (auto-updated in-app)"
}
