# npm-global.sh — globally installed npm packages
#
# node/npm are commonly provided by a version manager (nvm here), whose PATH
# is absent in non-interactive/cron shells. To update the *same* node's
# globals whether run interactively or from cron, resolve nvm's default node
# explicitly rather than trusting whatever `npm` is on PATH (which in cron
# silently falls back to a different node, e.g. Homebrew's).

# _npm_bin — echo the absolute path of the npm to use, or nothing
_npm_bin() {
  local default d
  local -a found
  if [[ -r $HOME/.nvm/alias/default ]]; then
    default=$(<$HOME/.nvm/alias/default)
    default=${default#v}
    # `nvm alias default 22` stores just "22", so partial versions resolve to
    # the highest installed match (v22.10.1 beats v22.3.0). node/stable mean
    # "newest installed"; other named aliases (lts/*) fall through to PATH.
    case $default in
      node|stable) found=($HOME/.nvm/versions/node/v*(N/nOn)) ;;
      [0-9]*)      found=($HOME/.nvm/versions/node/v$default(N/)
                          $HOME/.nvm/versions/node/v$default.*(N/nOn)) ;;
    esac
    for d in $found; do
      [[ -x $d/bin/npm ]] && { print -r -- $d/bin/npm; return }
    done
  fi
  have npm && print -r -- $commands[npm]
}

# _npm_outdated <npm> <log> — names of outdated global packages
_npm_outdated() {
  $1 outdated -g --parseable 2>>$2 | awk -F: '{print $2}' | sed -E 's/@[^@]+$//'
}

upd_npm() {
  local NPM=$(_npm_bin)
  [[ -z $NPM ]] && { result npm "npm globals" skip "npm not found"; return }
  local log=$(logfile_for npm)
  print -r -- "using npm: $NPM" >> $log

  # npm is `#!/usr/bin/env node`, so it runs under whichever node PATH finds
  # first — in cron, Homebrew's — and then reads and updates *that* node's
  # globals. Putting npm's own directory first keeps it on its own node.
  local -x PATH=${NPM:h}:$PATH

  local names
  names=$(_npm_outdated $NPM $log)
  local n=$(nonempty_lines "$names")

  if (( n == 0 )); then
    result npm "npm globals" ok "already latest"
    return
  fi

  if (( DRY_RUN )); then
    result npm "npm globals" dryrun "$n would update ($(short_list "$names"))"
    return
  fi

  progress $log "updating $n npm global(s) ($(short_list "$names"))…"
  if $NPM update -g >>$log 2>&1; then
    result npm "npm globals" ok "$(upgrade_detail "$names" "$(_npm_outdated $NPM $log)")"
  else
    result npm "npm globals" fail "$n attempted, some errors — see log"
  fi
}
