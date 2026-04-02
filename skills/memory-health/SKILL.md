---
name: memory-health
description: "Generate a comprehensive memory health report: MEMORY.md index usage vs caps, staleness by file mtime, duplicate content detection, and consolidation suggestions."
disable-model-invocation: true
user-invocable: true
version: "1.0.0"
---

Generate a comprehensive memory health report by following these steps:

## Step 1: Locate the Memory Directory

Compute the memory directory path:
- BASE = value of `$CLAUDE_CONFIG_DIR` environment variable, or `~/.claude` if not set
- Get the current git root (run `git rev-parse --show-toplevel` or use the working directory if not a git repo)
- Sanitize the git root path: replace all non-alphanumeric characters with `-` using `tr`
- Memory path = `$BASE/projects/<sanitized-path>/memory/`

## Step 2: Analyze MEMORY.md Index

Read `$MEMORY_DIR/MEMORY.md` and check:
- **Line count**: Count total lines. Cap is 200 lines. Compute percentage used.
- **Byte count**: Check file size in bytes. Cap is 25KB (25,600 bytes). Compute percentage used.
- **Broken links**: For each entry that references a `.md` file (pattern `[...](file.md)`), verify the file exists in the memory directory. Flag any entries pointing to nonexistent files.
- **Oversized entries**: Flag any index entries exceeding 150 characters.

## Step 3: Analyze Topic Files

For each `.md` file in the memory directory (excluding MEMORY.md itself):
- Read the file and validate its YAML frontmatter (between `---` delimiters)
- Check that frontmatter contains: `name`, `description`, and `type` fields
- Verify `type` is one of: `user`, `feedback`, `project`, or `reference`
- Record file size in bytes
- Check file modification time (mtime). Flag files not modified in >90 days as "possibly stale"
- Flag files missing a `description` field (reduces relevance matching in future sessions)

## Step 4: Detect Potential Duplicates

Compare the `description` fields across all topic files:
- Look for files whose descriptions share significant overlapping keywords or phrases
- Flag pairs where descriptions appear to cover the same topic
- Note: do not flag intentional specializations (e.g., "feedback on testing" vs "feedback on deployments")

## Step 5: Output Structured Report

Produce a markdown report with the following sections:

### Index Health

```
Lines: <count>/200 (<percent>%) [OK|WARNING|CRITICAL]
Bytes: <size>/<25600> (<percent>%) [OK|WARNING|CRITICAL]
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
