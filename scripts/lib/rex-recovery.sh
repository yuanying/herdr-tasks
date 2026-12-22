# Sourced by backend.sh. All changes run under the active claim's lock.
require_root_block() {
  root="$(<"$run/root-request")"
  load_block "$root"
  [[ "$block" == "$REX_BLOCK" ]] || fail 'run recovery from the recorded root block'
  local blocks
  blocks="$(rex block ls -s "$session" -q --short=false)" || fail 'cannot list restored blocks'
  [[ $(grep -Fxc -- "$block" <<<"$blocks") == 1 ]] || fail 'recorded root block not uniquely restored'
}

readopt() {
  local old server info started agent archive item seen=' '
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
  /usr/bin/python3 -I "$here/lib/check-rex-processes.py" "$run/agents" "$started" ||
    fail 'old processes present or inspection failed; perform stopped recovery'
  [[ $(instance) == "$server" ]] || fail 'Rex changed during recovery'
  # Publish the instance last. Any partial archive prevents a blind retry.
  for agent in "$run"/agents/*; do
    archive="$agent/before-$old"
    mkdir -- "$archive"
    for item in launched pending awaiting-relaunch; do
      if [[ -e "$agent/$item" ]]; then mv -- "$agent/$item" "$archive/"; fi
    done
    printf '%s\n' "$server" >"$agent/awaiting-relaunch"
  done
  printf '%s %s -> %s\n' "$(date -u +%FT%TZ)" "$old" "$server" >>"$run/readopted"
  printf '%s\n' "$server" >"$run/next-instance"
  mv -- "$run/next-instance" "$run/instance"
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
  verify_instance
  rm -- "$role/awaiting-relaunch"
  close_block >/dev/null
}
