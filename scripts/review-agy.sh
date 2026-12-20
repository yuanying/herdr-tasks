#!/usr/bin/env bash
# Explicit one-shot review, not an interactive backend operation or allowlisted wrapper.
set -euo pipefail
umask 077
here="$(cd -P "$(dirname "$0")" && pwd)"
fail() { printf '%s\n' "$*" >&2; exit 1; }
# shellcheck source=lib/models.sh
source "$here/lib/models.sh"

[[ $# -ge 3 ]] || fail 'usage: review-agy.sh TASK_DIR {review-of-astra|review-of-opus} PROMPT_FILE [--agent KIND] [--model MODEL]'
task="$(cd -P -- "$1" && pwd)" || fail 'task directory does not exist'
case "$2" in review-of-astra|review-of-opus) launch_role="$2" ;; *) fail 'expected a review role' ;; esac
input="$3"
shift 3
resolve_model "$task" "$launch_role" "$@"
[[ "$selected_agent" == agy ]] || fail 'review-agy.sh requires agy; use the interactive worker path for pi'
[[ -f "$input" && -r "$input" ]] || fail 'review prompt must be a readable file'
if IFS= read -r -d '' prompt <"$input"; then fail 'review prompt contains a NUL byte'; fi
[[ "$prompt" =~ [^[:space:]] && "$prompt" != -* ]] || fail 'review prompt must start with an instruction, not an option or empty input'
agy="$(command -v agy)" || fail 'agy not found on PATH'
[[ "$agy" == /* ]] || fail 'agy must be an executable path'

# Keep the checkout and its instructions out of the initial workspace. The prompt is
# passed as a single value; the CLI must still enforce its own sandbox and approvals.
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
cd -- "$scratch"
if "$agy" --sandbox --mode plan --disable-slash-commands --model "$selected_model" \
    --print-timeout 120s --output-format stream-json -p "$prompt" </dev/null; then
  exit 0
else
  rc=$?
  printf 'agy print failed (exit %s); review outcome unconfirmed, do not retry automatically\n' "$rc" >&2
  exit "$rc"
fi
