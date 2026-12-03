#!/usr/bin/env bash
set -euo pipefail
HOOK_INPUT=$(cat)
# Fast path: this hook runs before every Bash call, and under heavy load each
# extra process costs real time. The pattern below needs a literal "memory/";
# JSON never escapes ASCII letters, so raw input without "memory" can't match.
# Exit before spawning jq or grep. (A plain substring test stays linear.)
case "$HOOK_INPUT" in
  *memory*) ;;
  *) exit 0 ;;
esac
CMD=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.command // ""' 2>/dev/null)
if [[ -z "$CMD" ]]; then exit 0; fi
# Quick heuristic: check if the command contains a path that looks like it targets a memory dir
# Look for patterns like */memory/*.md or explicit memory dir paths
if printf '%s' "$CMD" | grep -qE '(>|>>|tee)\s+.*memory/.*\.md' 2>/dev/null; then
  jq -n '{"decision": "block", "reason": "enhanced-memory: Direct Bash writes to memory files are blocked. Use the Write tool instead, which applies security scanning."}'
  exit 0
fi
exit 0
