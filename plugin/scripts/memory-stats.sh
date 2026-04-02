#!/usr/bin/env bash
set -euo pipefail
source "${CLAUDE_PLUGIN_ROOT}/scripts/lib.sh" || exit 0

# Exit early if plugin data dir is not available
if [[ -z "${CLAUDE_PLUGIN_DATA:-}" ]]; then
  exit 0
fi

HOOK_INPUT=$(cat)

FILE_PATH=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.file_path // ""')

if [[ -z "$FILE_PATH" ]]; then
  exit 0
fi

get_memory_dir

if ! is_memory_path "$FILE_PATH"; then
  exit 0
fi

MEMORY_MD="${MEM_DIR}/MEMORY.md"

if [[ -f "$MEMORY_MD" ]]; then
  MEMORY_MD_LINES=$(awk 'END{print NR}' "$MEMORY_MD" 2>/dev/null || echo 0)
  MEMORY_MD_BYTES=$(wc -c < "$MEMORY_MD" | tr -d ' ')
else
  MEMORY_MD_LINES=0
  MEMORY_MD_BYTES=0
fi

# Use constants from lib.sh (sourced from memdir.ts caps)
MAX_LINES=$MEMORY_MD_MAX_LINES
MAX_BYTES=$MEMORY_MD_MAX_BYTES

if [[ "$MAX_LINES" -gt 0 ]]; then
  LINE_PCT=$((MEMORY_MD_LINES * 100 / MAX_LINES))
else
  LINE_PCT=0
fi

if [[ "$MAX_BYTES" -gt 0 ]]; then
  BYTE_PCT=$((MEMORY_MD_BYTES * 100 / MAX_BYTES))
else
  BYTE_PCT=0
fi

TOPIC_FILE_COUNT=$(count_memory_files)
TOTAL_BYTES=$(total_memory_bytes)

mkdir -p "${CLAUDE_PLUGIN_DATA}"

jq -n \
  --argjson lines "$MEMORY_MD_LINES" \
  --argjson bytes "$MEMORY_MD_BYTES" \
  --argjson max_lines "$MAX_LINES" \
  --argjson max_bytes "$MAX_BYTES" \
  --argjson line_pct "$LINE_PCT" \
  --argjson byte_pct "$BYTE_PCT" \
  --argjson topic_count "$TOPIC_FILE_COUNT" \
  --argjson total "$TOTAL_BYTES" \
  --arg updated "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{memory_md_lines: $lines, memory_md_bytes: $bytes, max_lines: $max_lines, max_bytes: $max_bytes, line_pct: $line_pct, byte_pct: $byte_pct, topic_file_count: $topic_count, total_bytes: $total, updated_at: $updated}' \
  > "${CLAUDE_PLUGIN_DATA}/memory-stats.json"

# Determine headline percentage (max of line_pct and byte_pct)
if [[ "$LINE_PCT" -ge "$BYTE_PCT" ]]; then
  HEADLINE_PCT="$LINE_PCT"
else
  HEADLINE_PCT="$BYTE_PCT"
fi

# If above 80%, emit additionalContext for Claude to see
if [[ "$HEADLINE_PCT" -gt 80 ]]; then
  jq -n \
    --arg ctx "[enhanced-memory] MEMORY.md at ${HEADLINE_PCT}% capacity (${MEMORY_MD_LINES}/${MAX_LINES} lines). Consider running /memory-health." \
    '{"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": $ctx}}'
fi

exit 0
