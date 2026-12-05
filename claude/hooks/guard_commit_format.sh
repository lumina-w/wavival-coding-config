#!/usr/bin/env bash
# PreToolUse/Bash guard: `git commit` with an inline message (-m / --message)
# must follow Conventional Commits with a mandatory scope, or it is denied.
#
# Only the inline case is judged here. A commit that opens an editor, reads a
# file (-F) or reuses a message has no message this hook can see; the global git
# commit-msg hook is the one that covers those, and also commits made without
# Claude Code. Both read the format from lib/commit_subject.sh, so they cannot
# disagree.
#
# Independent from guard_protected_commit.sh and the other guards: this one
# judges the message, that one the branch. Any deny wins over ask.
#
# Registered without an `if` filter and with no escape hatch, like the other
# guards. It stays quiet whenever it cannot read the message: that is a gap in
# this hook, never a reason to block.
set -uo pipefail

lib=$(dirname "${BASH_SOURCE[0]}")/lib
# shellcheck source=lib/commit_subject.sh
source "$lib/commit_subject.sh"

# The lists in the reason come from the lib, so they cannot drift from the rules.
deny() {
  jq -nc --arg types "$(commit_types_list)" --arg scopes "$(commit_scopes_list)" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: ("Commit message must follow Conventional Commits with mandatory scope: type(scope): message. Allowed types: " + $types + ". Allowed scopes: " + $scopes + ".")
    }
  }'
  exit 0
}

input=$(cat)
cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
[ -z "$cmd" ] && exit 0

# Cheap prefilter so python only starts for commands that could be a commit.
[[ $cmd == *commit* ]] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

while IFS= read -r -d '' subject; do
  commit_subject_check "$subject" || deny
done < <(python3 "$lib/commit_messages.py" <<<"$cmd" 2>/dev/null)

exit 0
