#!/usr/bin/env bash
# Rex --shell=none.
set -euo pipefail
role="$1"
cwd="$2"
shift 2
run="${role%/agents/*}"
[[ "$(<"${run%/*}/active")" == "$run" && "$(pwd -P)" == "$cwd" ]]
# The root relies on project sessionDir; an inherited environment override wins
# over that setting. Workers pass an explicit --session-dir either way.
unset PI_CODING_AGENT_SESSION_DIR
mkdir "$role/launched"
# After the final ')' field 3 starts; field 22 is starttime in clock ticks.
stat=$(</proc/self/stat)
read -ra fields <<<"${stat##*) }"
printf '%s\n' "${fields[19]}" >"$role/launched/starttime"
printf '%s\n' "$$" >"$role/launched/pid"
exec "$@"
