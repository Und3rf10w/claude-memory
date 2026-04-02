---
name: memory-health
description: "Generate a comprehensive memory health report: MEMORY.md index usage vs caps, staleness by file mtime, duplicate content detection, and consolidation suggestions."
disable-model-invocation: true
user-invocable: true
version: "1.0.0"
---

Generate a comprehensive memory health report by following these steps:

## Step 1: Locate the Memory Directory

Compute the memory directory path (check overrides in order):
1. If `$CLAUDE_COWORK_MEMORY_PATH_OVERRIDE` is set, use it directly as the full memory path
2. Otherwise, determine BASE: `$CLAUDE_CODE_REMOTE_MEMORY_DIR` (remote sessions) or `$CLAUDE_CONFIG_DIR` or `~/.claude`
3. Get the current git root (run `git rev-parse --show-toplevel` or use the working directory if not a git repo)
4. Sanitize the git root path: replace all non-alphanumeric characters with `-`
5. Memory path = `$BASE/projects/<sanitized-path>/memory/`

If the memory directory does not exist, report: 'Memory directory not found at <computed-path>. No memory has been initialized for this project.' and stop.

## Step 2: Analyze MEMORY.md Index

If MEMORY.md does not exist or is empty, report: 'MEMORY.md: Not found or empty. No index entries are loaded into context. Create memory entries to enable cross-session recall.' and skip to Step 3.

Read `$MEMORY_DIR/MEMORY.md` and check:
- **Line count**: Count total lines. Cap is 200 lines. Compute percentage used.
- **Byte count**: Check file size in bytes. Cap is 25,000 bytes. Compute percentage used.
- **Broken links**: For each entry that references a `.md` file (pattern `[...](file.md)`), verify the file exists in the memory directory. Flag any entries pointing to nonexistent files.
- **Oversized entries**: Flag any index entries exceeding 150 characters.

## Step 3: Analyze Topic Files

For each `.md` file in the memory directory (excluding MEMORY.md itself):
- Read the file and validate its YAML frontmatter (between `---` delimiters)
- Check that frontmatter contains: `name`, `description`, and `type` fields
- Verify `type` is one of: `user`, `feedback`, `project`, or `reference`
- Record file size in bytes
- Check file modification time (mtime). Flag files not modified in >90 days as "possibly stale". To check file modification time, use the Bash tool: `stat -f '%Sm' -t '%Y-%m-%d' <file>` on macOS or `stat -c '%y' <file>` on Linux. Alternatively use `find <dir> -name '<file>' -mtime +90` to find files older than 90 days.
- Flag files missing a `description` field (reduces relevance matching in future sessions)

## Step 4: Detect Potential Duplicates

Compare the `description` fields across all topic files:
- Compare `description` fields across all topic files. Tokenize each description into lowercase words (split on spaces/punctuation). Compute overlap: count words that appear in both descriptions. If two files share more than 50% of their words (Jaccard similarity > 0.5), or share 3+ significant keywords (excluding common words like 'the', 'a', 'and', 'or', 'to', 'for', 'is', 'in', 'of'), flag them as potential duplicates.
- Note: do not flag intentional specializations (e.g., "feedback on testing" vs "feedback on deployments")

## Step 5: Output Structured Report

Produce a markdown report with the following sections:

### Index Health

```
Lines: <count>/200 (<percent>%) [OK|WARNING|CRITICAL]
Bytes: <size>/25000 (<percent>%) [OK|WARNING|CRITICAL]
Broken links: <count> (list them if any)
Oversized entries: <count> (list them if any)
```

Status thresholds: OK (<75%), WARNING (75-90%), CRITICAL (>90%)

### Topic Files

| File | Type | Size | Age (days) | Issues |
|------|------|------|------------|--------|
| filename.md | user/feedback/project/reference | NNN bytes | NN | none / stale / missing description / invalid type |

### Potential Duplicates

List any pairs of files that may contain overlapping content, with their descriptions for comparison.

### Recommendations

Provide actionable suggestions based on findings:
- If MEMORY.md is near capacity: suggest running `/memory-consolidate` to shorten entries
- If stale files found: suggest reviewing and removing outdated project/reference memories
- If broken links found: suggest removing the dangling MEMORY.md entries
- If duplicates found: suggest merging with `/memory-consolidate --apply`
- If missing metadata: suggest updating frontmatter for better relevance matching
