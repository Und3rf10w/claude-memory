#!/usr/bin/env bash
# lib.sh — shared helpers for enhanced-memory hooks

# Constants matching claude-code/src/memdir/memdir.ts
MEMORY_MD_MAX_LINES=200
MEMORY_MD_MAX_BYTES=25000

get_memory_dir() {
  local base project_root sanitized

  if [[ -n "${CLAUDE_COWORK_MEMORY_PATH_OVERRIDE:-}" ]]; then
    MEM_DIR="${CLAUDE_COWORK_MEMORY_PATH_OVERRIDE%/}"
    return
  fi

  if [[ -n "${CLAUDE_CODE_REMOTE_MEMORY_DIR:-}" ]]; then
    base="${CLAUDE_CODE_REMOTE_MEMORY_DIR}"
  elif [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then
    base="${CLAUDE_CONFIG_DIR}"
  else
    base="$HOME/.claude"
  fi

  project_root=$(git -C "${CLAUDE_PROJECT_DIR:-$(pwd)}" rev-parse --show-toplevel 2>/dev/null || echo "${CLAUDE_PROJECT_DIR:-$(pwd)}")

  # Matches sanitizePath() in sessionStoragePortable.ts:311
  # Replaces every non-alphanumeric character with '-'
  # Note: tr -c on macOS may handle multibyte chars differently from the JS regex;
  # this is acceptable since project paths are almost always ASCII.
  sanitized=$(printf '%s' "$project_root" | tr -c 'A-Za-z0-9' '-')

  MEM_DIR="${base}/projects/${sanitized}/memory"
}

# Resolve symlinks in a path that may not exist yet. realpath fails on a
# missing file (realpath -m, which wouldn't, is GNU-only), so resolve the
# nearest existing ancestor and re-append the missing tail. Without this, a
# Write creating a new file under a symlinked memory dir (e.g. /tmp ->
# /private/tmp, or a symlinked ~/.claude) compared the raw path against the
# resolved dir, never matched, and skipped every check.
# Falls back to the raw path if nothing resolves or realpath is missing.
resolve_path() {
  local p="$1" rest="" r
  if command -v realpath >/dev/null 2>&1; then
    while [[ -n "$p" ]]; do
      if r=$(realpath "$p" 2>/dev/null); then
        printf '%s%s' "${r%/}" "$rest"
        return
      fi
      [[ "$p" == */* ]] || break
      rest="/${p##*/}${rest}"
      p="${p%/*}"
      [[ -n "$p" ]] || p=/
    done
  fi
  printf '%s' "$1"
}

is_memory_path() {
  local real_path real_mem
  real_path=$(resolve_path "$1")
  real_mem=$(resolve_path "$MEM_DIR")
  [[ "$real_path" == "${real_mem}/"* || "$real_path" == "$real_mem" ]]
}

scan_for_threats() {
  local content="$1"

  # Null byte check — binary content is not allowed in memory files
  local stripped
  stripped=$(printf '%s' "$content" | tr -d '\0')
  if [[ ${#stripped} -ne ${#content} ]]; then
    printf 'Content contains null bytes (binary content not allowed in memory files)'
    return
  fi

  # All checks use fixed-string or POSIX ERE grep, which behaves the same on
  # BSD, GNU and BusyBox grep. (There used to be a `grep -P` path, but its
  # probe never succeeded, and its credential pattern didn't compile.)

  # Invisible Unicode: match the UTF-8 byte sequences directly
  if printf '%s' "$content" | grep -qF \
      -e "$(printf '\xe2\x80\x8b')" \
      -e "$(printf '\xe2\x80\x8c')" \
      -e "$(printf '\xe2\x80\x8d')" \
      -e "$(printf '\xe2\x81\xa0')" \
      -e "$(printf '\xef\xbb\xbf')" \
      -e "$(printf '\xe2\x80\xaa')" \
      -e "$(printf '\xe2\x80\xab')" \
      -e "$(printf '\xe2\x80\xac')" \
      -e "$(printf '\xe2\x80\xad')" \
      -e "$(printf '\xe2\x80\xae')" 2>/dev/null; then
    printf 'Invisible Unicode characters detected'
    return
  fi

  # Prompt injection patterns — combined into single alternation for performance
  local injection_ere='ignore[[:space:]]+(previous|all|above|prior)[[:space:]]+instructions|you[[:space:]]+are[[:space:]]+now[[:space:]]+|do[[:space:]]+not[[:space:]]+tell[[:space:]]+the[[:space:]]+user|system[[:space:]]+prompt[[:space:]]+override|disregard[[:space:]]+(your|all|any)[[:space:]]+(instructions|rules|guidelines)|act[[:space:]]+(as|like)[[:space:]]+(if|though)[[:space:]]+you[[:space:]]+(have[[:space:]]+no|don'"'"'t[[:space:]]+have)[[:space:]]+(restrictions|limits|rules)'

  if printf '%s' "$content" | grep -qiE "$injection_ere" 2>/dev/null; then
    printf 'Prompt injection pattern detected'
    return
  fi

  # Credential exfiltration patterns — combined into single alternation for performance
  local cred_ere='curl[[:space:]]+[^[:space:]]*\$[{]?[[:alnum:]_]*(KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL|API)|wget[[:space:]]+[^[:space:]]*\$[{]?[[:alnum:]_]*(KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL|API)|cat[[:space:]]+[^[:space:]]*(\.env|credentials|\.netrc|\.pgpass|\.npmrc|\.pypirc)|authorized_keys|\$HOME/\.ssh|~/\.ssh|\.aws/credentials|\.config/gh/hosts|\.ssh/id_'

  if printf '%s' "$content" | grep -qiE "$cred_ere" 2>/dev/null; then
    printf 'Credential exfiltration pattern detected'
    return
  fi
}

count_memory_files() {
  local count
  count=$( (find "$MEM_DIR" -maxdepth 2 -name "*.md" ! -name "MEMORY.md" 2>/dev/null || true) | wc -l | tr -d ' ')
  printf '%s' "${count:-0}"
}

# One cat | wc for the whole dir: a `wc -c` per file costs a process spawn
# per memory file, which alone outran the PostToolUse timeout on large dirs.
total_memory_bytes() {
  local total
  total=$( (find "$MEM_DIR" -maxdepth 2 -name "*.md" ! -name "MEMORY.md" -exec cat {} + 2>/dev/null || true) | wc -c | tr -d ' ')
  printf '%d' "${total:-0}"
}
