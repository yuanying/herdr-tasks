#!/usr/bin/env bash
set -euo pipefail

backend="$(cd -P "$(dirname "$0")" && pwd)/backend.sh"
d="$(mktemp -d)"
d="$(cd -P "$d" && pwd)"
trap 'rm -rf "$d"' EXIT
export FIXTURE="$d" PATH="$d/bin:$PATH" HOME="$d/home"
unset HERDR_ENV REX_SERVER REX_BLOCK HERDR_TASKS_REX_ENDPOINT
mkdir -p "$d/bin" "$d/task" "$d/supervisor"
export SESSION=session:00000000-0000-7000-8000-000000000001
export ROOT=block:00000000-0000-7000-8000-000000000002
export WORKER=block:00000000-0000-7000-8000-000000000003
export CONSOLE=block:00000000-0000-7000-8000-000000000004
export NEW_SERVER=unix:///tmp/test-rex.sock

# No real server, agent, delays or live task state is used by these tests.
cat >"$d/bin/rex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1 $2 $3" == "--autostart=false -S $NEW_SERVER" ]] || exit 90
shift 3
case "$1 $2" in
  'api call')
    if [[ "$3" == -s ]]; then
      [[ "$4" == "$SESSION" ]] || exit 92
      jq -e --arg block "$WORKER" '.block_id == $block' <<<"$6" >/dev/null
      if [[ "$5" == block.close ]]; then touch "$FIXTURE/closed"; exit; fi
      [[ "$5" == com.superlogical.terminal.write ]] || exit 92
      jq -c '.args' <<<"$6" >>"$FIXTURE/writes"
      rm -f "$FIXTURE/dialog"
      [[ ! -e "$FIXTURE/lost" ]] || exit 4
      dir="$(<"$FIXTURE/session-dir")"
      jq -c '{type:"message",message:{role:"user",content:[{type:"text",text:(.args.data[6:-7])}]}}' <<<"$6" >"$dir/new.jsonl"
      exit
    fi
    case "$3" in
      server.status)
        if [[ -e "$FIXTURE/unreachable" ]]; then exit 4; fi
        if [[ -e "$FIXTURE/restarted" ]]; then
          jq -cn --arg start "${STARTED_AT:-2000-01-01T00:00:00Z}" '{instance_id:"second-server",started_at:$start}'
        else
          echo '{"instance_id":"first-server","started_at":"1999-01-01T00:00:00Z"}'
        fi ;;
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
    echo 42 >"${dir%/*}/launched/pid"
    if [[ -e "$FIXTURE/restarted" ]]; then WORKER="$REPLACEMENT"; fi
    jq -cn --arg worker "$WORKER" '{block_ids:[$worker]}' ;;
  'block ls')
    if [[ "$3" == -A ]]; then
      [[ -e "$FIXTURE/wrong-endpoint" ]] || printf '%s\n' "$ROOT" "$CONSOLE" "$WORKER"
      exit 0
    fi
    [[ "$3 $4" == "-s $SESSION" ]] || exit 93
    printf '%s\n' "$ROOT"
    [[ ! -e "$FIXTURE/moved" ]] && printf '%s\n' "$WORKER" "${REPLACEMENT:-}"
    exit 0 ;;
  'capture -s')
    [[ "$4 $5" == "-b $WORKER" ]] || exit 96
    if [[ -e "$FIXTURE/dialog" ]]; then cat "$FIXTURE/dialog"; else echo ' > '; fi ;;
  'block call')
    [[ "$3 $4 $5" == "-s $SESSION -b" && ( "$6" == "$WORKER" || "$6" == "$ROOT" || "$6" == "${REPLACEMENT:-}" ) ]] || exit 94
    if [[ -e "$FIXTURE/restarted" && "$6" == "$ROOT" ]]; then
      pid=${CALLER:-${SHELL_PID:-42}}
      [[ ! -f "$FIXTURE/pi-pid" ]] || pid=$(<"$FIXTURE/pi-pid")
      if [[ "$7" == process ]]; then
        jq -cn --arg cwd "${ROOT_CWD:-$FIXTURE/recovery}" --argjson shell "${ROOT_SHELL:-${SHELL_PID:-42}}" --argjson pid "$pid" '{child:{pid:$shell},foreground:{pid:$pid,cwd:$cwd,argv0:"pi"},last_exit:null}'
      elif [[ "$7" == program_resume_records ]]; then
        if [[ -e "$FIXTURE/record" ]]; then jq -c '{records:[.]}' "$FIXTURE/record"; else echo '{"records":[]}'; fi
      else
        jq -cn --argjson pid "$pid" '{records:[{app:"pi",state:"idle",owner:{pid:$pid}}]}'
      fi
      exit
    fi
    if [[ -e "$FIXTURE/restarted" && "$6" == "$WORKER" && "$7" == process ]]; then
      pid=$SHELL_PID
      [[ ! -e "$FIXTURE/busy" ]] || pid=99
      jq -cn --argjson shell "$SHELL_PID" --argjson pid "$pid" '{child:{pid:$shell},foreground:{pid:$pid},last_exit:null}'
      exit
    fi
    case "$7" in
      process)
        jq -cn --arg cwd "$(<"$FIXTURE/cwd")" '{child:{pid:42},foreground:{pid:42,cwd:$cwd},last_exit:null}' ;;
      program_status)
        state=idle
        [[ -e "$FIXTURE/dialog" ]] && state=blocked
        jq -cn --arg state "$state" '{records:[{app:"pi",state:$state,owner:{pid:42}}]}' ;;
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

# A second controller cannot claim a task until an operator verifies the original was stopped.
export HERDR_ENV=1 HERDR_SOCKET_PATH="$d/herdr.sock"
bash "$backend" claim "$d/task"
# A different named herdr server on the same host cannot use the old claim.
HERDR_SOCKET_PATH="$d/other-herdr.sock" reject bash "$backend" check "$d/task"
printf 'existing task record\n' >"$d/task/TASK.md"
unset HERDR_ENV
export REX_SERVER="$NEW_SERVER" REX_BLOCK="$ROOT"
reject bash "$backend" claim "$d/task" --verified-stopped
reject bash "$backend" start "$d/task" coord-test
[[ ! -e "$d/new" ]]
bash "$backend" retire "$d/task" --verified-stopped
bash "$backend" claim "$d/task" --verified-stopped
# Plain pi --continue and the root launcher must resolve the same isolated directory.
mkdir "$d/task/.pi"
printf '%s\n' '{"theme":"dark"}' >"$d/task/.pi/settings.json"
bash "$backend" start "$d/task" coord-test
root_dir=$(jq -er 'select(.theme == "dark") | .sessionDir' "$d/task/.pi/settings.json")
[[ -d "$root_dir" && "$root_dir" == "$d/task/"*/agents/coord-test/sessions ]]
if grep -Fq -- --session-dir "$d/new"; then exit 1; fi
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

# A new Rex server instance cannot inherit the old runtime's authority.
touch "$d/restarted"
reject bash "$backend" state "$d/task" work-test
rm "$d/restarted"

# A failed probe never releases the claim, including when switching back to herdr.
touch "$d/unreachable"
reject bash "$backend" state "$d/task" work-test
unset REX_SERVER REX_BLOCK
export HERDR_ENV=1
reject bash "$backend" claim "$d/task" --verified-stopped
bash "$backend" retire "$d/task" --verified-stopped
bash "$backend" claim "$d/task" --verified-stopped
bash "$backend" check "$d/task"

# herdr gets a model/kind plan without any socket request or launch wrapper.
printf '%s\n' 'agent.design: claude' 'model.design: user-claude-model' >>"$HOME/.config/herdr-tasks/models"
plan="$(bash "$backend" model-plan "$d/task" design --model explicit-claude-model)"
test "$plan" = $'agent: claude\nmodel: explicit-claude-model'
rm "$d/unreachable"

# A lost launch reply leaves a reservation even when the server remains reachable.
unset HERDR_ENV
export REX_SERVER="$NEW_SERVER" REX_BLOCK="$ROOT"
mkdir "$d/lost-task"
bash "$backend" claim "$d/lost-task"
touch "$d/lost-start"
reject bash "$backend" start "$d/lost-task" coord-lost
rm "$d/lost-start"
reject bash "$backend" start "$d/lost-task" coord-other
[[ "$(grep -c '^' "$d/new")" == 2 ]]

# The supervisor is a Rex root in its own directory, rather than borrowing a task's session.
unset HERDR_ENV
export REX_SERVER="$NEW_SERVER" REX_BLOCK="$ROOT"
bash "$backend" claim "$d/supervisor"
bash "$backend" start "$d/supervisor" supervisor
[[ "$(grep -c '^' "$d/new")" == 3 ]]

# Stop must not terminate the caller before it can verify that removal took place.
reject bash "$backend" stop "$d/supervisor"
[[ ! -e "$d/stopped" ]]
export REX_BLOCK="$CONSOLE"

# Even a successful stop does not authorize a new start until the operator checks old processes.
bash "$backend" stop "$d/supervisor"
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

# Only an outside caller may close this seat, and closing does not free its reservation.
REX_BLOCK="$WORKER" reject bash "$backend" close-worker "$t" "$seat"
grep -Fq 'cannot close the calling block' "$d/rejected"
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

# A restart alone grants no authority: require a different instance, root and restored session.
export REX_BLOCK="$ROOT"
t="$d/recovery"
# Distinct shells retain their original REX_BLOCK until the pipes close.
exec 8> >(REX_BLOCK="$ROOT" exec bash -c 'read -r _')
export ROOT_SHELL=$!
exec 9> >(REX_BLOCK="$WORKER" exec bash -c 'read -r _')
export SHELL_PID=$!
mkdir "$t"
# A server upgrade must not prevent a fresh claim either.
VERSION=1.1.0 REV=32 bash "$backend" claim "$t"
bash "$backend" start "$t" coord-test
mkdir -p "$t/worktrees/test"
bash "$backend" spawn "$t" work-test "$t/worktrees/test" --role review-of-astra --thinking high
old_dir=$(<"$d/session-dir")
rm "$d/closed"
touch "$d/lost"
reject bash "$backend" prompt "$t" work-test 'unconfirmed before restart'
rm "$d/lost"
reject bash "$backend" readopt "$t"
grep -Fq 'expected a changed Rex instance' "$d/rejected"
touch "$d/restarted"
REX_BLOCK="$WORKER" reject bash "$backend" readopt "$t"
grep -Fq 'run recovery from the recorded root block' "$d/rejected"
REX_SERVER=/tmp/other.sock HERDR_TASKS_REX_ENDPOINT='' reject bash "$backend" readopt "$t"
grep -Fq 'Rex endpoint does not match the claim' "$d/rejected"
touch "$d/stopped"
reject bash "$backend" readopt "$t"
grep -Fq 'recorded Rex session not confirmed' "$d/rejected"
rm "$d/stopped"

# A private PID namespace cannot certify the absence of old host processes.
ROOT_SHELL=99999999 reject bash "$backend" readopt "$t"
grep -Fq 'cannot inspect host processes' "$d/rejected"

# A partial archive prevents retry without publishing the new instance.
mkdir "${old_dir%/*}/before-first-server"
reject bash "$backend" readopt "$t"
grep -Fq 'partial readoption' "$d/rejected"
bash "$backend" inspect "$t" | grep -Fx 'instance: first-server'
rmdir "${old_dir%/*}/before-first-server"

# A process in a recorded block predating the new server prevents adoption even without pi argv.
STARTED_AT=2099-01-01T00:00:00Z reject bash "$backend" readopt "$t"
grep -Fq 'predates Rex' "$d/rejected"
rm "$d/restarted"
[[ $(bash "$backend" state "$t" work-test) == idle ]]
reject bash "$backend" prompt "$t" work-test 'prior delivery must still be pending'
grep -Fq 'prior delivery unconfirmed' "$d/rejected"

# Until relaunched, a restored shell must never receive a prompt.
touch "$d/restarted"
export REPLACEMENT=block:00000000-0000-7000-8000-000000000005
# An upgrade is recoverable, but neither compatibility floor may be crossed.
VERSION=1.0.0 reject bash "$backend" readopt "$t"
grep -Fq 'requires Rex >= 1.0.1' "$d/rejected"
VERSION=1.1.0 REV=30 reject bash "$backend" readopt "$t"
grep -Fq 'requires Rex >= 1.0.1' "$d/rejected"
# Preflight leaves the binding available for the continued root to adopt.
bash "$backend" readopt "$t" --check
VERSION=1.1.0 REV=32 bash "$backend" readopt "$t"
writes=$(wc -l <"$d/writes")
reject bash "$backend" prompt "$t" work-test 'not for the shell'
grep -Fq 'awaiting relaunch' "$d/rejected"
[[ $(wc -l <"$d/writes") == "$writes" ]]

# The root pi now owns the foreground but the restored shell remains Rex's child.
printf '#!/bin/bash\necho $$ >"$FIXTURE/pi-pid"\n' >"$d/bin/pi"
restored_shell=$ROOT_SHELL
export ROOT_SHELL=$$
bash -c 'export CALLER=$$; exec bash "$@"' _ "$backend" relaunch "$t" coord-test
[[ $(bash "$backend" state "$t" coord-test) == idle ]]

# A shell PID from a different block must never authorize a close.
SHELL_PID="$ROOT_SHELL" reject bash "$backend" relaunch "$t" work-test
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
grep -Fq 'role not awaiting relaunch' "$d/rejected"

export ROOT_SHELL=$restored_shell
# Only the foreground pi reporting the root's actual conversation can be adopted.
# A missing record or a matching UUID reported from a different directory is not proof.
uuid=01a29c23-a0bc-74a8-8a7f-995034e97c8c
for scenario in missing wrong-dir unknown-session continued; do
  rm -f "$d/restarted" "$d/record"
  export ROOT_CWD="$d/$scenario"
  t=$ROOT_CWD
  mkdir "$t"
  bash "$backend" claim "$t"
  bash "$backend" start "$t" coord-test
  dir=$(jq -er .sessionDir "$t/.pi/settings.json")
  printf '{"type":"session","id":"%s"}\n' "$uuid" >"$dir/history_$uuid.jsonl"
  echo $$ >"$d/pi-pid"
  if [[ $scenario == continued ]]; then
    mkdir -p "$t/worktrees/test"
    bash "$backend" spawn "$t" work-test "$t/worktrees/test" --model demo/original --thinking high
    rm "$t/.pi/settings.json" # Simulate a task created before project settings.
  fi
  if [[ $scenario == unknown-session ]]; then
    jq -cn --argjson pid "$$" '{owner:{pid:$pid},program:"pi",command:["pi","--session","00000000-0000-7000-8000-000000000001"]}' >"$d/record"
  elif [[ $scenario != missing ]]; then
    reported=$dir
    if [[ $scenario == wrong-dir ]]; then reported=/other; fi
    jq -cn --argjson pid "$$" --arg dir "$reported" --arg id "$uuid" \
      '{owner:{pid:$pid},program:"pi",command:["pi","--session-dir",$dir,"--session",$id]}' >"$d/record"
  fi
  touch "$d/restarted"
  bash "$backend" readopt "$t"
  if [[ $scenario == continued ]]; then
    [[ $(bash "$backend" state "$t" coord-test) == idle ]]
    [[ $(jq -er .sessionDir "$t/.pi/settings.json") == "$dir" ]]
    bash "$backend" relaunch "$t" work-test --thinking low
    expect_model demo/original
    grep -Fxq low "$d/worker-argv"
  else
    reject bash "$backend" state "$t" coord-test
    grep -Fq 'awaiting relaunch' "$d/rejected"
  fi
done
printf '%s\n' 'backend tests passed'
