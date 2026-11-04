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
    return
  fi

  # The usual cause: a tool's environment points at a Python that's gone
  # (e.g. Homebrew removed the python@3.x it was built on). uv says so per
  # tool, and upgrading can't fix it — only a reinstall can, so say that.
  local broken
  broken=$(sed -nE 's/^warning: Tool `([^`]+)` environment not found.*/\1/p' $log | sort -u)
  local b=$(nonempty_lines "$broken")
  if (( b > 0 )); then
    result uv_tools "uv tools" fail "$b with a missing Python ($(short_list "$broken")) — reinstall each: uv tool install --reinstall <name>"
  else
    result uv_tools "uv tools" fail "upgrade errored — see log"
  fi
}

upd_uv_self() {
  have uv || { result uv_self "uv self" skip "not installed"; return }
  local log=$(logfile_for uv_self)

  if (( DRY_RUN )); then
    result uv_self "uv self" dryrun "would check uv version"
    return
  fi

  local out rc
  out=$(uv self update 2>&1); rc=$?
  print -r -- "$out" >> $log

  # A brew/pip-installed uv refuses to self-update (with a non-zero exit) —
  # that's "managed elsewhere", not a failure, so it's matched before rc.
  if print -r -- "$out" | grep -qiE 'only available|installed via|external package manager|not.*standalone'; then
    result uv_self "uv self" skip "managed externally (e.g. brew)"
  elif (( rc != 0 )); then
    result uv_self "uv self" fail "self-update failed — see log"
  elif print -r -- "$out" | grep -qiE 'up to date|on the latest'; then
    result uv_self "uv self" ok "already latest"
  elif print -r -- "$out" | grep -qiE 'updated|upgraded'; then
    local v
    v=$(print -r -- "$out" | grep -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | tail -1)
    result uv_self "uv self" ok "updated${v:+ to $v}"
  else
    result uv_self "uv self" ok "checked"
  fi
}
