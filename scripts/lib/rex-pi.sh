#!/usr/bin/env bash
# Rex --shell=none, or directly under the restored root shell.
set -euo pipefail
role="$1"
cwd="$2"
shift 2
run="${role%/agents/*}"
[[ "$(<"${run%/*}/active")" == "$run" && "$(pwd -P)" == "$cwd" ]]
mkdir "$role/launched"
if [[ "$1" == --restored-shell ]]; then
  printf '%s\n' "$PPID" >"$role/launched/shell"
  shift
fi
printf '%s\n' "$$" >"$role/launched/pid"
exec "$@"
