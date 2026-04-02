---
name: memory-search
description: "Search past session transcripts (JSONL files) for terms not found in active memory. Use when looking up prior work or recalling things from past sessions."
argument-hint: "<search term>"
disable-model-invocation: true
user-invocable: true
version: "1.0.0"
---

Search past session transcripts for the provided search term by following these steps:

## Step 1: Locate the Session Directory

Compute the session directory path (check overrides in order):
1. If `$CLAUDE_COWORK_MEMORY_PATH_OVERRIDE` is set, derive the session dir by going to its parent directory (the project dir): use `dirname <override-path>` if the override ends in `/memory`, otherwise compute the project dir independently using BASE + sanitized path.
2. Otherwise, determine BASE: `$CLAUDE_CODE_REMOTE_MEMORY_DIR` (remote sessions) or `$CLAUDE_CONFIG_DIR` or `~/.claude`
3. Get the current project root (git root or working directory)
4. Sanitize the project root path: replace all non-alphanumeric characters with `-`
5. Session directory = `$BASE/projects/<sanitized-path>/`
6. Session files are `*.jsonl` files in that directory

If no search term was provided as an argument, ask the user what they want to search for before proceeding.

## Step 2: Search Session Files

Use the Grep tool to search all `.jsonl` files in the session directory for the search term:
- Search pattern: the provided search term (case-insensitive)
- File glob: `*.jsonl`
- Use `output_mode: "content"` to get matching lines with context

IMPORTANT: Before passing the search term to Grep, escape any regex special characters. Replace each of these characters with a backslash-escaped version: `.` `*` `+` `?` `[` `]` `(` `)` `{` `}` `^` `$` `|` `\\`. For example, search term `Button.tsx` should become `Button\\.tsx` in the Grep pattern.

Note: Do NOT use the Read tool to read large JSONL files directly — use Grep for efficiency.

## Step 3: Parse Results

JSONL files contain serialized conversation messages. Each line is a JSON object. When processing matches:
- Extract the human-readable text content from matched lines. JSONL transcript format: Each line is a JSON object with fields including `type` (e.g., 'assistant', 'human'), and `message` containing `content` — an array of blocks, each with `type: 'text'` and a `text` string field. Extract the `text` fields for human-readable content.
- Identify the file each match came from (the UUID filename corresponds to a session)
- Use the file's modification time (mtime) as an approximate session date
- Group results by file/session for clarity

## Step 4: Summarize Findings

Report:
- How many `.jsonl` files were searched
- Total number of matches found
- For each session with matches:
  - Approximate date (from file mtime)
  - Relevant excerpts showing context around the match
  - Brief description of what was being discussed

If no results are found:
- Suggest trying broader or alternative search terms
- Note that very old sessions may have been pruned

## Step 5: Offer to Save Findings

After presenting results, ask the user:
- Whether any of the found information should be saved to active memory
- If yes, help create an appropriate memory file (user/feedback/project/reference type) with proper frontmatter
- Ensure the new memory is added to MEMORY.md index

Note: Only offer to save information that is not already captured in existing memory files. Check `MEMORY.md` first to avoid creating duplicates.
