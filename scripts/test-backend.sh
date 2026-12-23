#!/usr/bin/env bash
set -euo pipefail

backend="$(cd -P "$(dirname "$0")" && pwd)/backend.sh"
d="$(mktemp -d)"
d="$(cd -P "$d" && pwd)"
trap 'rm -rf "$d"' EXIT
export FIXTURE="$d" PATH="$d/bin:$PATH" HOME="$d/home"
unset REX_SERVER REX_BLOCK HERDR_TASKS_REX_ENDPOINT
mkdir -p "$d/bin" "$d/task" "$d/supervisor"
export TEST_PID=$$
export SESSION=session:00000000-0000-7000-8000-000000000001
export ROOT=block:00000000-0000-7000-8000-000000000002
export WORKER=block:00000000-0000-7000-8000-000000000003
export CONSOLE=block:00000000-0000-7000-8000-000000000004
export NEW_SERVER=unix:///tmp/test-rex.sock

# A local bash named rex stands in for the server in /proc.
ln -s /bin/bash "$d/rex"
exec 8> >(exec "$d/rex" -c 'read -r _')
export SERVER_PID=$!

# No real server, agent, delays or live task state is used by these tests.
cat >"$d/bin/rex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1 $2 $3" == "--autostart=false -S $NEW_SERVER" ]] || exit 90
shift 3
[[ ! -e "$FIXTURE/unreachable" ]] || exit 4
case "$1 $2" in
  'api call')
    if [[ "$3" == -s ]]; then
      [[ "$4" == "$SESSION" ]] || exit 92
      jq -e --arg block "${DEST:-$WORKER}" '.block_id == $block' <<<"$6" >/dev/null
      if [[ "$5" == block.close ]]; then touch "$FIXTURE/closed"; exit; fi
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
        jq -cn --argjson pid "$SERVER_PID" --arg instance "$instance" \
          '{pid:$pid,instance_id:$instance,started_at:"2099-01-01T00:00:00Z"}' ;;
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
    mkdir "${dir%/*}/launched"
    echo "$TEST_PID" >"${dir%/*}/launched/pid"
    if [[ -e "$FIXTURE/restored" ]]; then WORKER="$REPLACEMENT"; fi
    jq -cn --arg worker "$WORKER" '{block_ids:[$worker]}' ;;
  'block ls')
    if [[ "$3" == -A ]]; then
      [[ -e "$FIXTURE/wrong-endpoint" ]] && exit 0
      [[ -e "$FIXTURE/no-root" ]] || echo "$ROOT"
      echo "$CONSOLE"
      [[ -e "$FIXTURE/absent" ]] || echo "$WORKER"
      exit 0
    fi
    [[ "$3 $4" == "-s $SESSION" ]] || exit 93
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
      if [[ "$7" == process ]]; then
        jq -cn --argjson pid "$pid" --arg cwd "$FIXTURE/recovery" --arg app "${APP:-pi}" '{child:{pid:40},foreground:{pid:$pid,cwd:$cwd,argv0:$app},last_exit:null}'
      elif [[ "$7" == program_resume_records ]]; then
        if [[ -e "$FIXTURE/no-resume" ]]; then echo '{"records":[]}'; exit; fi
        jq -cn --arg dir "${RECEIPTS:-/elsewhere}" '{records:[{program:"pi",owner:{pid:42},command:["pi","--session-dir",$dir,"--session","id"]}]}'
      else
        jq -cn --argjson pid "$pid" '{records:[{app:"pi",state:"idle",owner:{pid:$pid}}]}'
      fi
      exit
    fi
    if [[ -e "$FIXTURE/restored" && "$6" == "$WORKER" && "$7" == process ]]; then
      pid=$SHELL_PID
      if [[ -e "$FIXTURE/other-pi" ]]; then
        echo '{"child":{"pid":77},"foreground":{"pid":77,"argv0":"pi"},"last_exit":null}'
        exit
      fi
      [[ ! -e "$FIXTURE/busy" ]] || pid=99
      jq -cn --argjson shell "$SHELL_PID" --argjson pid "$pid" '{child:{pid:$shell},foreground:{pid:$pid},last_exit:null}'
      exit
    fi
    case "$7" in
      process)
        jq -cn --arg cwd "$(<"$FIXTURE/cwd")" --argjson pid "$TEST_PID" '{child:{pid:$pid},foreground:{pid:$pid,cwd:$cwd,argv0:"pi"},last_exit:null}' ;;
      program_status)
        state=idle
        [[ -e "$FIXTURE/dialog" ]] && state=blocked
        jq -cn --arg state "$state" --argjson pid "$TEST_PID" '{records:[{app:"pi",state:$state,owner:{pid:$pid}}]}' ;;
      *) exit 95 ;;
    esac ;;
  *) echo "unexpected rex command: $*" >&2; exit 97 ;;
esac
EOF
printf '#!/bin/sh\nexit 99\n' >"$d/bin/pi"
chmod +x "$d/bin/rex" "$d/bin/pi"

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
tail -1 "$d/writes" | jq '{type:"message",message:{role:"user",content:.data[6:-7]}}' >"$(<"$d/session-dir")/late.jsonl"
bash "$backend" ack "$t" "$seat"
bash "$backend" prompt "$t" "$seat" 'next'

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

if [[ $(uname -s) != Linux ]]; then
  echo 'backend tests passed (Linux /proc recovery tests skipped)'
  exit 0
fi

/usr/bin/python3 -I "${backend%/*}/test-rex-processes.py"

t="$d/recovery"
# This old shell must predate the replacement server; its pipe closes after the rejection test.
exec 7> >(REX_BLOCK="$WORKER" exec bash -c 'read -r _')
old_shell=$!
mkdir "$t"
# A server upgrade must not prevent a fresh claim either.
VERSION=1.1.0 REV=32 bash "$backend" claim "$t"
bash "$backend" start "$t" coord-test
receipts=$(jq -r .sessionDir "$t/.pi/settings.json")
launch=${receipts%/*}/launched
mkdir "$launch"
echo "$TEST_PID" >"$launch/pid"
awk '{print $22}' /proc/$$/stat >"$launch/starttime"
touch "$d/no-resume"
# Fresh pi has no resume command until it receives this first prompt.
ROOT_PID=$TEST_PID REX_BLOCK="$CONSOLE" DEST="$ROOT" RECEIPTS="$receipts" \
  bash "$backend" prompt "$t" coord-test 'first root prompt'
grep -Fq -- "--session-dir $receipts" "$d/new"
writes=$(wc -l <"$d/writes")
# A manual pi without a report cannot inherit the original launch's destination.
ROOT_PID=$SERVER_PID REX_BLOCK="$CONSOLE" DEST="$ROOT" RECEIPTS="$receipts" \
  reject bash "$backend" prompt "$t" coord-test 'manual pi without a report'
grep -Fq 'has not reported' "$d/rejected"
# A reused PID is not the launched root.
echo 999999999999999 >"$launch/starttime"
ROOT_PID=$TEST_PID REX_BLOCK="$CONSOLE" DEST="$ROOT" RECEIPTS="$receipts" \
  reject bash "$backend" prompt "$t" coord-test 'reused pid'
grep -Fq 'no input sent' "$d/rejected"
[[ $(wc -l <"$d/writes") == "$writes" ]]
rm "$d/no-resume"
mkdir -p "$t/worktrees/test"
# A restored root needs no recorded launch PID; a stale pi status cannot authorize input to another agent.
touch "$d/restarted"
exec 8> >(exec "$d/rex" -c 'read -r _' 7>&- 8>&-)
export SERVER_PID=$!
exec 9> >(REX_BLOCK="$WORKER" exec bash -c 'read -r _' 7>&-)
export SHELL_PID=$!
[[ $(bash "$backend" state "$t" coord-test) == idle ]]
# A project setting cannot authorize a send if the foreground pi reports a different directory.
REX_BLOCK="$CONSOLE" reject bash "$backend" prompt "$t" coord-test 'wrong destination'
grep -Fq 'cannot verify root pi receipt directory' "$d/rejected"
# Older roots use an explicit --session-dir without project settings.
rm "$t/.pi/settings.json"
REX_BLOCK="$CONSOLE" DEST="$ROOT" RECEIPTS="$receipts" \
  bash "$backend" prompt "$t" coord-test 'manual pi receives a message'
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

# A real launcher records the same start tick as the foreground process after exec.
mv "$role/launched" "$d/fake-launch"
coproc LIVE {
  cd "$t/worktrees/test"
  exec bash "${backend%/*}/lib/rex-pi.sh" "$role" "$PWD" bash -c 'echo $$; read -r _'
}
read -r live_pid <&"${LIVE[0]}"
[[ $(TEST_PID="$live_pid" bash "$backend" state "$t" work-test) == idle ]]
echo done >&"${LIVE[1]}"
wait "$live_pid"
rm -r "$role/launched"
mv "$d/fake-launch" "$role/launched"

# A visible non-Rex process is not proof of host visibility.
SERVER_PID=$$ reject bash "$backend" state "$t" work-test
grep -Fq 'cannot inspect host processes' "$d/rejected"
reject bash "$backend" relaunch "$t" work-test
grep -Fq 'only stopped workers' "$d/rejected"

# A missing /proc PID must not override Rex reporting a live foreground worker.
echo 99999998 >"$role/launched/pid"
TEST_PID=99999998 reject bash "$backend" state "$t" work-test
grep -Fq 'worker block is not an idle shell' "$d/rejected"
echo "$TEST_PID" >"$role/launched/pid"
touch "$d/restored"
# A PID reused by another process is not a live worker.
echo 999999999999999 >"$role/launched/starttime"
[[ $(bash "$backend" state "$t" work-test) == stopped ]]
rm "$role/launched/starttime"
# For older launches a process newer than the PID record cannot be the worker.
touch -d @1 "$role/launched/pid"
[[ $(bash "$backend" state "$t" work-test) == stopped ]]
# Legacy launches without a timestamp still detect dead PIDs.
echo 99999999 >"$role/launched/pid"
export REPLACEMENT=block:00000000-0000-7000-8000-000000000005
[[ $(bash "$backend" state "$t" work-test) == stopped ]]
# A different foreground pi must not be mistaken for a stopped worker.
touch "$d/other-pi"
reject bash "$backend" state "$t" work-test
grep -Fq 'worker block is not an idle shell' "$d/rejected"
rm "$d/other-pi"
REX_BLOCK="$CONSOLE" reject bash "$backend" relaunch "$t" work-test
grep -Fq 'recorded root block' "$d/rejected"
# Never replace a block claimed by a second role.
mkdir "$role/../work-duplicate"
cp "$role/block" "$role/../work-duplicate/block"
reject bash "$backend" relaunch "$t" work-test
grep -Fq 'ambiguous recorded block' "$d/rejected"
rm "$role/../work-duplicate/block"
rmdir "$role/../work-duplicate"

# A restored shell is not enough if an older process still belongs to the same block.
reject bash "$backend" relaunch "$t" work-test
grep -Fq 'predates Rex' "$d/rejected"
exec 7>&-
wait "$old_shell" || true

# A shell PID from a different block must never authorize a close.
SHELL_PID="$$" reject bash "$backend" relaunch "$t" work-test
grep -Fq 'cannot verify worker shell' "$d/rejected"
[[ ! -e "$d/closed" ]]

# Never close a restored worker running another foreground program.
touch "$d/busy"
reject bash "$backend" relaunch "$t" work-test
grep -Fq 'worker block is not an idle shell' "$d/rejected"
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
# A previous recovery may have archived the launch and left an awaiting marker.
mkdir "$role/before-original"
mv "$role/launched" "$role/before-original/"
touch -d @1 "$role/before-original/launched/pid"
echo old >"$role/awaiting-relaunch"
[[ $(bash "$backend" state "$t" work-test) == stopped ]]

# A lost worker block can be replaced, but a block moved to a different session cannot.
echo "$WORKER" >"$role/block"
touch "$d/moved"
reject bash "$backend" relaunch "$t" work-test
grep -Fq 'block membership uncertain' "$d/rejected"
rm "$d/moved" "$d/closed"
touch "$d/absent"
# A missing block must not permit relaunch from a private PID namespace.
SERVER_PID=99999998 reject bash "$backend" relaunch "$t" work-test
grep -Fq 'cannot inspect host processes' "$d/rejected"
bash "$backend" relaunch "$t" work-test --thinking low
[[ ! -e "$d/closed" ]]
grep -Fxq low "$d/worker-argv"
printf '%s\n' 'backend tests passed'
