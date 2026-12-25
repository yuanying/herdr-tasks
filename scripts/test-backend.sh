#!/usr/bin/env bash
set -euo pipefail

backend="$(cd -P "$(dirname "$0")" && pwd)/backend.sh"
d="$(mktemp -d)"
d="$(cd -P "$d" && pwd)"
trap 'rm -rf "$d"' EXIT
export FIXTURE="$d" PATH="$d/bin:$PATH" HOME="$d/home"
unset REX_SERVER REX_BLOCK HERDR_TASKS_REX_ENDPOINT
mkdir -p "$d/bin" "$d/task" "$d/supervisor"
export TEST_PID=123
export SESSION=session:00000000-0000-7000-8000-000000000001
export ROOT=block:00000000-0000-7000-8000-000000000002
export WORKER=block:00000000-0000-7000-8000-000000000003
export CONSOLE=block:00000000-0000-7000-8000-000000000004
export NEW_SERVER=unix:///tmp/test-rex.sock

# No real server, agent, delays or live task state is used by these tests.
cat >"$d/bin/rex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$3" == ssh://mac.test ]]; then
  FIXTURE="$FIXTURE/mac"
  SESSION=session:00000000-0000-7000-8000-000000000011
  WORKER=block:00000000-0000-7000-8000-000000000012
  # A devbox pi executable does not exist on the Mac.
  if [[ "$4" == new || "$4" == run ]]; then
    [[ " $* " != *" ${FIXTURE%/*}/bin/pi "* ]] || exit 127
  fi
  unset REPLACEMENT
  if [[ -e "$FIXTURE/transient" ]]; then rm "$FIXTURE/transient"; exit 4; fi
  if [[ "$4" == new ]]; then
    printf '%s\n' "${*: -1}" >"$FIXTURE/session-dir"
    ROOT=$WORKER
  else
    touch "$FIXTURE/no-root"
  fi
  if [[ "$4 $5" == 'block ls' ]]; then
    [[ ! -e "$FIXTURE/unreachable" ]] || exit 4
    if [[ "$6" != -A ]]; then [[ "$7" == "$SESSION" && ! -e "$FIXTURE/stopped" ]] || exit 3; fi
    if [[ ! -e "$FIXTURE/closed" && ! -e "$FIXTURE/absent" ]]; then echo "$WORKER"; fi
    if [[ -e "$FIXTURE/extra" ]]; then echo "$CONSOLE"; fi
    exit 0
  fi
  if [[ "$4" == run ]]; then rm -f "$FIXTURE/absent"; fi
else
  [[ "$1 $2 $3" == "--autostart=false -S $NEW_SERVER" ]] || exit 90
fi
shift 3
[[ ! -e "$FIXTURE/unreachable" ]] || exit 4
case "$1 $2" in
  'api call')
    if [[ "$3" == -s ]]; then
      [[ "$4" == "$SESSION" ]] || exit 92
      jq -e --arg block "${DEST:-$WORKER}" '.block_id == $block' <<<"$6" >/dev/null
      if [[ "$5" == block.close ]]; then
        [[ -n "${KEEP_BLOCK:-}" ]] || touch "$FIXTURE/closed"
        exit 0
      fi
      [[ "$5" == com.superlogical.terminal.write ]] || exit 92
      jq -c '.args' <<<"$6" >>"$FIXTURE/writes"
      rm -f "$FIXTURE/dialog"
      [[ ! -e "$FIXTURE/lost" ]] || exit 4
      dir="${RECEIPTS:-$(<"$FIXTURE/session-dir")}"
      jq -c '{type:"message",message:{role:"user",content:[{type:"text",text:(.args.data[6:-7])}]}}' <<<"$6" >"$dir/new.jsonl"
      exit
    fi
    case "$3" in
      server.status)
        instance=first-server
        [[ ! -e "$FIXTURE/restarted" ]] || instance=second-server
        jq -cn --arg instance "$instance" '{instance_id:$instance}' ;;
      server.version) jq -cn --arg version "${VERSION:-1.0.1}" --argjson rev "${REV:-31}" '{rex_version:$version,api_revision:$rev}' ;;
      *) exit 91 ;;
    esac ;;
  'ls --json')
    if [[ -e "$FIXTURE/stopped" ]]; then echo '{"sessions":[]}'; else
      jq -cn --arg id "$SESSION" '{sessions:[{session_id:$id}]}'
    fi ;;
  'kill '*)
    [[ "$2" == "$SESSION" ]] || exit 98
    touch "$FIXTURE/stopped" ;;
  'new --json')
    printf '%s\n' "$*" >>"$FIXTURE/new"
    [[ ! -e "$FIXTURE/lost-start" ]] || exit 4
    jq -cn --arg id "$SESSION" --arg root "$ROOT" '{session_id:$id,initial_windows:[{block_ids:[$root]}]}' ;;
  'run --json')
    [[ "$3 $4" == "-s $SESSION" ]] || exit 92
    until [[ "$1" == -- ]]; do
      if [[ "$1" == --cwd ]]; then printf '%s\n' "$2" >"$FIXTURE/cwd"; fi
      shift
    done
    shift
    printf '%s\n' "$@" >"$FIXTURE/worker-argv"
    # Capture the --session-dir argument supplied to pi by the launcher.
    dir="${*: -1}"
    printf '%s\n' "$dir" >"$FIXTURE/session-dir"
    if [[ -e "$FIXTURE/switch" ]]; then touch "$FIXTURE/restarted"; fi
    if [[ -e "$FIXTURE/restored" ]]; then WORKER="$REPLACEMENT"; fi
    jq -cn --arg worker "$WORKER" '{block_ids:[$worker]}' ;;
  'block ls')
    if [[ "$3" == -A ]]; then
      [[ -e "$FIXTURE/wrong-endpoint" || -e "$FIXTURE/incomplete" ]] && exit 0
      [[ -e "$FIXTURE/no-root" ]] || echo "$ROOT"
      echo "$CONSOLE"
      [[ -e "$FIXTURE/absent" ]] || echo "$WORKER"
      exit 0
    fi
    [[ "$3 $4" == "-s $SESSION" ]] || exit 93
    if [[ -n "${DROP_CALLER:-}" ]]; then touch "$FIXTURE/incomplete"; fi
    [[ ! -e "$FIXTURE/no-root" ]] && printf '%s\n' "$ROOT"
    [[ ! -e "$FIXTURE/moved" && ! -e "$FIXTURE/absent" ]] && echo "$WORKER"
    [[ -z "${REPLACEMENT:-}" ]] || echo "$REPLACEMENT"
    exit 0 ;;
  'capture -s')
    [[ "$4 $5" == "-b $WORKER" ]] || exit 96
    if [[ -e "$FIXTURE/dialog" ]]; then cat "$FIXTURE/dialog"; else echo ' > '; fi ;;
  'block call')
    [[ "$3 $4 $5" == "-s $SESSION -b" && ( "$6" == "$WORKER" || "$6" == "$ROOT" || "$6" == "${REPLACEMENT:-}" ) ]] || exit 94
    if [[ "$6" == "$ROOT" ]]; then
      pid=${ROOT_PID:-42}
      if [[ ${APP:-} == node ]]; then
        if [[ "$7" == process ]]; then
          echo '{"child":{"pid":40},"foreground":{"pid":42,"argv0":"node","script":"/usr/bin/pi"},"last_exit":null}'
        else
          echo '{"records":[]}'
        fi
        exit
      fi
      if [[ "$7" == process ]]; then
        jq -cn --argjson pid "$pid" --arg cwd "${ROOT_CWD:-$FIXTURE/recovery}" --arg app "${APP:-pi}" '{child:{pid:$pid},foreground:{pid:$pid,cwd:$cwd,argv0:$app},last_exit:null}'
      elif [[ "$7" == program_resume_records ]]; then
        if [[ -e "$FIXTURE/no-resume" ]]; then echo '{"records":[]}'; exit; fi
        jq -cn --arg dir "${RECEIPTS:-/elsewhere}" '{records:[{program:"pi",owner:{pid:42},command:["pi","--session-dir",$dir,"--session","id"]}]}'
      else
        jq -cn --argjson pid "$pid" '{records:[{app:"pi",state:"idle",owner:{pid:$pid}}]}'
      fi
      exit
    fi
    if [[ -e "$FIXTURE/restored" && "$6" == "$WORKER" && "$7" == process ]]; then
      SHELL_PID=77 pid=77
      if [[ -e "$FIXTURE/other-pi" ]]; then
        echo '{"child":{"pid":77},"foreground":{"pid":77,"argv0":"pi"},"last_exit":null}'
        exit
      fi
      [[ ! -e "$FIXTURE/busy" ]] || pid=99
      jq -cn --argjson shell "$SHELL_PID" --argjson pid "$pid" '{child:{pid:$shell,argv0:"/bin/zsh"},foreground:{pid:$pid,argv0:"-zsh"},last_exit:null}'
      exit
    fi
    case "$7" in
      process)
        if [[ -n "${PROCESS:-}" ]]; then echo "$PROCESS"; exit; fi
        jq -cn --arg cwd "$(<"$FIXTURE/cwd")" --argjson pid "$TEST_PID" '{child:{pid:$pid},foreground:{pid:$pid,cwd:$cwd,argv0:"pi"},last_exit:null}' ;;
      program_status)
        state=idle
        [[ -e "$FIXTURE/dialog" && -z "${STALE_DIALOG:-}" ]] && state=blocked
        jq -cn --arg state "$state" --argjson pid "$TEST_PID" '{records:[{app:"pi",state:$state,owner:{pid:$pid}}]}' ;;
      *) exit 95 ;;
    esac ;;
  *) echo "unexpected rex command: $*" >&2; exit 97 ;;
esac
EOF
printf '#!/bin/sh\nexit 99\n' >"$d/bin/pi"
cat >"$d/bin/ssh" <<'EOF'
#!/usr/bin/env bash
set -eu
while [[ "$1" == -o ]]; do shift 2; done
[[ "$1" == mac.test && ! -e "$FIXTURE/mac/offline" ]] || exit 255
shift
HOME="$FIXTURE/mac" bash -c "$*"
EOF
printf '#!/bin/sh\nexit 0\n' >"$d/bin/sleep"
chmod +x "$d/bin/sleep" "$d/bin/rex" "$d/bin/pi" "$d/bin/ssh"

reject() {
  if "$@" >"$d/rejected" 2>&1; then
    echo "unexpected success: $*" >&2
    exit 1
  fi
}

# A CLI on PATH alone does not identify a Rex terminal.
reject bash "$backend" detect

# A second controller cannot claim a task until an operator verifies the original was stopped.
export REX_SERVER="$NEW_SERVER" REX_BLOCK="$ROOT"
bash "$backend" claim "$d/task"
printf 'existing task record\n' >"$d/task/TASK.md"
reject bash "$backend" claim "$d/task" --verified-stopped
bash "$backend" retire "$d/task" --verified-stopped
bash "$backend" claim "$d/task" --verified-stopped
# Plain pi --continue and the root launcher must resolve the same isolated directory.
mkdir "$d/task/.pi"
printf '%s\n' '{"theme":"dark"}' >"$d/task/.pi/settings.json"
bash "$backend" start "$d/task" coord-test
root_dir=$(jq -er 'select(.theme == "dark") | .sessionDir' "$d/task/.pi/settings.json")
[[ -d "$root_dir" && "$root_dir" == "$d/task/"*/agents/coord-test/sessions ]]
# Project trust must not block the first prompt to a newly launched root.
grep -Fwq -- --no-approve "$d/new"
[[ "$(grep -c '^' "$d/new")" == 1 ]]
[[ "$(<"$d/task/TASK.md")" == 'existing task record' ]]

# A Rex worker is launched in the task's recorded session; receipt proves the multiline input reached pi.
mkdir -p "$d/task/worktrees/worker"
bash "$backend" spawn "$d/task" work-test "$d/task/worktrees/worker"
bash "$backend" prompt "$d/task" work-test $'first line\nsecond line'
jq -e '.data | contains("first line\nsecond line")' "$d/writes" >/dev/null
[[ "$(bash "$backend" state "$d/task" work-test)" == idle ]]

# Dialog keys sent to a pi at rest would become a prompt, so an idle worker gets none.
reject bash "$backend" answer "$d/task" work-test 'Auto mode permission ask' 'Yes'
[[ "$(grep -c '^' "$d/writes")" == 1 ]]

# A blocked worker gets the keys for the named choice and Enter in a single write.
printf '%s\n' '──────' '' ' Auto mode permission ask' ' Rule: Bash(git push:*)' '' ' → Yes' '   No' '' \
  ' ↑↓ navigate  enter select  esc cancel' '' '──────' >"$d/permission"
cp "$d/permission" "$d/dialog"
# A stale dialog on screen is not permission to send keys to an idle pi.
STALE_DIALOG=1 reject bash "$backend" answer "$d/task" work-test 'Auto mode permission ask' 'No'
[[ "$(grep -c '^' "$d/writes")" == 1 ]]
REX_BLOCK="$CONSOLE" reject bash "$backend" answer "$d/task" work-test 'Auto mode permission ask' 'No'
grep -Fq 'recorded root block' "$d/rejected"
bash "$backend" answer "$d/task" work-test 'Auto mode permission ask' 'No'
[[ "$(tail -n 1 "$d/writes")" == '{"data":"kkj\r"}' ]]

# A block moved outside the recorded session is not a prompt destination.
touch "$d/moved"
reject bash "$backend" prompt "$d/task" work-test 'wrong session'
[[ "$(grep -c '^' "$d/writes")" == 2 ]]
rm "$d/moved"

# A transport failure during input leaves it pending; another invocation must not submit again.
touch "$d/lost"
reject bash "$backend" prompt "$d/task" work-test 'uncertain'
rm "$d/lost"
reject bash "$backend" prompt "$d/task" work-test 'no automatic retry'
[[ "$(grep -c '^' "$d/writes")" == 3 ]]

# The implementation model in pi's launch argv comes from the most specific layer.
# A role key outside the TASK.md execution environment must not override user settings.
expect_model() {
  local actual
  actual="$(awk '$0 == "--model" {getline; print}' "$d/worker-argv")"
  if [[ "$actual" != "$1" ]]; then
    printf 'expected pi model %s, got %s\n' "$1" "$actual" >&2
    exit 1
  fi
}
expect_model openai/gpt-6.3-astra
mkdir -p "$HOME/.config/herdr-tasks"
printf 'model.implement: user-provider/user-model\n' >"$HOME/.config/herdr-tasks/models"
printf '## 背景\n\n- model.implement: wrong/section\n' >"$d/task/TASK.md"
bash "$backend" spawn "$d/task" work-user "$d/task/worktrees/worker"
expect_model user-provider/user-model
printf '\n## 実行環境\n\n- model.implement: task-provider/task-model\n' >>"$d/task/TASK.md"
bash "$backend" spawn "$d/task" work-task "$d/task/worktrees/worker"
expect_model task-provider/task-model
bash "$backend" spawn "$d/task" work-explicit "$d/task/worktrees/worker" --model cli-provider/cli-model
expect_model cli-provider/cli-model

# An unsupported interactive role is rejected without consuming the worker name or launching pi.
reject bash "$backend" spawn "$d/task" work-review "$d/task/worktrees/worker" --role review-of-opus
grep -F 'review-agy.sh' "$d/rejected" >/dev/null
expect_model cli-provider/cli-model
printf '%s\n' '- agent.review-of-opus: agy' >>"$d/task/TASK.md"
bash "$backend" spawn "$d/task" work-review "$d/task/worktrees/worker" --role review-of-opus --agent pi --model cli-provider/reviewer
expect_model cli-provider/reviewer

# A failed probe never releases the claim.
touch "$d/unreachable"
reject bash "$backend" state "$d/task" work-test
reject bash "$backend" claim "$d/task" --verified-stopped
# Preview a Rex launch without contacting the unavailable server.
plan="$(bash "$backend" model-plan "$d/task" design --model explicit-model)"
test "$plan" = $'agent: pi\nmodel: explicit-model'
rm "$d/unreachable"

# A lost launch reply leaves a reservation even when the server remains reachable.
mkdir "$d/lost-task"
bash "$backend" claim "$d/lost-task"
touch "$d/lost-start"
reject bash "$backend" start "$d/lost-task" coord-lost
rm "$d/lost-start"
reject bash "$backend" start "$d/lost-task" coord-other
[[ "$(grep -c '^' "$d/new")" == 2 ]]

# The supervisor is a Rex root in its own directory, rather than borrowing a task's session.
bash "$backend" claim "$d/supervisor"
bash "$backend" start "$d/supervisor" supervisor
[[ "$(grep -c '^' "$d/new")" == 3 ]]

# Stop must not terminate the caller before it can verify that removal took place.
reject bash "$backend" stop "$d/supervisor"
[[ ! -e "$d/stopped" ]]
export REX_BLOCK="$CONSOLE"

# A missing root must not prevent an outside console from stopping the session.
touch "$d/no-root"
bash "$backend" check "$d/supervisor"
bash "$backend" stop "$d/supervisor"
rm "$d/no-root"
# Even a successful stop does not authorize a new start until the operator checks old processes.
reject bash "$backend" claim "$d/supervisor"
bash "$backend" retire "$d/supervisor" --verified-stopped
bash "$backend" claim "$d/supervisor"

# A bare Rex terminal detects as Rex but must supply a socket whose server owns that block.
unset REX_SERVER
[[ "$(bash "$backend" detect)" == rex ]]
mkdir "$d/bare"
reject bash "$backend" claim "$d/bare"
export HERDR_TASKS_REX_ENDPOINT="$NEW_SERVER"
touch "$d/wrong-endpoint"
reject bash "$backend" claim "$d/bare"
rm "$d/wrong-endpoint"
bash "$backend" claim "$d/bare"
bash "$backend" start "$d/bare" coord-bare --model cli-provider/coordinator
# A root override is applied while the resolved Rex endpoint is still passed to pi.
grep -F -- "--env HERDR_TASKS_REX_ENDPOINT=$NEW_SERVER" "$d/new" | grep -F -- '--model cli-provider/coordinator' >/dev/null

# A stopped poteto task can resume on Rex, without enabling panels from prose alone.
rm "$d/stopped"
export REX_BLOCK="$ROOT"
t="$d/poteto"
seat=panel-demo-1
dir="$t/notes/poteto/$seat"
mkdir -p "$dir" "$t/worktrees/demo"
printf '## 実行環境\n- poteto-mode: 有効\n' >"$t/TASK.md"
bash "$backend" claim "$t" --verified-stopped
bash "$backend" start "$t" coord-demo |
  jq -e 'has("thinking") and .thinking == null' >/dev/null
printf '## 背景\n- poteto-mode: 有効\n' >"$t/TASK.md"
reject bash "$backend" spawn "$t" "$seat" "$dir" --agent pi --model demo/seat
grep -Fq 'panel requires poteto-mode' "$d/rejected"
printf '## 実行環境\n- poteto-mode: 有効\n' >"$t/TASK.md"

# Neither kind of agent can use the other's cwd or another seat's directory.
reject bash "$backend" spawn "$t" work-demo "$dir"
reject bash "$backend" spawn "$t" "$seat" "$t/worktrees/demo" --agent pi --model demo/seat
reject bash "$backend" spawn "$t" panel-demo-2 "$dir" --agent pi --model demo/seat
ln -s "$t/worktrees/demo" "$t/notes/poteto/panel-demo-3"
reject bash "$backend" spawn "$t" panel-demo-3 "$t/notes/poteto/panel-demo-3" --agent pi --model demo/seat

# Invalid effort does not reserve the name; pi receives the explicit model and effort.
reject bash "$backend" spawn "$t" work-demo "$t/worktrees/demo" --thinking typo
grep -Fq 'invalid pi thinking level' "$d/rejected"
bash "$backend" spawn "$t" work-demo "$t/worktrees/demo" --role design --agent pi --model demo/pr --thinking high
expect_model demo/pr
if grep -Fxq -- --no-approve "$d/worker-argv"; then exit 1; fi
[[ "$(awk '$0 == "--thinking" {getline; print}' "$d/worker-argv")" == high ]]

# A missing explicit model must not fall back to the role or consume the seat name.
reject bash "$backend" spawn "$t" "$seat" "$dir" --agent pi
grep -Fq 'panel requires explicit --agent pi --model' "$d/rejected"
bash "$backend" spawn "$t" "$seat" "$dir" --agent pi --model demo/seat --thinking xhigh |
  jq -e '.thinking == "xhigh"' >/dev/null
expect_model demo/seat
if grep -Fxq -- --no-approve "$d/worker-argv"; then exit 1; fi
[[ "$(awk '$0 == "--thinking" {getline; print}' "$d/worker-argv")" == xhigh ]]

# A blocked agent can be inspected but must not receive a prompt.
cp "$d/permission" "$d/dialog"
[[ "$(bash "$backend" wait "$t" "$seat")" == blocked ]]
bash "$backend" read "$t" "$seat" | grep -q 'Auto mode permission ask'
reject bash "$backend" prompt "$t" "$seat" 'not yet'
grep -Fq 'pi not at rest' "$d/rejected"
rm "$d/dialog"

# A late JSONL receipt clears the panel's pending send without resubmitting it.
touch "$d/lost"
reject bash "$backend" prompt "$t" "$seat" 'first'
rm "$d/lost"
reject bash "$backend" ack "$t" "$seat"
grep -Fq 'no confirmed pi receipt' "$d/rejected"
tail -1 "$d/writes" | jq -c '{type:"message",message:{role:"user",content:.data[6:-7]}}' >"$(<"$d/session-dir")/late.jsonl"
bash "$backend" ack "$t" "$seat"
bash "$backend" prompt "$t" "$seat" 'next'

# An unfinished later JSONL must not hide a receipt already recorded by pi.
printf '{"type":' >"$(<"$d/session-dir")/unfinished.jsonl"
bash "$backend" prompt "$t" "$seat" 'receipt before incomplete file'

# Only the root may close this seat, and closing does not free its reservation.
REX_BLOCK="$WORKER" reject bash "$backend" close-worker "$t" "$seat"
grep -Fq 'recorded root block' "$d/rejected"
[[ ! -e "$d/closed" ]]
bash "$backend" close-worker "$t" "$seat"
[[ -e "$d/closed" ]]
reject bash "$backend" spawn "$t" "$seat" "$dir" --agent pi --model demo/seat
grep -Fq 'agent already reserved' "$d/rejected"

# Never redirect an existing project to a different conversation directory.
mkdir -p "$d/conflict/.pi"
printf '%s\n' '{"sessionDir":"/other"}' >"$d/conflict/.pi/settings.json"
bash "$backend" claim "$d/conflict"
reject bash "$backend" start "$d/conflict" coord-conflict
jq -e '.sessionDir == "/other"' "$d/conflict/.pi/settings.json" >/dev/null

# A new claim can replace this task's retired root sessionDir.
bash "$backend" retire "$d/bare" --verified-stopped
bash "$backend" claim "$d/bare" --verified-stopped
bash "$backend" start "$d/bare" coord-new
new_run=$(<"$d/bare/.herdr-tasks-runtime/active")
[[ $(jq -er .sessionDir "$d/bare/.pi/settings.json") == "$new_run/agents/coord-new/sessions" ]]

t="$d/recovery"
mkdir "$t"
# A server upgrade must not prevent a fresh claim either.
VERSION=1.1.0 REV=32 bash "$backend" claim "$t"
bash "$backend" start "$t" coord-test
receipts=$(jq -r .sessionDir "$t/.pi/settings.json")
launch=${receipts%/*}/launched
touch "$d/no-resume"
# Fresh pi has no resume command until it receives this first prompt.
REX_BLOCK="$CONSOLE" DEST="$ROOT" RECEIPTS="$receipts" \
  bash "$backend" prompt "$t" coord-test 'first root prompt'
grep -Fq -- "--session-dir $receipts" "$d/new"
writes=$(wc -l <"$d/writes")
# A manual pi without a report cannot inherit the original launch's destination.
ROOT_PID=88 REX_BLOCK="$CONSOLE" DEST="$ROOT" RECEIPTS="$receipts" \
  reject bash "$backend" prompt "$t" coord-test 'manual pi without a report'
# A restart invalidates even an identical PID for an unreported root.
touch "$d/restarted"
REX_BLOCK="$CONSOLE" DEST="$ROOT" RECEIPTS="$receipts" \
  reject bash "$backend" prompt "$t" coord-test 'reused pid'
grep -Fq 'no input sent' "$d/rejected"
[[ $(wc -l <"$d/writes") == "$writes" ]]
rm "$d/no-resume"
mkdir -p "$t/worktrees/test"
# A manually resumed old root has only a PID and shell, not a server identity.
rm "${receipts%/*}/launch"
mkdir "$launch"
echo 41 >"$launch/pid"
echo 40 >"$launch/shell"
[[ $(bash "$backend" state "$t" coord-test) == idle ]]
# A project setting cannot authorize a send if the foreground pi reports a different directory.
REX_BLOCK="$CONSOLE" reject bash "$backend" prompt "$t" coord-test 'wrong destination'
grep -Fq 'cannot verify root pi receipt directory' "$d/rejected"
# Older roots use an explicit --session-dir without project settings.
rm "$t/.pi/settings.json"
REX_BLOCK="$CONSOLE" DEST="$ROOT" RECEIPTS="$receipts" \
  bash "$backend" prompt "$t" coord-test 'manual pi receives a message'
# Even a matching resume record cannot authorize input outside the root directory.
ROOT_CWD="$t/worktrees/test" REX_BLOCK="$CONSOLE" DEST="$ROOT" RECEIPTS="$receipts" \
  reject bash "$backend" prompt "$t" coord-test 'wrong root directory'
# A manually resumed root is starting, not foreign, before its first OSC.
[[ $(APP=node bash "$backend" state "$t" coord-test) == starting ]]
[[ $(APP=zsh bash "$backend" state "$t" coord-test) == stopped ]]
export APP=codex
[[ $(bash "$backend" state "$t" coord-test) == foreign ]]
REX_BLOCK="$CONSOLE" reject bash "$backend" prompt "$t" coord-test 'not for codex'
grep -Fq 'no input sent' "$d/rejected"

# Only the recorded root can manage workers, even when it is no longer pi.
REX_BLOCK="$CONSOLE" reject bash "$backend" spawn "$t" work-test "$t/worktrees/test"
grep -Fq 'recorded root block' "$d/rejected"
bash "$backend" spawn "$t" work-test "$t/worktrees/test" --role review-of-astra --thinking high
old_dir=$(<"$d/session-dir")
role=${old_dir%/*}
rm "$d/closed"

# Worker identity comes from the launch, not the older claim.
[[ $(bash "$backend" state "$t" work-test) == idle ]]
reject bash "$backend" relaunch "$t" work-test
TEST_PID=777 reject bash "$backend" prompt "$t" work-test 'different child'
# A matched launch may still show the shell wrapper before exec.
[[ $(PROCESS='{"child":{"pid":123},"foreground":{"pid":123,"argv0":"bash"},"last_exit":null}' bash "$backend" state "$t" work-test) == idle ]]
# Incomplete process information is not evidence of exit.
PROCESS='{"child":{"pid":123},"foreground":null}' reject bash "$backend" state "$t" work-test
PROCESS='{"last_exit":"unknown"}' reject bash "$backend" relaunch "$t" work-test
# An exit without a remaining foreground is positive evidence of stop.
[[ $(PROCESS='{"last_exit":{"exit_code":127,"error":"exit status 127"},"home":"/Users/yuanying"}' bash "$backend" state "$t" work-test) == stopped ]]
rm "$d/restarted"
# An identical foreground PID on a replacement server must not receive input.
reject bash "$backend" prompt "$t" work-test 'different instance'
touch "$d/restored"
export REPLACEMENT=block:00000000-0000-7000-8000-000000000005
[[ $(bash "$backend" state "$t" work-test) == stopped ]]
# A different foreground pi must not be mistaken for a stopped worker.
touch "$d/other-pi"
reject bash "$backend" state "$t" work-test
rm "$d/other-pi"
REX_BLOCK="$CONSOLE" reject bash "$backend" relaunch "$t" work-test
grep -Fq 'recorded root block' "$d/rejected"
# Never close a restored worker running another foreground program.
touch "$d/busy"
reject bash "$backend" relaunch "$t" work-test
[[ ! -e "$d/closed" ]]
rm "$d/busy"

# Continue exactly once in a fresh block with the same conversation directory.
bash "$backend" relaunch "$t" work-test | jq -e --arg id "$REPLACEMENT" '.block_id == $id' >/dev/null
[[ -e "$d/closed" && $(<"$d/session-dir") == "$old_dir" ]]
grep -Fxq -- --continue "$d/worker-argv"
# Reviewers must not silently switch to the implementation model.
expect_model claude-bridge/claude-opus-5-5
grep -Fxq high "$d/worker-argv"
[[ $(bash "$backend" state "$t" work-test) == idle ]]
reject bash "$backend" relaunch "$t" work-test
grep -Fq 'only stopped workers' "$d/rejected"
# Before per-role instances, a live worker recorded only its PID.
rm "$role/launch"
mkdir "$role/launched"
echo "$TEST_PID" >"$role/launched/pid"
[[ $(bash "$backend" wait "$t" work-test) == idle ]]
DEST="$REPLACEMENT" bash "$backend" prompt "$t" work-test 'legacy worker'

# A lost worker block can be replaced, but a block moved to a different session cannot.
echo "$WORKER" >"$role/block"
touch "$d/moved"
reject bash "$backend" relaunch "$t" work-test
grep -Fq 'block membership uncertain' "$d/rejected"
rm "$d/moved" "$d/closed"
touch "$d/absent"
# A partial all-block listing is not proof of removal.
DROP_CALLER=1 reject bash "$backend" state "$t" work-test
rm "$d/incomplete"
bash "$backend" relaunch "$t" work-test --thinking low
[[ ! -e "$d/closed" ]]
grep -Fxq low "$d/worker-argv"
# A restart during creation leaves a reservation, never an actionable launch.
rm "$d/absent" "$d/restored"
touch "$d/switch"
reject bash "$backend" spawn "$t" work-race "$t/worktrees/test"
reject bash "$backend" spawn "$t" work-race "$t/worktrees/test"
reject bash "$backend" relaunch "$t" work-race
reject bash "$backend" prompt "$t" work-race 'unconfirmed start'
# Retain the block ID for inspection and explicit cleanup even without launch confirmation.
bash "$backend" read "$t" work-race
bash "$backend" close-worker "$t" work-race
[[ -e "$d/closed" ]]
# A remote worktree may predate the copy, but unrelated task files must survive.
t="$d/app#1"
m="$d/mac"
remote="$m/.local/state/herdr-tasks/app#1-from-$(hostname)"
cwd="$remote/worktrees/apple"
mkdir -p "$cwd" "$t/notes/workers"
echo original >"$remote/TASK.md"
echo task >"$t/TASK.md"
echo initial >"$t/notes/workers/work-apple.md"
bash "$backend" claim "$t" --verified-stopped
bash "$backend" start "$t" coord-app
reject bash "$backend" spawn "$t" work-apple "$cwd" --host mac.test
[[ $(<"$remote/TASK.md") == original && ! -e "$m/new" ]]
rm "$remote/TASK.md"

# The local root controls the remote block and receives confirmation from the Mac log.
echo "$cwd" >"$m/cwd"
bash "$backend" spawn "$t" work-apple "$cwd" --host mac.test
# A transient connection failure must not finish the coordinator's wait.
touch "$m/transient"
[[ $(bash "$backend" wait "$t" work-apple) == idle ]]
echo updated >"$t/notes/workers/work-apple.md"
bash "$backend" prompt "$t" work-apple 'new instructions'
[[ $(<"$remote/notes/workers/work-apple.md") == updated ]]
jq -e '.data | contains("new instructions")' "$m/writes" >/dev/null

# No write if the latest instructions could not be delivered.
touch "$m/offline"
rc=0
bash "$backend" prompt "$t" work-apple 'stale' >"$d/rejected" 2>&1 || rc=$?
[[ "$rc" == 1 ]]
grep -Fq 'no input sent' "$d/rejected"
[[ $(wc -l <"$m/writes") == 1 ]]
rm "$m/offline"
# A directory claimed by another coordinator must not be overwritten.
cp "$remote/.origin" "$m/origin"
echo other >"$remote/.origin"
echo replacement >"$t/notes/workers/work-apple.md"
reject bash "$backend" prompt "$t" work-apple 'wrong origin'
[[ $(<"$remote/notes/workers/work-apple.md") == updated ]]
mv "$m/origin" "$remote/.origin"
# Never write through a copied file that now points outside the task.
echo private >"$m/private"
ln -sf "$m/private" "$remote/TASK.md"
reject bash "$backend" prompt "$t" work-apple 'unsafe copy'
[[ $(<"$m/private") == private ]]
rm "$remote/TASK.md"

# Neither an unreachable server nor a vanished session authorizes a replacement.
touch "$m/unreachable"
reject bash "$backend" state "$t" work-apple
reject bash "$backend" relaunch "$t" work-apple
rm "$m/unreachable"
touch "$m/stopped" "$m/absent"
reject bash "$backend" relaunch "$t" work-apple
rm "$m/stopped"
# A missing block in a surviving session can continue the same conversation.
# Relaunch refreshes instructions before the worker resumes.
echo resumed >"$t/notes/workers/work-apple.md"
bash "$backend" relaunch "$t" work-apple
[[ $(<"$remote/notes/workers/work-apple.md") == resumed ]]
[[ $(bash "$backend" wait "$t" work-apple) == idle ]]

# A successful close reply is not proof of closure while the worker is still listed.
KEEP_BLOCK=1 reject bash "$backend" close-worker "$t" work-apple
[[ $(bash "$backend" inspect "$t") != *" closed"* ]]

# Close only the worker, not a session that acquired another block.
touch "$m/extra"
bash "$backend" close-worker "$t" work-apple
[[ -e "$m/closed" && ! -e "$m/stopped" ]]
rm "$m/extra" "$m/closed"
# Failed launch confirmation still permits inspection and cleanup of an empty session.
cp "$t/notes/workers/work-apple.md" "$t/notes/workers/work-race.md"
PROCESS='{"last_exit":{"exit_code":127}}' reject bash "$backend" spawn "$t" work-race "$cwd" --host mac.test
bash "$backend" read "$t" work-race
bash "$backend" close-worker "$t" work-race
[[ -e "$m/stopped" && ! -e "$d/stopped" ]]
printf '%s\n' 'backend tests passed'
