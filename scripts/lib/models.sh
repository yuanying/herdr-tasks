# Shared by the interactive launch planner and the explicit agy print entry point.
# Both callers provide fail(). These files are data, never sourced as shell code.
model_setting() {
  local file="$1" key="$2" format="$3"
  [[ -e "$file" || -L "$file" ]] || return 0
  [[ -f "$file" && -r "$file" ]] || fail "cannot read model settings: $file"
  awk -v key="$key:" -v format="$format" '
    BEGIN { active = (format == "config") }
    { sub(/\r$/, "") }
    format == "task" {
      if (match($0, /^(```+|~~~+)/)) {
        if (!fence) { fence = substr($0, 1, 1); width = RLENGTH }
        else if (fence == substr($0, 1, 1) && RLENGTH >= width && substr($0, RLENGTH+1) ~ /^[ \t]*$/) fence = ""
        next
      }
      if (fence) next
      if ($0 ~ /^#+[ \t]/) active = ($0 ~ /^##[ \t]+実行環境[ \t]*$/)
      if (!active || !sub(/^- +/, "")) next
    }
    { sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
    index($0, key) == 1 {
      if (found++) exit 1
      value = substr($0, length(key) + 1)
      sub(/^[ \t]+/, "", value)
      if (value == "") exit 1
    }
    END { if (found == 1 && value != "") print value }
  ' <"$file" || fail "duplicate or empty setting ($2) in $file"
}

# Sets selected_agent/selected_model; each key takes its highest-priority value.
resolve_model() {
  local dir="$1" launch_role="$2" default_agent=pi default_model file format
  shift 2
  case "$launch_role" in
    coordinator|supervisor|design|review-of-astra) default_model=claude-bridge/claude-opus-5-5 ;;
    implement) default_model=openai/gpt-6.3-astra ;;
    review-of-opus) default_agent=agy; default_model=gemini-4-neon-medium ;;
    *) fail 'unknown role: use coordinator, supervisor, implement, design, review-of-astra or review-of-opus' ;;
  esac
  selected_agent='' selected_model=''
  while (( $# > 0 )); do
    [[ $# -ge 2 && -n "$2" ]] || fail 'expected --agent KIND or --model MODEL'
    case "$1" in
      --agent) [[ -z "$selected_agent" ]] || fail 'duplicate --agent'; selected_agent="$2" ;;
      --model) [[ -z "$selected_model" ]] || fail 'duplicate --model'; selected_model="$2" ;;
      *) fail 'expected --agent KIND or --model MODEL' ;;
    esac
    shift 2
  done
  for format in task config; do
    case "$format" in
      task) file="$dir/TASK.md" ;;
      config) file="$HOME/.config/herdr-tasks/models" ;;
    esac
    if [[ -z "$selected_agent" ]]; then
      selected_agent="$(model_setting "$file" "agent.$launch_role" "$format")" || exit 1
    fi
    if [[ -z "$selected_model" ]]; then
      selected_model="$(model_setting "$file" "model.$launch_role" "$format")" || exit 1
    fi
  done
  selected_agent="${selected_agent:-$default_agent}"
  if [[ -z "$selected_model" ]]; then
    [[ "$selected_agent" == "$default_agent" ]] || fail 'select a model explicitly when changing the default agent kind'
    selected_model="$default_model"
  fi
  [[ "$selected_model" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.:/-]*$ ]] || fail 'invalid model identifier'
}

check_interactive_model() {
  case "$1:$selected_agent" in
    rex:pi|herdr:pi|herdr:claude|herdr:codex) ;;
    *:agy) fail 'agy is not supported interactively by herdr-tasks; use review-agy.sh for a one-shot review' ;;
    *) fail "agent kind is not supported by the $1 backend" ;;
  esac
}
