#!/usr/bin/env bash
# Executed by Rex with --shell=none. Never reuse an old block to launch pi again.
set -euo pipefail
role="$1"
cwd="$2"
shift 2
run="${role%/agents/*}"
[[ "$(<"${run%/*}/active")" == "$run" && "$(pwd -P)" == "$cwd" ]]
mkdir "$role/launched"
printf '%s\n' "$$" >"$role/launched/pid"
exec "$@"
