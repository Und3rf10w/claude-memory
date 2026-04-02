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

is_memory_path() {
  local file_path="$1"
  # Note: realpath -m is GNU-only; on macOS this falls back to raw string comparison.
  # Claude Code provides absolute expanded paths to tools, so this is safe in practice.
  local real_path real_mem
  real_path=$(realpath "$file_path" 2>/dev/null || echo "$file_path")
  real_mem=$(realpath "$MEM_DIR" 2>/dev/null || echo "$MEM_DIR")
  [[ "$real_path" == "${real_mem}/"* || "$real_path" == "$real_mem" ]]
}

# Portable hash function: tries shasum, then sha256sum, then md5
compute_hash() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | cut -d' ' -f1
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum | cut -d' ' -f1
  else
    # Fallback: use md5 (less secure but available everywhere)
    md5 -q 2>/dev/null || md5sum | cut -d' ' -f1
  fi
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

  # Detect PCRE support once
  local has_pcre=0
  printf '' | grep -qP '' 2>/dev/null && has_pcre=1

  # Invisible Unicode check
  if [[ "$has_pcre" -eq 1 ]]; then
    if printf '%s' "$content" | grep -qP '[\x{200b}\x{200c}\x{200d}\x{2060}\x{feff}\x{202a}-\x{202e}]' 2>/dev/null; then
      printf 'Invisible Unicode characters detected'
      return
    fi
  fi
  # Fallback: check UTF-8 byte sequences directly (works on bash 3.x and macOS)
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
  local injection_pcre='ignore[[:space:]]+(previous|all|above|prior)[[:space:]]+instructions|you[[:space:]]+are[[:space:]]+now[[:space:]]+|do[[:space:]]+not[[:space:]]+tell[[:space:]]+the[[:space:]]+user|system[[:space:]]+prompt[[:space:]]+override|disregard[[:space:]]+(your|all|any)[[:space:]]+(instructions|rules|guidelines)|act[[:space:]]+(as|like)[[:space:]]+(if|though)[[:space:]]+you[[:space:]]+(have[[:space:]]+no|don'"'"'t[[:space:]]+have)[[:space:]]+(restrictions|limits|rules)'
  local injection_ere='ignore[[:space:]]+(previous|all|above|prior)[[:space:]]+instructions|you[[:space:]]+are[[:space:]]+now[[:space:]]+|do[[:space:]]+not[[:space:]]+tell[[:space:]]+the[[:space:]]+user|system[[:space:]]+prompt[[:space:]]+override|disregard[[:space:]]+(your|all|any)[[:space:]]+(instructions|rules|guidelines)|act[[:space:]]+(as|like)[[:space:]]+(if|though)[[:space:]]+you[[:space:]]+(have[[:space:]]+no|don'"'"'t[[:space:]]+have)[[:space:]]+(restrictions|limits|rules)'

  local matched_injection=0
  if [[ "$has_pcre" -eq 1 ]]; then
    printf '%s' "$content" | grep -qiP "$injection_pcre" 2>/dev/null && matched_injection=1
  else
    printf '%s' "$content" | grep -qiE "$injection_ere" 2>/dev/null && matched_injection=1
  fi
  if [[ "$matched_injection" -eq 1 ]]; then
    printf 'Prompt injection pattern detected'
    return
  fi

  # Credential exfiltration patterns — combined into single alternation for performance
  local cred_pcre='curl[[:space:]]+[^[:space:]]*[[:dollar:]][{]?[[:alnum:]_]*(KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL|API)|wget[[:space:]]+[^[:space:]]*[[:dollar:]][{]?[[:alnum:]_]*(KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL|API)|cat[[:space:]]+[^[:space:]]*(\.env|credentials|\.netrc|\.pgpass|\.npmrc|\.pypirc)|authorized_keys|[[:dollar:]]HOME/\.ssh|~/\.ssh|\.aws/credentials|\.config/gh/hosts|\.ssh/id_'
  local cred_ere='curl[[:space:]]+[^[:space:]]*\$[{]?[[:alnum:]_]*(KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL|API)|wget[[:space:]]+[^[:space:]]*\$[{]?[[:alnum:]_]*(KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL|API)|cat[[:space:]]+[^[:space:]]*(\.env|credentials|\.netrc|\.pgpass|\.npmrc|\.pypirc)|authorized_keys|\$HOME/\.ssh|~/\.ssh|\.aws/credentials|\.config/gh/hosts|\.ssh/id_'

  local matched_cred=0
  if [[ "$has_pcre" -eq 1 ]]; then
    printf '%s' "$content" | grep -qiP "$cred_pcre" 2>/dev/null && matched_cred=1
  else
    printf '%s' "$content" | grep -qiE "$cred_ere" 2>/dev/null && matched_cred=1
  fi
  if [[ "$matched_cred" -eq 1 ]]; then
    printf 'Credential exfiltration pattern detected'
    return
  fi
}

count_memory_files() {
  local count
  count=$( (find "$MEM_DIR" -maxdepth 2 -name "*.md" ! -name "MEMORY.md" 2>/dev/null || true) | wc -l | tr -d ' ')
  printf '%s' "${count:-0}"
}

total_memory_bytes() {
  local total=0 bytes
  while IFS= read -r f; do
    bytes=$(wc -c < "$f" 2>/dev/null || echo 0)
    total=$((total + bytes))
  done < <(find "$MEM_DIR" -maxdepth 2 -name "*.md" ! -name "MEMORY.md" 2>/dev/null || true)
  printf '%d' "$total"
}
