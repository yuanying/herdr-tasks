#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
mkdir -p "$d/bin"
export FIXTURE="$d"

# The cursor is on the second option, as after a user pressed down once.
cat >"$d/dialog" <<'EOF'
 worker output
────────────────────────────────────────

 サンドボックス:
 このコマンドをサンドボックスの外で実行するよう頼まれた。
 command:
 git push (598s)

   拒否する
 → 外で実行する

 ↑↓ navigate  enter select  esc cancel

────────────────────────────────────────
 ~/task  openai/gpt-6.2-sol
EOF

cat >"$d/bin/herdr" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  'agent get') printf '%s\n' '{"result":{"agent":{"agent_status":"blocked"}}}' ;;
  'agent read')
    if [[ -f "$FIXTURE/keys" ]]; then printf '%s\n' ' worker output' ' > '; else cat "$FIXTURE/dialog"; fi ;;
  'agent send-keys') shift 3; printf '%s\n' "$*" >"$FIXTURE/keys" ;;
  *) echo "unexpected fake herdr command: $*" >&2; exit 1 ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' >"$d/bin/sleep"
chmod +x "$d/bin/herdr" "$d/bin/sleep"
export PATH="$d/bin:$PATH"

# The choice is reached from the top, wherever the cursor was left.
"$script_dir/answer-agent.sh" work-test 'サンドボックス: このコマンド' '拒否する' >/dev/null
[[ "$(<"$d/keys")" == 'k k enter' ]]
rm "$d/keys"

# A dialog other than the one the decision was made for receives no input.
if "$script_dir/answer-agent.sh" work-test '別のダイアログ' '外で実行する' >/dev/null 2>&1; then
  echo 'answered a dialog with a different title' >&2
  exit 1
fi
[[ ! -e "$d/keys" ]]

echo 'answer-agent tests passed'
