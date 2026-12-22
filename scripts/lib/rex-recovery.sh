# Sourced by backend.sh. All changes run under the active claim's lock.
# Only a fresh start can replace this task's own retired root setting.
retired_root_dir() {
  local previous="${1%/agents/*}"
  [[ "$op" == start && "${previous%/*}" == "$state_dir" && "${previous##*/}" =~ ^run\.[a-zA-Z0-9]+$ &&
     "$previous" != "$run" && ! -L "$previous" && -f "$previous/retired" && $(<"$previous/retired") == "$previous" &&
     -s "$previous/root-request" && "$1" == "$previous/agents/$(<"$previous/root-request")/sessions" ]]
}

# Plain pi --continue must find this root's conversation without launch flags.
configure_root() {
  local dir="$task/.pi" settings="$task/.pi/settings.json" data='{}' tmp
  [[ ! -L "$dir" && ! -L "$settings" ]] || fail 'refusing symlinked pi settings'
  if [[ -e "$settings" ]]; then
    [[ -f "$settings" ]] || fail 'expected a pi settings file'
    data="$(jq -se 'select(length == 1 and (.[0] | type == "object")) | .[0]' "$settings")" || fail 'invalid pi project settings'
    if jq -e 'has("sessionDir")' <<<"$data" >/dev/null; then
      local existing
      existing="$(jq -er '.sessionDir | strings' <<<"$data")" || fail 'invalid pi sessionDir'
      if [[ "$existing" == "$role/sessions" ]]; then return; fi
      retired_root_dir "$existing" || fail 'another pi sessionDir is configured; inspect before recovery'
    fi
  fi
  mkdir -p -- "$dir"
  tmp="$(mktemp "$dir/settings.XXXXXXXX")"
  jq --arg path "$role/sessions" '.sessionDir = $path' <<<"$data" >"$tmp"
  mv -- "$tmp" "$settings"
}

# Compare Linux clock ticks, not wall time. Old launches recorded only a PID.
launch_alive() {
  local pid stat fields start
  pid="$(<"$1/pid")" || fail 'missing launch PID'
  [[ "$pid" =~ ^[1-9][0-9]*$ && -r /proc/self/stat ]] || fail 'invalid launch PID or missing procfs'
  [[ -d "/proc/$pid" ]] || return 1
  stat="$(<"/proc/$pid/stat")" || fail 'cannot inspect launch PID'
  read -ra fields <<<"${stat##*) }"
  [[ "${fields[19]:-}" =~ ^[0-9]+$ ]] || fail 'invalid process start time'
  if [[ -f "$1/starttime" ]]; then
    start="$(<"$1/starttime")"
    [[ "$start" =~ ^[0-9]+$ ]] || fail 'invalid launch start time'
    [[ "$start" == "${fields[19]}" ]] || return 1
  fi
}

prepare_relaunch() {
  [[ "$1" == work-* ]] || panel_name "$1" || usage
  load_block "$1"
  local recorded
  for recorded in "$run"/agents/*/block; do
    [[ "$recorded" == "$role/block" || $(<"$recorded") != "$block" ]] || fail 'ambiguous recorded block'
  done
  [[ $(status) == stopped ]] || fail 'only stopped workers can be relaunched'
  cwd="$(<"$role/cwd")"
  [[ -d "$role/sessions" && $(cd -P -- "$cwd" && pwd) == "$cwd" ]] || fail 'original conversation directory or cwd missing'
}

relaunch_rex() {
  local process shell foreground started archive item launch
  for launch in "$role/launched" "$role"/before-*/launched; do
    if [[ -f "$launch/pid" ]] && launch_alive "$launch"; then fail 'recorded worker PID still alive'; fi
  done
  if block_present; then
    process="$(block_call process)" || fail 'cannot inspect restored shell'
    shell="$(jq -er 'select(has("last_exit") and .last_exit == null) | .child.pid' <<<"$process")"
    foreground="$(jq -er '.foreground.pid' <<<"$process")"
    [[ "$shell" =~ ^[1-9][0-9]*$ && $(<"/proc/$shell/comm") =~ ^-?(zsh|bash)$ ]] || fail 'expected restored shell'
    [[ "$foreground" == "$shell" ]] || fail 'worker block is not an idle shell'
    grep -zFxq -- "REX_BLOCK=$block" "/proc/$shell/environ" || fail 'cannot verify worker shell on the host'
    started="$(rex api call server.status | jq -er '.started_at | strings')" || fail 'unknown Rex start time'
    /usr/bin/python3 -I "$here/lib/check-rex-processes.py" "$started" "$shell" "$block" ||
      fail 'old processes present or inspection failed'
    [[ $(block_call process | jq -er '.foreground.pid') == "$shell" ]] || fail 'worker foreground changed'
    close_block >/dev/null
  fi
  # Consume the old block ID before requesting a new one. A lost reply must
  # leave the role unaddressable rather than invite a second launch.
  archive="$(mktemp -d "$role/previous.XXXXXXXX")"
  for item in block launched pending awaiting-relaunch; do
    if [[ -e "$role/$item" ]]; then mv -- "$role/$item" "$archive/"; fi
  done
}
