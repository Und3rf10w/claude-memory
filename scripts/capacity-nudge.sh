#!/usr/bin/env bash
set -euo pipefail

STATS_FILE="${CLAUDE_PLUGIN_DATA:-/tmp}/memory-stats.json"

if [[ ! -f "$STATS_FILE" ]]; then
  exit 0
fi

LINE_PCT=$(jq -r '.line_pct // 0' "$STATS_FILE")
BYTE_PCT=$(jq -r '.byte_pct // 0' "$STATS_FILE")
MEMORY_MD_LINES=$(jq -r '.memory_md_lines // 0' "$STATS_FILE")
MAX_LINES=$(jq -r '.max_lines // 200' "$STATS_FILE")

if [[ "$LINE_PCT" -ge "$BYTE_PCT" ]]; then
  HEADLINE_PCT="$LINE_PCT"
else
  HEADLINE_PCT="$BYTE_PCT"
fi

if [[ "$HEADLINE_PCT" -gt 80 ]]; then
  jq -n \
    --arg ctx "[enhanced-memory] MEMORY.md at ${HEADLINE_PCT}% capacity (${MEMORY_MD_LINES}/${MAX_LINES} lines). Consider running /memory-health." \
    '{"hookSpecificOutput": {"hookEventName": "Stop", "additionalContext": $ctx}}'
else
  exit 0
fi
