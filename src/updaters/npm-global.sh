# npm-global.sh — globally installed npm packages
#
# node/npm are commonly provided by a version manager (nvm here), whose PATH
# is absent in non-interactive/cron shells. To update the *same* node's
# globals whether run interactively or from cron, resolve nvm's default node
# explicitly rather than trusting whatever `npm` is on PATH (which in cron
# silently falls back to a different node, e.g. Homebrew's).

# _npm_bin — echo the npm to use, or nothing if none is resolvable
_npm_bin() {
  local default ver bin
  if [[ -r $HOME/.nvm/alias/default ]]; then
    default=$(<$HOME/.nvm/alias/default)
    # Only resolve plain versions (v22.19.0); named aliases (lts/*) fall through.
    if [[ $default == v[0-9]* ]]; then
      bin=$HOME/.nvm/versions/node/$default/bin/npm
      [[ -x $bin ]] && { print -r -- $bin; return }
    fi
  fi
  have npm && print -r -- npm
}

upd_npm() {
  local NPM=$(_npm_bin)
  [[ -z $NPM ]] && { result npm "npm globals" skip "npm not found"; return }
  local log=$(logfile_for npm)
  print -r -- "using npm: $NPM" >> $log

  local outdated names
  outdated=$($NPM outdated -g --parseable 2>>$log)
  names=$(print -r -- "$outdated" | awk -F: '{print $2}' | sed -E 's/@[^@]+$//')
  local n=$(nonempty_lines "$names")

  if (( n == 0 )); then
    result npm "npm globals" ok "already latest"
    return
  fi

  if (( DRY_RUN )); then
    result npm "npm globals" dryrun "$n would update ($(short_list "$names"))"
    return
  fi

  if $NPM update -g >>$log 2>&1; then
    result npm "npm globals" ok "$n updated ($(short_list "$names"))"
  else
    result npm "npm globals" warn "$n attempted, some errors — see log"
  fi
}
