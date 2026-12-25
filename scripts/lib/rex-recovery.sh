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

prepare_relaunch() {
  [[ "$1" == work-* ]] || panel_name "$1" || usage
  load_block "$1"
  local recorded
  for recorded in "$run"/agents/*/block; do
    [[ "$recorded" == "$role/block" || $(<"$recorded") != "$block" ]] || fail 'ambiguous recorded block'
  done
  cwd="$(<"$role/cwd")"
  [[ -d "$role/sessions" && $(cd -P -- "$cwd" && pwd) == "$cwd" ]] || fail 'original conversation directory or cwd missing'
}

relaunch_rex() {
  local archive item
  [[ $(status) == stopped ]] || fail 'only stopped workers can be relaunched'
  if block_present; then
    [[ $(status) == stopped ]] || fail 'worker changed before close'
    close_block >/dev/null
  fi
  # Consume the old block ID before requesting a new one. A lost reply must
  # leave the role unaddressable rather than invite a second launch.
  archive="$(mktemp -d "$role/previous.XXXXXXXX")"
  for item in block launch launched pending; do
    if [[ -e "$role/$item" ]]; then mv -- "$role/$item" "$archive/"; fi
  done
}
