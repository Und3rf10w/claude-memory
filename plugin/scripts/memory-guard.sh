#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${CLAUDE_PLUGIN_ROOT:-}" ]]; then
  exit 0
fi

source "${CLAUDE_PLUGIN_ROOT}/scripts/lib.sh" || {
  jq -n '{"decision": "block", "reason": "enhanced-memory: lib.sh failed to load — blocking memory write as a precaution."}' 2>/dev/null
  exit 0
}

if ! command -v jq >/dev/null 2>&1; then
  exit 0
fi

HOOK_INPUT=$(cat)

TOOL_NAME=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_name // ""')
FILE_PATH=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.file_path // ""')

if [[ -z "$FILE_PATH" ]]; then
  exit 0
fi

get_memory_dir

if ! is_memory_path "$FILE_PATH"; then
  exit 0
fi

case "$TOOL_NAME" in
  Write)
    CONTENT=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.content // ""')
    ;;
  Edit)
    CONTENT=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.new_string // ""')
    ;;
  *)
    exit 0
    ;;
esac

if [[ -z "$CONTENT" ]]; then
  exit 0
fi

THREAT=$(scan_for_threats "$CONTENT")
if [[ -n "$THREAT" ]]; then
  jq -n --arg reason "enhanced-memory: Memory write blocked — ${THREAT}. Memory files are injected into the system prompt and must not contain injection or exfiltration payloads." \
    '{"decision": "block", "reason": $reason}'
  exit 0
fi

# Split-Edit injection check — project what the file will look like post-edit
if [[ "$TOOL_NAME" == "Edit" && -f "$FILE_PATH" ]]; then
  OLD_STRING=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.old_string // ""')
  if [[ -n "$OLD_STRING" && -n "$CONTENT" ]]; then
    EXISTING=$(cat "$FILE_PATH")
    PROJECTED="${EXISTING//$OLD_STRING/$CONTENT}"
    PROJECTED_THREAT=$(scan_for_threats "$PROJECTED")
    if [[ -n "$PROJECTED_THREAT" ]]; then
      jq -n --arg reason "enhanced-memory: Memory edit blocked — post-edit file content would contain: ${PROJECTED_THREAT}" \
        '{"decision": "block", "reason": $reason}'
      exit 0
    fi
  fi
fi

# Duplicate check (Write only)
# Note: $CONTENT has trailing newlines stripped by $() command substitution.
# To compare consistently, we normalize file contents the same way: read via
# cat inside $(), which also strips trailing newlines, then hash both sides.
if [[ "$TOOL_NAME" == "Write" ]]; then
  CONTENT_HASH=$(printf '%s' "$CONTENT" | compute_hash)

  if [[ -f "$FILE_PATH" ]]; then
    existing_hash=$(printf '%s' "$(cat "$FILE_PATH")" | compute_hash)
    if [[ "$existing_hash" == "$CONTENT_HASH" ]]; then
      jq -n '{"decision": "block", "reason": "enhanced-memory: Duplicate write blocked — this memory file already contains exactly this content."}'
      exit 0
    fi
  fi

  # Check other .md files in MEM_DIR for identical content
  while IFS= read -r other_file; do
    if [[ "$other_file" == "$FILE_PATH" ]]; then
      continue
    fi
    other_hash=$(printf '%s' "$(cat "$other_file")" | compute_hash)
    if [[ "$other_hash" == "$CONTENT_HASH" ]]; then
      other_name=$(basename "$other_file")
      jq -n --arg name "$other_name" \
        '{"decision": "block", "reason": ("enhanced-memory: Duplicate write blocked — identical content already exists in memory file " + $name + ".")}'
      exit 0
    fi
  done < <(find "$MEM_DIR" -maxdepth 2 -name "*.md" ! -name "MEMORY.md" 2>/dev/null || true)
fi

exit 0
