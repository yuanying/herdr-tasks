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
          echo '{"instance_id":"second-server"}'
        else
          echo '{"instance_id":"first-server"}'
        fi ;;
      server.version) echo '{"rex_version":"1.0.1","api_revision":31}' ;;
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
    jq -cn --arg worker "$WORKER" '{block_ids:[$worker]}' ;;
  'block ls')
    if [[ "$3" == -A ]]; then
      [[ -e "$FIXTURE/wrong-endpoint" ]] || printf '%s\n' "$ROOT" "$CONSOLE" "$WORKER"
      exit 0
    fi
    [[ "$3 $4" == "-s $SESSION" ]] || exit 93
    printf '%s\n' "$ROOT"
    [[ ! -e "$FIXTURE/moved" ]] && printf '%s\n' "$WORKER"
    exit 0 ;;
  'capture -s')
    [[ "$4 $5" == "-b $WORKER" ]] || exit 96
    if [[ -e "$FIXTURE/dialog" ]]; then cat "$FIXTURE/dialog"; else echo ' > '; fi ;;
  'block call')
    [[ "$3 $4 $5 $6" == "-s $SESSION -b $WORKER" || "$3 $4 $5 $6" == "-s $SESSION -b $ROOT" ]] || exit 94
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
bash "$backend" start "$d/task" coord-test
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
[[ "$(awk '$0 == "--thinking" {getline; print}' "$d/worker-argv")" == high ]]

# A missing explicit model must not fall back to the role or consume the seat name.
reject bash "$backend" spawn "$t" "$seat" "$dir" --agent pi
grep -Fq 'panel requires explicit --agent pi --model' "$d/rejected"
bash "$backend" spawn "$t" "$seat" "$dir" --agent pi --model demo/seat --thinking xhigh |
  jq -e '.thinking == "xhigh"' >/dev/null
expect_model demo/seat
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

printf '%s\n' 'backend tests passed'
