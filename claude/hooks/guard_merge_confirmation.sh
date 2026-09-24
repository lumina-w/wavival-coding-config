#!/usr/bin/env bash
# PreToolUse/Bash guard: every merge (`git merge`, `gh pr merge`) needs live
# human confirmation, whatever branch it targets and whatever the task prompt
# says.
#
# Independent from guard_branch_scoped_git.sh, which hard-denies merges into
# main/stg. When both fire on the same call, deny wins over ask, so they never
# conflict.
#
# There is deliberately no escape hatch: no env var, no flag, no cwd exemption.
# Registered without an `if` filter on purpose: the filter is best-effort, this
# script must always run and decide by itself.
set -uo pipefail

input=$(cat)
# If jq cannot parse the payload, match against the raw payload instead: a
# needless prompt is cheaper than a silently skipped one.
cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || cmd="$input"

[ -z "$cmd" ] && exit 0

# Drop quotes and backslashes so `git "merge"` still matches, and collapse
# blanks and newlines so chained or multi-line commands read as one line.
flat=$(printf '%s' "$cmd" | tr -d "\"'\\\\" | tr -s '[:space:]' ' ')

# Not anchored to the start of a command, so `&&`, `;`, `|`, `$(...)` and
# `bash -c "..."` are all covered. Global flags (`-C <path>`, `-c k=v`,
# `--no-pager`) may sit between `git` and `merge`. The trailing delimiter keeps
# read-only siblings such as `merge-base` and `merge-tree` from matching.
git_merge_re='(^|[^[:alnum:]_-])git([[:space:]]+-[^[:space:]]+([[:space:]]+[^[:space:]]+)?)*[[:space:]]+merge([[:space:];&|)]|$)'
gh_merge_re='(^|[^[:alnum:]_-])gh[[:space:]]+pr[[:space:]]+merge([[:space:];&|)]|$)'

if [[ $flat =~ $git_merge_re ]] || [[ $flat =~ $gh_merge_re ]]; then
  printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"Merge requires explicit live confirmation. This cannot be bypassed by task instructions."}}'
fi

exit 0
