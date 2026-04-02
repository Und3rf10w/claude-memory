---
name: memory-capacity
description: "Show an on-demand capacity dashboard for the auto-memory system: MEMORY.md index usage, topic file count, total size, and warning levels."
disable-model-invocation: true
user-invocable: true
version: "1.0.0"
---

Display a memory capacity dashboard by following these steps:

## Step 1: Try Cached Stats

Attempt to read `${CLAUDE_PLUGIN_DATA}/memory-stats.json`. This file may be written by the async PostToolUse hook with pre-computed statistics.

If the file exists and was modified within the last hour, use the cached stats and skip Step 2.

If the file does not exist or is older than 1 hour, proceed to Step 2.

## Step 2: Compute Stats Directly

Compute the memory directory path:
- BASE = value of `$CLAUDE_CONFIG_DIR` environment variable, or `~/.claude` if not set
- Get the current project root (git root or working directory)
- Sanitize the project root: replace all non-alphanumeric characters with `-` using `tr`
- Memory dir = `$BASE/projects/<sanitized-path>/memory/`

Collect the following stats:
- Read `MEMORY.md`: count lines and bytes
- List all `.md` files in memory dir (excluding MEMORY.md): count them
- Sum total bytes across all topic `.md` files

## Step 3: Format the Dashboard

Display a formatted capacity dashboard. Use block characters to render progress bars (filled: `█`, empty: `░`). Each bar is 10 characters wide.

Compute status for each metric:
- OK: usage < 75%
- WARNING: usage 75-90%
- CRITICAL: usage > 90%

Example format:

```
## Memory Capacity Dashboard

### MEMORY.md Index
Lines: ████████░░ 160/200 (80%) [WARNING]
Bytes: ██████░░░░ 15,000/25,600 (59%) [OK]

### Topic Files
Count: 12 files
Total: 8.5KB

### Status: WARNING
MEMORY.md line usage is above 75%. Consider consolidating entries with /memory-consolidate.
```

Caps for MEMORY.md:
- Lines: 200 (lines after 200 are truncated and not loaded into context)
- Bytes: 25,600 (25KB)

The overall status is the highest severity across all metrics.

Status messages:
- CRITICAL: "MEMORY.md is nearly full. Run /memory-consolidate --apply immediately to avoid context truncation."
- WARNING: "MEMORY.md usage is above 75%. Consider consolidating entries with /memory-consolidate."
- OK: "Memory system is healthy. No action needed."
