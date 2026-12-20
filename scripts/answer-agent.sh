#!/usr/bin/env bash
# Answers a pi selector dialog in a herdr agent pane with the choice the coordinator decided
# (itself, or as relayed from the user). Rex uses `backend.sh answer` instead.
set -euo pipefail
here="$(cd -P "$(dirname "$0")" && pwd)"
# shellcheck source=lib/pi-dialog.sh
source "$here/lib/pi-dialog.sh"

if [[ $# -ne 3 || -z "$2" || -z "$3" ]]; then
  echo "usage: $0 <agent-name> <first line of the dialog title> <choice>" >&2
  exit 64
fi
agent_name="$1" title="$2" choice="$3"

screen() { herdr agent read "$agent_name" --source visible; }

agent_json="$(herdr agent get "$agent_name")" || { echo "agent $agent_name not found; no input sent" >&2; exit 1; }
agent_state="$(jq -r '.result.agent.agent_status // "unknown"' <<<"$agent_json")"
# herdr reports some pi dialogs (pi-automode) as working, so the screen decides; at rest there is none.
if [[ "$agent_state" != blocked && "$agent_state" != working ]]; then
  echo "agent $agent_name is $agent_state, not at a dialog; no input sent" >&2
  exit 1
fi
if ! pos="$(screen | pi_dialog_choice "$title" "$choice")"; then
  echo "dialog changed or choice not offered; no input sent" >&2
  exit 1
fi
read -r index count <<<"$pos"
# Move to the top first; the cursor position is unknown.
keys=()
for (( i = 0; i < count; i++ )); do keys+=(k); done
for (( i = 0; i < index; i++ )); do keys+=(j); done

if ! herdr agent send-keys "$agent_name" "${keys[@]}" enter >/dev/null; then
  echo "input outcome unknown; inspect the dialog, do not answer again blindly" >&2
  exit 1
fi
for _ in $(seq 1 10); do
  if ! now="$(screen)"; then
    echo "cannot read the screen after answering; inspect before answering again" >&2
    exit 1
  fi
  if ! pi_dialog_choice "$title" "$choice" <<<"$now" >/dev/null 2>&1; then
    echo 'dialog answered'
    exit 0
  fi
  sleep 1
done
echo "dialog still shown after answering; inspect before answering again" >&2
exit 1
