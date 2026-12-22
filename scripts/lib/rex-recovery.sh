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

require_root_block() {
  root="$(<"$run/root-request")"
  load_block "$root"
  [[ "$block" == "$REX_BLOCK" ]] || fail 'run recovery from the recorded root block'
  local blocks
  blocks="$(rex block ls -s "$session" -q --short=false)" || fail 'cannot list restored blocks'
  [[ $(grep -Fxc -- "$block" <<<"$blocks") == 1 ]] || fail 'recorded root block not uniquely restored'
}

# An OSC resume record identifies the conversation, not just the program.
root_conversation() {
  local pid="$1" id files
  id="$(block_call program_resume_records | jq -er --arg pid "$pid" --arg dir "$role/sessions" '
    [.records[] | select(.program == "pi" and (.owner.pid | tostring) == $pid)]
    | select(length == 1) | .[0].command
    | select(. == ["pi", "--session", .[-1]] or . == ["pi", "--session-dir", $dir, "--session", .[-1]])
    | .[-1] | strings')" || return 1
  valid_id session "session:$id" || return 1
  files=("$role/sessions/"*"_$id.jsonl")
  [[ ${#files[@]} == 1 && -f "${files[0]}" && ! -L "${files[0]}" ]] || return 1
  jq -en --arg id "$id" 'input | .type == "session" and .id == $id' "${files[0]}" >/dev/null
}

readopt() {
  local old server info started agent archive item seen=' ' process candidate='' adopted child
  require_run changed-instance
  old="$(<"$run/instance")"
  info="$(rex api call server.status)" || fail 'cannot identify Rex server'
  server="$(jq -er '.instance_id | strings' <<<"$info")"
  started="$(jq -er '.started_at | strings' <<<"$info")" || fail 'unknown Rex start time'
  [[ "$old" =~ ^[a-zA-Z0-9_-]+$ && "$server" =~ ^[a-zA-Z0-9_-]+$ && "$old" != "$server" ]] || fail 'expected a changed Rex instance'
  require_version
  require_root_block
  [[ $(session_present) == true ]] || fail 'recorded Rex session not confirmed'
  for agent in "$run"/agents/*; do
    load_block "${agent##*/}"
    [[ "$seen" != *" $block "* ]] || fail 'ambiguous recorded block'
    seen+="$block "
    [[ ! -e "$agent/before-$old" ]] || fail 'partial readoption; inspect before stopped recovery'
  done
  load_block "$root"
  [[ $(<"$role/cwd") == "$task" && -d "$role/sessions" ]] || fail 'invalid root cwd or conversation directory'
  process="$(block_call process)" || fail 'cannot inspect restored root'
  child="$(jq -er '.child.pid | numbers' <<<"$process")" || fail 'cannot inspect host processes: unknown root child'
  if [[ ${1:-} != --check ]] && jq -e --arg cwd "$task" 'has("last_exit") and .last_exit == null and .foreground.cwd == $cwd
      and .foreground.argv0 == "pi"' <<<"$process" >/dev/null; then
    candidate="$(jq -r '.foreground.pid' <<<"$process")"
    if [[ ! "$child" =~ ^[1-9][0-9]*$ || ! "$candidate" =~ ^[1-9][0-9]*$ ]] || ! root_conversation "$candidate"; then
      candidate=''
    fi
  fi
  adopted="$(/usr/bin/python3 -I "$here/lib/check-rex-processes.py" "$run/agents" "$started" "$candidate" "$child" "$block")" ||
    fail 'old processes present or inspection failed; perform stopped recovery'
  [[ $(instance) == "$server" && $(<"$active") == "$run" ]] || fail 'Rex changed during recovery'
  if [[ ${1:-} == --check ]]; then echo 'recovery preflight passed'; return; fi
  configure_root
  # Publish the instance last. Any partial archive prevents a blind retry.
  for agent in "$run"/agents/*; do
    archive="$agent/before-$old"
    mkdir -- "$archive"
    for item in launched pending awaiting-relaunch; do
      if [[ -e "$agent/$item" ]]; then mv -- "$agent/$item" "$archive/"; fi
    done
    if [[ "$agent" == "$role" && -n "$adopted" ]]; then
      mkdir -- "$agent/launched"
      printf '%s\n' "$child" >"$agent/launched/shell"
      printf '%s\n' "$adopted" >"$agent/launched/pid"
    else
      printf '%s\n' "$server" >"$agent/awaiting-relaunch"
    fi
  done
  printf '%s %s -> %s\n' "$(date -u +%FT%TZ)" "$old" "$server" >>"$run/readopted"
  printf '%s\n' "$server" >"$run/next-instance"
  mv -- "$run/next-instance" "$run/instance"
  if [[ -n "$adopted" ]]; then echo "$root adopted"; else echo "$root awaiting relaunch"; fi
}

prepare_relaunch() {
  require_root_block
  if [[ "$1" != "$root" ]]; then
    # Only the relaunched coordinator may replace a worker's restored shell.
    local current
    current="$(status)" || fail 'cannot verify coordinator'
    [[ "$current" != starting ]] || fail 'coordinator not running'
    load_block "$1"
  fi
  [[ -s "$role/awaiting-relaunch" && $(<"$role/awaiting-relaunch") == "$(<"$run/instance")" && ! -e "$role/launched" ]] ||
    fail 'role not awaiting relaunch; do not retry an uncertain start'
  cwd="$(<"$role/cwd")"
  [[ -d "$role/sessions" && $(cd -P -- "$cwd" && pwd) == "$cwd" ]] || fail 'original conversation directory or cwd missing'
}

relaunch_rex() {
  local process shell foreground
  verify_block
  process="$(block_call process)" || fail 'cannot inspect restored shell'
  shell="$(jq -er 'select(has("last_exit") and .last_exit == null) | .child.pid' <<<"$process")"
  foreground="$(jq -er '.foreground.pid' <<<"$process")"
  [[ "$shell" =~ ^[1-9][0-9]*$ && $(<"/proc/$shell/comm") =~ ^-?(zsh|bash)$ ]] || fail 'expected restored shell'
  if [[ "$name" == "$root" ]]; then
    [[ "$shell" == "$PPID" && ( "$foreground" == "$$" || "$foreground" == "$shell" ) ]] || fail 'invoke directly from the restored root shell'
    [[ "$cwd" == "$task" ]] || fail 'unexpected root cwd'
    configure_root
    cd -P -- "$cwd"
    export HERDR_TASKS_REX_ENDPOINT="$endpoint"
    verify_instance
    rm -- "$role/awaiting-relaunch"
    # Consume the one-shot reservation before dropping the lock for interactive pi.
    rmdir -- "$state_dir/lock"
    trap - EXIT INT TERM
    exec "${launcher[@]}"
  fi
  [[ "$foreground" == "$shell" && "$block" != "$REX_BLOCK" ]] || fail 'worker block is not an idle shell'
  grep -zFxq -- "REX_BLOCK=$block" "/proc/$shell/environ" || fail 'cannot verify worker shell on the host'
  verify_instance
  rm -- "$role/awaiting-relaunch"
  close_block >/dev/null
}
