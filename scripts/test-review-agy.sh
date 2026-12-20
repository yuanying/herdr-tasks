#!/usr/bin/env bash
set -euo pipefail

review="$(cd -P "$(dirname "$0")" && pwd)/review-agy.sh"
d="$(mktemp -d)"
trap 'rm -rf -- "$d"' EXIT
export PATH="$d/bin:$PATH" HOME="$d/home" CALLS="$d/calls"
mkdir "$d/bin" "$d/task"
cat >"$d/bin/agy" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' invoked >>"$CALLS"
# Require the bounded, sandboxed print command and only the expected review input.
test "$#" = 12 || exit 91
test "${*:1:11}" = '--sandbox --mode plan --disable-slash-commands --model test-neon --print-timeout 120s --output-format stream-json -p' || exit 92
test "${12}" = $'Review this snapshot only.\n+example\n' || exit 93
printf '%s\n' '{"example":"partial output"}'
exit 42
EOF
chmod +x "$d/bin/agy"
printf '%s\n' '## 実行環境' '- model.review-of-opus: test-neon' >"$d/task/TASK.md"
printf '%s\n' 'Review this snapshot only.' '+example' >"$d/prompt"

# A failed print (even with output) reports failure and is never submitted again automatically.
rc=0
bash "$review" "$d/task" review-of-opus "$d/prompt" >"$d/output" 2>"$d/error" || rc=$?
test "$rc" = 42
test "$(grep -c '^invoked$' "$d/calls")" = 1
grep -F 'partial output' "$d/output" >/dev/null
grep -F 'do not retry automatically' "$d/error" >/dev/null
printf '%s\n' 'agy review tests passed'
