# shellcheck shell=bash
# Shared plumbing for the PreToolUse/Bash guards that judge git and gh calls.
# Source it; it defines functions only.
#
# hook_read_input   sets $cmd and $cwd from the hook payload. An unparseable
#                   payload is matched as raw text (a needless prompt is cheaper
#                   than a silently skipped check).
# hook_decide       emit a PreToolUse decision (allow is the absence of output).
# hook_calls        JSON list of the git/gh invocations in $cmd (invocations.py).

HOOK_LIB=$(dirname "${BASH_SOURCE[0]}")

hook_read_input() {
  local input
  input=$(cat)
  if cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null); then
    cwd=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null)
  else
    cmd=$input
    cwd=""
  fi
  [ -z "$cwd" ] && cwd=$PWD
  return 0
}

hook_decide() { # allow|ask|deny reason
  jq -nc --arg d "$1" --arg r "$2" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: $d,
      permissionDecisionReason: $r
    }
  }'
}

hook_calls() {
  command -v python3 >/dev/null 2>&1 || return 1
  python3 "$HOOK_LIB/invocations.py" --cwd "$cwd" <<<"$cmd" 2>/dev/null
}
