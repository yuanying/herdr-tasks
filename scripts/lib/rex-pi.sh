#!/usr/bin/env bash
# Rex --shell=none.
set -euo pipefail
role="$1"
cwd="$2"
shift 2
run="${role%/agents/*}"
[[ "$(<"${run%/*}/active")" == "$run" && "$(pwd -P)" == "$cwd" ]]
# Keep inherited session settings out of launches with an explicit --session-dir.
unset PI_CODING_AGENT_SESSION_DIR
mkdir "$role/launched"
# After the final ')' field 3 starts; field 22 is starttime in clock ticks.
stat=$(</proc/$$/stat)
read -ra fields <<<"${stat##*) }"
printf '%s\n' "${fields[19]}" >"$role/launched/starttime"
printf '%s\n' "$$" >"$role/launched/pid"
exec "$@"
