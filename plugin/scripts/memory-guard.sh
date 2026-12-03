#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${CLAUDE_PLUGIN_ROOT:-}" ]]; then
  exit 0
fi

source "${CLAUDE_PLUGIN_ROOT}/scripts/lib.sh" || {
  jq -n '{"decision": "block", "reason": "enhanced-memory: lib.sh failed to load — blocking memory write as a precaution."}' 2>/dev/null
  exit 0
}

if ! command -v jq >/dev/null 2>&1; then
  exit 0
fi

HOOK_INPUT=$(cat)

# This hook runs before every Write/Edit, memory or not, so the routing fields
# come from a single jq. A tool name never contains a newline: the first line
# is the name and the rest is the path. An empty path leaves no newline at
# all, since $() strips trailing ones.
ROUTE=$(printf '%s' "$HOOK_INPUT" | jq -r '"\(.tool_name // "")\n\(.tool_input.file_path // "")"')
TOOL_NAME=${ROUTE%%$'\n'*}
case "$ROUTE" in
  *$'\n'*) FILE_PATH=${ROUTE#*$'\n'} ;;
  *) FILE_PATH="" ;;
esac

if [[ -z "$FILE_PATH" ]]; then
  exit 0
fi

get_memory_dir

if ! is_memory_path "$FILE_PATH"; then
  exit 0
fi

case "$TOOL_NAME" in
  Write)
    CONTENT=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.content // ""')
    ;;
  Edit)
    CONTENT=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.new_string // ""')
    ;;
  *)
    exit 0
    ;;
esac

if [[ -z "$CONTENT" ]]; then
  exit 0
fi

THREAT=$(scan_for_threats "$CONTENT")
if [[ -n "$THREAT" ]]; then
  jq -n --arg reason "enhanced-memory: Memory write blocked — ${THREAT}. Memory files are injected into the system prompt and must not contain injection or exfiltration payloads." \
    '{"decision": "block", "reason": $reason}'
  exit 0
fi

# Split-Edit injection check — project what the file will look like post-edit
if [[ "$TOOL_NAME" == "Edit" && -f "$FILE_PATH" ]]; then
  OLD_STRING=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.old_string // ""')
  REPLACE_ALL=$(printf '%s' "$HOOK_INPUT" | jq -r '.tool_input.replace_all // false')
  if [[ -n "$OLD_STRING" && -n "$CONTENT" ]]; then
    # Literal index/substr replace in perl: bash ${var//pat/rep} is a glob
    # match with ~quadratic cost (a 50KB file takes minutes, larger never
    # finishes — the hook times out and the scan silently never runs).
    # The Edit tool replaces only the first occurrence unless replace_all,
    # so the projection mirrors that. Strings travel via env, not code text.
    # Fail-open on error: an empty projection scans clean, matching the
    # plugin's posture everywhere except lib.sh load.
    PROJECTED=$(EM_OLD="$OLD_STRING" EM_NEW="$CONTENT" EM_ALL="$REPLACE_ALL" perl -e '
      local $/; my $data = <STDIN>;
      my ($old, $new) = ($ENV{EM_OLD}, $ENV{EM_NEW});
      my ($out, $p) = ("", 0);
      while ((my $i = index($data, $old, $p)) >= 0) {
        $out .= substr($data, $p, $i - $p) . $new;
        $p = $i + length($old);
        last unless $ENV{EM_ALL} eq "true";
      }
      print $out . substr($data, $p);
    ' < "$FILE_PATH" 2>/dev/null || true)
    PROJECTED_THREAT=$(scan_for_threats "$PROJECTED")
    if [[ -n "$PROJECTED_THREAT" ]]; then
      jq -n --arg reason "enhanced-memory: Memory edit blocked — post-edit file content would contain: ${PROJECTED_THREAT}" \
        '{"decision": "block", "reason": $reason}'
      exit 0
    fi
  fi
fi

# Duplicate check (Write only): one perl pass over the target and every other
# *.md (depth <= 2, except MEMORY.md). A per-file loop of cat + shasum (itself
# a perl script on macOS) + cut costs a few process spawns per memory file:
# at a few hundred files the hook outran its timeout and the write went
# through unchecked. $CONTENT lost NULs and trailing newlines to $(); file
# contents get the same normalization, then compare directly, no hashing.
# Fail-open on error (no duplicate reported), like the projection above.
if [[ "$TOOL_NAME" == "Write" ]]; then
  DUPLICATE=$(printf '%s' "$CONTENT" | perl -e '
    undef $/;
    my ($dir, $self) = @ARGV;
    my $want = <STDIN>; $want = "" unless defined $want;
    sub same {
      open(my $fh, "<", $_[0]) or return 0;
      my $d = <$fh>; $d = "" unless defined $d;
      $d =~ tr/\0//d; $d =~ s/\n+\z//;
      return $d eq $want;
    }
    sub walk {
      my ($d, $depth) = @_;
      opendir(my $dh, $d) or return;
      for my $e (readdir $dh) {
        next if $e eq "." || $e eq "..";
        my $p = "$d/$e";
        if ($e =~ /\.md\z/ && $e ne "MEMORY.md" && $p ne $self && -f $p && same($p)) {
          print "other:$e"; exit;
        }
        walk($p, $depth + 1) if $depth < 2 && -d $p && !-l $p;
      }
    }
    if (-f $self && same($self)) { print "self"; exit; }
    walk($dir, 1);
  ' "$MEM_DIR" "$FILE_PATH" 2>/dev/null || true)

  case "$DUPLICATE" in
    self)
      jq -n '{"decision": "block", "reason": "enhanced-memory: Duplicate write blocked — this memory file already contains exactly this content."}'
      exit 0
      ;;
    other:*)
      jq -n --arg name "${DUPLICATE#other:}" \
        '{"decision": "block", "reason": ("enhanced-memory: Duplicate write blocked — identical content already exists in memory file " + $name + ".")}'
      exit 0
      ;;
  esac
fi

exit 0
