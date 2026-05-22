# uv.sh — uv-managed tools and uv itself

upd_uv_tools() {
  have uv || { result uv_tools "uv tools" skip "not installed"; return }
  local log=$(logfile_for uv_tools)

  local list
  list=$(uv tool list 2>>$log | grep -vE '^(-|$)' | awk '{print $1}')
  local n=$(nonempty_lines "$list")

  if (( n == 0 )); then
    result uv_tools "uv tools" ok "no tools installed"
    return
  fi

  if (( DRY_RUN )); then
    result uv_tools "uv tools" dryrun "would check $n tool(s) ($(short_list "$list"))"
    return
  fi

  if uv tool upgrade --all >>$log 2>&1; then
    local upgraded
    upgraded=$(grep -iE 'updated|upgraded' $log \
      | grep -oE '[A-Za-z0-9_.-]+ v?[0-9][^ ]*' | awk '{print $1}' | sort -u)
    local u=$(nonempty_lines "$upgraded")
    if (( u == 0 )); then
      result uv_tools "uv tools" ok "already latest"
    else
      result uv_tools "uv tools" ok "$u updated ($(short_list "$upgraded"))"
    fi
  else
    result uv_tools "uv tools" warn "upgrade errored — see log"
  fi
}

upd_uv_self() {
  have uv || { result uv_self "uv self" skip "not installed"; return }
  local log=$(logfile_for uv_self)

  if (( DRY_RUN )); then
    result uv_self "uv self" dryrun "would check uv version"
    return
  fi

  local out
  out=$(uv self update 2>&1)
  print -r -- "$out" >> $log

  if print -r -- "$out" | grep -qiE 'only available|installed via|not.*standalone'; then
    result uv_self "uv self" skip "managed externally (e.g. brew)"
  elif print -r -- "$out" | grep -qiE 'up to date|already on the latest'; then
    result uv_self "uv self" ok "already latest"
  elif print -r -- "$out" | grep -qiE 'updated|upgraded'; then
    local v
    v=$(print -r -- "$out" | grep -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | tail -1)
    result uv_self "uv self" ok "updated${v:+ to $v}"
  else
    result uv_self "uv self" ok "checked"
  fi
}
