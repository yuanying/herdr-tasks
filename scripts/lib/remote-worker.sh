#!/usr/bin/env bash
# Executed by ssh with a tar stream on stdin. No installed skill is needed.
set -euo pipefail
umask 077
task="$HOME/.local/state/herdr-tasks/$1"
origin="$2" cwd="$3" logs="$4" name="$5" op="$6"
[[ "$task" == "$7" && "$cwd" == "$task/worktrees/"* && "$(cd -P -- "$cwd" && pwd)" == "$cwd" ]] ||
  { echo 'expected a physical worktree under the remote task directory' >&2; exit 1; }
cd "$task"
if [[ -f .origin && ! -L .origin ]]; then
  [[ $(<.origin) == "$origin" ]] || { echo 'remote task origin mismatch' >&2; exit 1; }
else
  shopt -s dotglob
  for entry in *; do
    [[ "$entry" == worktrees ]] || { echo 'unidentified remote task files' >&2; exit 1; }
  done
  ( set -C; printf '%s\n' "$origin" >.origin )
fi
if [[ "$op" != spawn ]]; then
  [[ -d "$logs" && "$(cd -P -- "$logs" && pwd)" == "$logs" ]] ||
    { echo 'remote conversation directory missing' >&2; exit 1; }
fi
for path in notes notes/workers "notes/$name" skill skill/harness sessions "${logs%/*}" "$logs" \
            TASK.md AGENTS.md CLAUDE.md "notes/workers/$name.md" skill/worker.md skill/harness/poteto-mode.md; do
  [[ ! -L "$path" ]] || { echo "refusing remote symlink: $path" >&2; exit 1; }
done
mkdir -p "notes/$name" "$logs"
tar -xf -
