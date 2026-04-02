---
name: memory-consolidate
description: "Review all memory files and suggest merging overlapping entries, removing stale ones, and shortening oversized MEMORY.md index entries. Produces an actionable consolidation plan."
argument-hint: "[--dry-run | --apply]"
---

Review memory files and produce a consolidation plan. Default mode is `--dry-run` (show plan only). Pass `--apply` to implement changes after confirmation.

## Step 1: Find and Read Memory Files

Compute the memory directory path (check overrides in order):
1. If `$CLAUDE_COWORK_MEMORY_PATH_OVERRIDE` is set, use it directly as the memory dir
2. Otherwise, determine BASE: `$CLAUDE_CODE_REMOTE_MEMORY_DIR` (remote sessions) or `$CLAUDE_CONFIG_DIR` or `~/.claude`
3. Get the current project root (git root or working directory)
4. Sanitize the project root: replace all non-alphanumeric characters with `-`
5. Memory dir = `$BASE/projects/<sanitized-path>/memory/`

Read all `.md` files in the memory directory, including `MEMORY.md`. For each topic file, extract:
- Frontmatter fields: `name`, `description`, `type`
- Body content
- File modification time (mtime)
- File size in bytes

## Step 2: Identify Consolidation Opportunities

Analyze the files for the following issues:

### Mergeable Files
Files that cover the same topic or have significantly overlapping content. Look for:
- Files with nearly identical `description` fields
- Files whose body content discusses the same subject from different angles
- Multiple `feedback` files that could be combined into one

### Stale Entries
Files of type `project` or `reference` that have not been modified in >90 days. These may refer to concluded initiatives or outdated external resources.

### Oversized MEMORY.md Entries
Index entries in `MEMORY.md` that exceed 150 characters. These take up excessive space in the loaded context.

### Missing Metadata
Topic files missing required frontmatter fields (`name`, `description`, `type`) or with an invalid `type` value (must be `user`, `feedback`, `project`, or `reference`).

## Step 3: Output Structured Plan

Produce a report with the following sections:

### Merge Candidates
For each pair/group of mergeable files:
- List the files and their descriptions
- Suggest a merged file name and combined description
- Show what content would be kept vs. dropped

### Stale Entries to Remove
For each stale file:
- Filename, type, last modified date, age in days
- Brief description of what the file contains
- Recommendation: remove or update

### MEMORY.md Entry Improvements
For each oversized entry (>150 chars):
- Show current entry text with character count
- Suggest a shortened version under 150 chars

### Missing Metadata
For each file with invalid or missing frontmatter:
- Filename and which fields are missing or invalid
- Suggested values based on file content

### Summary
```
Files analyzed: N
Merge candidates: N pairs
Stale entries: N files
Oversized index entries: N entries
Missing metadata: N files
Estimated lines saved in MEMORY.md: N
```

## Step 4: Apply Changes (if --apply)

If the `--apply` flag was passed:
1. Present the full plan from Step 3
2. Ask for explicit user confirmation before making any changes: "Shall I apply this consolidation plan? (yes/no)"
3. Only proceed after the user confirms
4. For each merge:
   0. Create a backup of all memory files: copy the entire memory directory to `<memory-parent>/memory-backup-YYYY-MM-DD-HHMMSS/`. Report the backup path to the user. If the backup fails, abort.
   - Write the merged file, update MEMORY.md, then delete the source files. After writing each merged file, verify it exists and is non-empty (read it back) before deleting source files. If any write fails, abort consolidation and direct the user to the backup.
5. For each stale removal: confirm individually for each file before deleting
6. For each MEMORY.md entry shortening: apply the edit
7. For missing metadata: apply frontmatter fixes

If `--dry-run` or no flag: show the plan only. Do not modify any files.

Always ask for confirmation before any destructive changes (file removal or merging that deletes source files).
