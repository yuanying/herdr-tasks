#!/usr/bin/env bash
# Host-local runtime bindings; TASK.md, STATE.md and worktrees remain backend-independent.
set -euo pipefail
umask 077
here="$(cd -P "$(dirname "$0")" && pwd)"
# shellcheck source=lib/pi-dialog.sh
source "$here/lib/pi-dialog.sh"

fail() { printf '%s\n' "$*" >&2; exit 1; }
# shellcheck source=lib/models.sh
source "$here/lib/models.sh"
# shellcheck source=lib/rex-recovery.sh
source "$here/lib/rex-recovery.sh"

usage() {
  fail 'usage: backend.sh detect | {claim|inspect|check|retire|model-plan|start|spawn|relaunch|session|state|wait|read|prompt|ack|answer|close-worker|stop} TASK_DIR [args]'
}

valid_id() {
  [[ "$2" =~ ^$1:[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$ ]]
}

detect() {
  valid_id block "${REX_BLOCK:-}" || fail 'run inside a Rex terminal with a full REX_BLOCK ID'
  echo rex
}

op="${1:-}"
if [[ "$op" == detect && $# == 1 ]]; then detect; exit; fi
[[ $# -ge 2 ]] || usage
task="$(cd -P -- "$2" && pwd)" || fail 'task directory does not exist'
shift 2
state_dir="$task/.herdr-tasks-runtime"
active="$state_dir/active"

# mkdir is exclusive. A crash leaving the lock behind is NOT proof that retry is safe.
lock() {
  mkdir -p -- "$state_dir"
  mkdir -- "$state_dir/lock" 2>/dev/null || fail "runtime locked: $state_dir/lock (inspect before clearing)"
  trap 'rmdir -- "$state_dir/lock"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

load_run() {
  [[ -f "$active" ]] || fail 'no active runtime claim'
  run="$(<"$active")"
  [[ "${run%/*}" == "$state_dir" && "${run##*/}" == run.* && -d "$run" ]] || fail 'invalid runtime claim'
}

rex() {
  # Use only the same-host server used by the terminal, never a default or autostart.
  command rex --autostart=false -S "$endpoint" "$@"
}

resolve_endpoint() {
  local explicit="${HERDR_TASKS_REX_ENDPOINT:-}" inherited="${REX_SERVER:-}"
  [[ "$explicit" != /* ]] || explicit="unix://$explicit"
  [[ "$inherited" != /* ]] || inherited="unix://$inherited"
  [[ -z "$explicit" || -z "$inherited" || "$explicit" == "$inherited" ]] ||
    fail 'explicit Rex endpoint conflicts with REX_SERVER'
  endpoint="${explicit:-$inherited}"
  [[ "$endpoint" == unix:///* ]] ||
    fail 'set HERDR_TASKS_REX_ENDPOINT to the host-local Rex Unix socket; no default server fallback'
}

verify_caller() {
  local blocks
  blocks="$(rex block ls -A -q --short=false)" || fail 'cannot verify this terminal on the Rex endpoint'
  [[ $(grep -Fxc -- "$REX_BLOCK" <<<"$blocks") == 1 ]] || fail 'this terminal is not unique on the selected Rex endpoint'
}

instance() {
  rex api call server.status | jq -er '.instance_id | strings | select(test("^[a-zA-Z0-9_-]+$"))'
}

require_version() {
  rex api call server.version | jq -e '
    (.api_revision | type == "number" and . >= 31) and
    (.rex_version | select(test("^[0-9]+[.][0-9]+[.][0-9]+$")) | split(".") | map(tonumber) >= [1,0,1])' >/dev/null ||
    fail 'requires Rex >= 1.0.1 and API revision >= 31'
}

require_run() {
  load_run
  [[ "$(<"$run/backend")" == "$backend" && "$(<"$run/host")" == "$(hostname)" ]] ||
    fail 'another backend or host owns this runtime; verify it stopped before retiring'
  resolve_endpoint
  [[ "$(<"$run/endpoint")" == "$endpoint" ]] || fail 'Rex endpoint does not match the claim'
  verify_caller
  if [[ -s "$run/root-request" && "$op" != start ]]; then
    root="$(<"$run/root-request")"
    load_session
    [[ $(session_present) == true ]] || fail 'recorded Rex session not confirmed'
    if [[ "$op" == check || "$op" == stop ]]; then return; fi
    load_block "$root"
    verify_block
    case "$op" in
      spawn|relaunch|close-worker|answer)
        [[ "$REX_BLOCK" == "$block" ]] || fail 'operate from the recorded root block' ;;
    esac
  elif [[ "$op" != start && "$op" != check ]]; then
    fail 'root not recorded'
  fi
}

load_session() {
  [[ -s "$run/session" ]] || fail 'Rex session unknown; inspect before any recovery'
  session="$(<"$run/session")"
  valid_id session "$session" || fail 'invalid Rex session ID'
}

session_present() {
  rex ls --json | jq -er --arg id "$session" '
    .sessions | if type != "array" or any(.[]; (.session_id | type) != "string") then error("unknown Rex session listing")
    elif ([.[] | select(.session_id == $id)] | length) > 1 then error("ambiguous Rex session ID")
    else any(.[]; .session_id == $id) end | tostring'
}

role_path() {
  [[ "$1" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || fail 'invalid agent name'
  role="$run/agents/$1"
}

reserve() {
  role_path "$1"
  mkdir -- "$role" || fail 'agent already reserved; inspect, never retry a start of uncertain outcome'
  printf '%s\n' "$2" >"$role/cwd"
}

load_block() {
  load_session
  role_path "$1"
  [[ -s "$role/block" ]] || fail 'agent block unknown; do not guess a block ID'
  block="$(<"$role/block")"
  valid_id block "$block" || fail 'invalid Rex block ID'
}

# A missing worker is recoverable only if it has not moved to another session.
block_present() {
  local blocks
  [[ -f "$active" && $(<"$active") == "$run" ]] || fail 'runtime changed'
  blocks="$(rex block ls -s "$session" -q --short=false)" || fail 'Rex block membership unknown'
  validate_blocks "$blocks"
  case $(grep -Fxc -- "$block" <<<"$blocks") in
    1) return 0 ;;
    0) blocks="$(rex block ls -A -q --short=false)" || fail 'cannot verify missing block'
       validate_blocks "$blocks"
       grep -Fxq -- "$REX_BLOCK" <<<"$blocks" && ! grep -Fxq -- "$block" <<<"$blocks" || fail 'block membership uncertain'
       return 1 ;;
    *) fail 'ambiguous block ID' ;;
  esac
}

validate_blocks() {
  local id
  while IFS= read -r id; do valid_id block "$id" || fail 'invalid Rex block listing'; done <<<"$1"
}

verify_block() {
  block_present || fail 'block missing from the recorded session'
}

block_call() { rex block call -s "$session" -b "$block" "$@"; }

close_block() {
  local payload
  payload="$(jq -cn --arg id "$block" '{block_id:$id}')"
  rex api call -s "$session" block.close "$payload" || fail 'worker close outcome unknown; inspect the old session'
}

verify_root_receipts() {
  local pid="$1" original="$2" records
  records="$(block_call program_resume_records)" || fail 'root resume records unavailable; no input sent'
  if jq -e '.records == []' <<<"$records" >/dev/null; then
    [[ "$original" == yes ]] || fail 'unreported root pi; no input sent'
    return
  fi
  jq -e --arg pid "$pid" --arg dir "$role/sessions" '
    [.records[] | select(.program == "pi" and (.owner.pid | tostring) == $pid)]
    | length == 1 and (.[0].command | .[0] == "pi" and
        [indices("--session-dir")[] as $i | .[$i+1]] == [$dir])' <<<"$records" >/dev/null ||
    fail 'cannot verify root pi receipt directory from foreground resume record; no input sent'
}

# A restored root can be operated manually. A worker cannot be adopted.
status() {
  local server recorded launched pid child app process result original=no
  server="$(instance)" || fail 'Rex instance unknown'
  if [[ -f "$role/launch" ]]; then
    read -r recorded launched <"$role/launch" || fail 'incomplete launch record'
  else
    recorded='' launched="$(<"$role/launched/pid")" || fail 'launch unknown'
  fi
  [[ "$launched" =~ ^[1-9][0-9]*$ ]] || fail 'invalid launch PID'
  if ! block_present; then echo stopped; return; fi
  process="$(block_call process)" || fail 'Rex process unavailable'
  result="$(jq -er '
    def pid: .pid | numbers | select(. > 0 and floor == .);
    select(has("last_exit") and has("child") and has("foreground"))
    | if .last_exit == null then
        "\(.child|pid) \(.foreground|pid) \(.foreground.argv0|strings|select(length > 0))"
      elif .foreground == null and (.last_exit.code | type == "number") then "exited"
      else error("uncertain Rex exit") end' <<<"$process")" || fail 'invalid Rex process response'
  if [[ "$result" == exited ]]; then echo stopped; return; fi
  read -r child pid app <<<"$result"
  if [[ "$child" == "$pid" && "${app##*/}" =~ ^-?(bash|zsh|sh|fish)$ ]]; then
    [[ "$role" == "$run/agents/$root" || "$recorded" != "$server" ]] || fail 'unexpected worker shell'
    echo stopped; return
  fi
  if [[ "$child" == "$launched" && "$pid" == "$launched" && ( -z "$recorded" || "$server" == "$recorded" ) ]]; then
    original=yes
  fi
  if [[ "$original" == yes && "${app##*/}" == node && $(jq -r '.foreground.script' <<<"$process") == */pi ]]; then
    echo starting; return
  fi
  if [[ "$role" == "$run/agents/$root" ]]; then
    if [[ "${app##*/}" != pi ]]; then echo foreign; return; fi
    if [[ "$op" == prompt ]]; then verify_root_receipts "$pid" "$original"; fi
  else
    [[ "$original" == yes && "${app##*/}" == pi ]] || fail 'worker is not the launched pi'
  fi
  [[ $(jq -er '.foreground.cwd' <<<"$process") == "$(<"$role/cwd")" && -d "$role/sessions" ]] ||
    fail 'cannot verify working or receipt directory'
  result="$(block_call program_status)" || fail 'Rex program status unavailable'
  jq -er --arg pid "$pid" '
    .records | if type != "array" then error("unknown Rex program status") else . end
    | [.[] | select((.id // "") == "" and .app == "pi" and (.owner.pid | tostring) == $pid)]
    | if length == 0 then "starting" elif length != 1 then error("ambiguous pi status") else
        .[0].state | select(. == "idle" or . == "working" or . == "blocked" or . == "done" or . == "error") end' <<<"$result"
}

panel_name() {
  [[ "$1" =~ ^panel-[a-z0-9]+(-[a-z0-9]+)+$ ]]
}

start_rex() {
  local name="$1" cwd="$2" model="$3" pi created
  pi="$(command -v pi)" || fail 'pi not found on PATH'
  [[ "$pi" == /* ]] || fail 'pi must be an executable path on the Rex server'
  if [[ "$op" == start ]]; then
    role_path "$name"
    configure_root
  fi
  if [[ "$op" != relaunch ]]; then
    reserve "$name" "$cwd"
    mkdir -- "$role/sessions"
    if [[ "$op" == spawn ]]; then
      # Persist launch overrides, not the resolved user/task defaults. Never source them.
      printf '%s\n' "$launch_role" "$explicit_agent" "$explicit_model" "$thinking" >"$role/spawn-options"
    fi
  fi
  local launcher=(/usr/bin/env -u PI_CODING_AGENT_SESSION_DIR "$pi" --model "$model")
  if [[ -n "$thinking" ]]; then launcher+=(--thinking "$thinking"); fi
  if [[ "$op" == relaunch ]]; then launcher+=(--continue); fi
  if [[ "$op" == start ]]; then launcher+=(--no-approve); fi
  launcher+=(--session-dir "$role/sessions")
  if [[ "$op" == relaunch ]]; then relaunch_rex; fi
  local server pid
  server="$(instance)" || fail 'cannot identify Rex before launch'
  local command=(--env "HERDR_TASKS_REX_ENDPOINT=$endpoint" -- "${launcher[@]}")
  if [[ "$op" == start ]]; then
    printf '%s\n' "$name" >"$run/root-request"
    created="$(rex new --json "$name" --cwd "$cwd" --shell=none "${command[@]}")" ||
      fail 'session creation unconfirmed; inspect the original server before recovery'
    session="$(jq -er '.session_id' <<<"$created")"
    block="$(jq -er '.initial_windows[0].block_ids | select(length == 1) | .[0]' <<<"$created")"
  else
    created="$(rex run --json -s "$session" --label "$name" --cwd "$cwd" --shell=none --focus=false "${command[@]}")" ||
      fail 'worker creation unconfirmed; inspect the original session before recovery'
    block="$(jq -er '.block_ids | select(length == 1) | .[0]' <<<"$created")"
  fi
  valid_id session "$session" && valid_id block "$block" || fail 'unknown Rex creation response; do not retry'
  if [[ "$op" == start ]]; then printf '%s\n' "$session" >"$run/session"; fi
  verify_block
  pid="$(block_call process | jq -er 'select(has("last_exit") and .last_exit == null)
    | .child.pid | numbers | select(. > 0 and floor == .)')" || fail 'launch unconfirmed; do not retry'
  [[ "$(instance)" == "$server" ]] || fail 'Rex changed during launch; do not retry'
  # Publish the block last. An interrupted launch remains reserved but unusable.
  printf '%s %s\n' "$server" "$pid" >"$role/launch"
  printf '%s\n' "$block" >"$role/block"
  jq -cn --arg session "$session" --arg block "$block" --arg model "$model" --arg thinking "$thinking" \
    '{session_id:$session,block_id:$block,agent:"pi",model:$model,
      thinking:(if $thinking == "" then null else $thinking end)}'
}

receipt() {
  local f
  for f in "$role"/sessions/*.jsonl; do
    [[ -f "$f" ]] || continue
    if jq -e --arg marker "$1" '
      select(.type == "message" and .message.role == "user") | .message.content
      | if type == "string" then . else .[] | select(.type == "text") | .text end
      | select(endswith($marker))' "$f" >/dev/null 2>&1; then return 0; fi
  done
  return 1
}

confirm_prompt() {
  local marker
  marker="$(<"$role/pending")"
  [[ "$marker" == 'herdr-tasks delivery: '* ]] && receipt "$marker" || return 1
  rm -- "$role/pending"
}

# Offline inspection must also work when the old backend is unreachable.
if [[ "$op" == inspect ]]; then
  [[ $# == 0 ]] || usage
  load_run
  (
    cd "$run"
    for key in backend host endpoint instance session root-request; do
      [[ ! -f "$key" ]] || printf '%s: %s\n' "$key" "$(<"$key")"
    done
    for agent in agents/*; do
      [[ -d "$agent" ]] || continue
      id=unrecorded
      [[ ! -s "$agent/block" ]] || id="$(<"$agent/block")"
      printf '  %s cwd=%s block=%s\n' "${agent##*/}" "$(<"$agent/cwd")" "$id"
      [[ ! -f "$agent/pending" ]] || printf '    delivery pending: %s\n' "$(<"$agent/pending")"
    done
  )
  exit
fi
backend="$(detect)"

case "$op" in
  claim)
    [[ $# == 0 || ( $# == 1 && "$1" == --verified-stopped ) ]] || usage
    lock
    [[ ! -e "$active" ]] || fail 'runtime already claimed (including starts of unknown outcome)'
    if [[ -e "$task/TASK.md" || -e "$task/STATE.md" || -d "$task/worktrees" || -e "$task/AGENTS.md" ]]; then
      [[ ${1:-} == --verified-stopped ]] || fail 'existing records: operator must verify the old runtime stopped'
    fi
    resolve_endpoint
    verify_caller
    require_version
    server="$(instance)" || fail 'cannot identify Rex server'
    run="$(mktemp -d "$state_dir/run.XXXXXXXX")"
    mkdir -- "$run/agents"
    printf '%s\n' "$backend" >"$run/backend"
    hostname >"$run/host"
    printf '%s\n' "$endpoint" >"$run/endpoint"
    printf '%s\n' "$server" >"$run/instance"
    printf '%s\n' "$run" >"$run/pointer"
    mv -- "$run/pointer" "$active"
    ;;
  retire)
    [[ $# == 1 && "$1" == --verified-stopped ]] || fail 'retire requires operator verification of the recorded runtime and all its processes'
    lock
    load_run
    # Human attestation; no negative API result is converted to a stop certificate.
    mv -- "$active" "$run/retired"
    ;;
  check)
    [[ $# == 0 ]] || usage
    require_run
    echo "$backend"
    ;;
  model-plan)
    # Print the plan for a separate launch; no socket access or reservation.
    [[ $# -ge 1 ]] || usage
    resolve_model "$task" "$@"
    if [[ "$selected_agent" != agy || "$1" != review-* ]]; then
      check_interactive_model
    fi
    printf 'agent: %s\nmodel: %s\n' "$selected_agent" "$selected_model"
    ;;
  start|spawn|relaunch)
    lock; require_run
    saved_agent='' saved_model='' saved_thinking=''
    if [[ "$op" == relaunch ]]; then
      [[ $# -ge 1 ]] || usage
      prepare_relaunch "$1"
    fi
    if [[ "$op" == start ]]; then
      [[ $# -ge 1 && ( "$1" == coord-* || "$1" == supervisor ) ]] || usage
      [[ ! -e "$run/root-request" ]] || fail 'session start already reserved; do not retry'
      name="$1" cwd="$task" launch_role=coordinator
      if [[ "$name" == supervisor ]]; then launch_role=supervisor; fi
      shift
    else
      if [[ "$op" == spawn ]]; then
        [[ $# -ge 2 ]] || usage
        cwd="$(cd -P -- "$2" && pwd)" || fail 'invalid worker cwd'
      fi
      if [[ "$1" == work-* ]]; then
        [[ "$cwd" == "$task/worktrees/"* ]] || fail 'worker cwd must be in the task worktrees'
      elif panel_name "$1"; then
        [[ "$(model_setting "$task/TASK.md" poteto-mode task)" == 有効 ]] || fail 'panel requires poteto-mode'
        [[ "$cwd" == "$task/notes/poteto/$1" ]] || fail 'panel cwd must be its own notes/poteto directory'
      else
        usage
      fi
      name="$1" launch_role=implement
      shift
      if [[ "$op" == spawn ]]; then
        shift
      elif [[ -f "$role/spawn-options" ]]; then
        {
          IFS= read -r launch_role && IFS= read -r saved_agent &&
            IFS= read -r saved_model && IFS= read -r saved_thinking
        } <"$role/spawn-options" || fail 'incomplete spawn options'
      fi
      if [[ ${1:-} == --role ]]; then
        [[ $# -ge 2 ]] || usage
        case "$2" in implement|design|review-of-astra|review-of-opus) launch_role="$2" ;; *) usage ;; esac
        shift 2
      fi
    fi
    thinking='' explicit_agent='' explicit_model=''
    model_args=("$task" "$launch_role")
    while (( $# )); do
      [[ $# -ge 2 && -n "$2" ]] || usage
      if [[ "$1" == --thinking ]]; then
        [[ -z "$thinking" ]] || fail 'duplicate --thinking'
        thinking="$2"
      else
        case "$1" in
          --agent) explicit_agent="$2" ;;
          --model) explicit_model="$2" ;;
        esac
        model_args+=("$1" "$2")
      fi
      shift 2
    done
    thinking="${thinking:-$saved_thinking}"
    case "$thinking" in
      ''|off|minimal|low|medium|high|xhigh|max) ;;
      *) fail 'invalid pi thinking level' ;;
    esac
    if [[ -z "$explicit_agent" && -n "$saved_agent" ]]; then
      explicit_agent="$saved_agent"
      model_args+=(--agent "$explicit_agent")
    fi
    if [[ -z "$explicit_model" && -n "$saved_model" ]]; then
      explicit_model="$saved_model"
      model_args+=(--model "$explicit_model")
    fi
    if panel_name "$name"; then
      [[ "$explicit_agent" == pi && -n "$explicit_model" ]] || fail 'panel requires explicit --agent pi --model'
    fi
    resolve_model "${model_args[@]}"
    check_interactive_model
    start_rex "$name" "$cwd" "$selected_model"
    ;;
  session)
    [[ $# == 0 ]] || usage
    require_run
    printf '%s\n' "$session"
    ;;
  state|wait|read)
    [[ $# == 1 ]] || usage
    require_run; load_block "$1"
    case "$op" in
      state) status ;;
      read) verify_block; rex capture -s "$session" -b "$block" --trim --unwrap | tail -n 120 ;;
      wait)
        while true; do
          current="$(status)" || fail 'wait stopped: agent state unknown'
          case "$current" in idle|done|blocked|error|stopped|foreign) echo "$current"; break ;; esac
          sleep 1
        done ;;
    esac
    ;;
  prompt|ack)
    lock; require_run
    if [[ "$op" == ack ]]; then
      [[ $# == 1 ]] || usage
      load_block "$1"
      [[ -f "$role/pending" ]] && confirm_prompt || fail 'no confirmed pi receipt; do not resend'
      exit
    fi
    [[ $# == 2 && -n "$2" ]] || usage
    load_block "$1"
    [[ "$block" != "$REX_BLOCK" ]] || fail 'do not send input to the calling agent'
    [[ ! -e "$role/pending" ]] || fail 'prior delivery unconfirmed; inspect and use ack only with a pi receipt; do not resend'
    jq -en --arg text "$2" '$text | explode | all(. == 10 or . == 9 or (. >= 32 and (. < 127 or . > 159)))' >/dev/null ||
      fail 'prompt contains terminal control characters'
    for _ in $(seq 1 30); do
      current="$(status)" || fail 'agent readiness unknown; no input sent'
      [[ "$current" != starting ]] && break
      sleep 1
    done
    [[ "$current" == idle || "$current" == done ]] || fail 'pi not at rest; no input sent'
    marker="herdr-tasks delivery: $(uuidgen)"
    # One write: bracketed paste, then Return. Never split submission into two RPCs.
    payload="$(jq -cn --arg block "$block" --arg data $'\e[200~'"$2"$'\n\n'"$marker"$'\e[201~\r' '{block_id:$block,args:{data:$data}}')"
    [[ $(status) == "$current" ]] || fail 'pi changed; no input sent'
    printf '%s\n' "$marker" >"$role/pending"
    rex api call -s "$session" com.superlogical.terminal.write "$payload" >/dev/null ||
      fail 'Rex input outcome unknown; do not resend'
    for _ in $(seq 1 30); do
      if confirm_prompt; then echo 'pi receipt confirmed'; exit; fi
      sleep 1
    done
    fail 'pi receipt not confirmed; inspect before recovery, do not resend'
    ;;
  answer)
    # Answers the pi dialog the coordinator (or the user through it) has already read.
    [[ $# == 3 && -n "$2" && -n "$3" ]] || usage
    lock; require_run; load_block "$1"
    [[ "$block" != "$REX_BLOCK" ]] || fail 'do not answer the calling agent'
    # Without a dialog, the keys would become a prompt in the pi editor.
    [[ "$(status)" == blocked ]] || fail 'pi is not blocked on a dialog; no input sent'
    screen() { rex capture -s "$session" -b "$block" --trim | tail -n 80; }
    pos="$(screen | pi_dialog_choice "$2" "$3")" || fail 'dialog changed or choice not offered; no input sent'
    read -r index count <<<"$pos"
    # Move to the top first; the cursor position is unknown. One write keeps the keys together.
    keys=''
    for (( i = 0; i < count; i++ )); do keys+=k; done
    for (( i = 0; i < index; i++ )); do keys+=j; done
    payload="$(jq -cn --arg block "$block" --arg data "$keys"$'\r' '{block_id:$block,args:{data:$data}}')"
    [[ $(status) == blocked ]] || fail 'dialog state changed; no input sent'
    rex api call -s "$session" com.superlogical.terminal.write "$payload" >/dev/null ||
      fail 'Rex input outcome unknown; inspect the dialog, do not answer again blindly'
    for _ in $(seq 1 10); do
      now="$(screen)" || fail 'cannot read the screen after answering; inspect before answering again'
      if ! pi_dialog_choice "$2" "$3" <<<"$now" >/dev/null 2>&1; then echo 'dialog answered'; exit; fi
      sleep 1
    done
    fail 'dialog still shown after answering; inspect before answering again'
    ;;
  close-worker)
    [[ $# == 1 ]] || usage
    [[ "$1" == work-* ]] || panel_name "$1" || usage
    lock; require_run; load_block "$1"; verify_block
    [[ "$block" != "$REX_BLOCK" ]] || fail 'cannot close the calling block'
    status >/dev/null
    close_block
    ;;
  stop)
    [[ $# == 0 ]] || usage
    lock; require_run
    blocks="$(rex block ls -s "$session" -q --short=false)" || fail 'Rex block membership unknown'
    if grep -Fxq -- "$REX_BLOCK" <<<"$blocks"; then fail 'stop requires a console outside the target session'; fi
    rex kill "$session" || fail 'Rex stop outcome unknown; verify on the old host'
    [[ "$(session_present)" == false ]] || fail 'Rex session removal unconfirmed'
    echo 'Rex session removed; operator must still verify all old processes before retire'
    ;;
  *) usage ;;
esac
