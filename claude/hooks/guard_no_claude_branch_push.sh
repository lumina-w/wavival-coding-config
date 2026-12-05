#!/usr/bin/env bash
# PreToolUse/Bash guard: pushing to a `claude/*` branch is prohibited. Branch
# creation with that prefix is already denied by guard_branch_name_format.sh
# (the type `claude` is not allowed); this guard covers the push side.
#
# The destination of each push (chained, `bash -c`, `-C`, `cd` and quoting are
# covered by lib/invocations.py) is read from the command: the right side of a
# `src:dst` refspec, a bare branch name, or the current branch when the push
# names no branch or pushes HEAD. A destination of `claude/*`, with or without
# `refs/heads/` and a leading `+`, is a deny.
#
# Not judged: --delete and `:dst` pushes (removing a stray claude/* branch from
# the remote is allowed), --dry-run, tags. Ask, never a silent pass, when the
# command cannot be parsed or the current branch cannot be resolved.
#
# Independent from the other guards. Any deny wins over ask. No escape hatch.
set -uo pipefail
export LC_ALL=C

# shellcheck source=lib/hook_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook_common.sh"

CLAUDE_RE='^(refs/heads/)?claude/'

hook_read_input
[ -z "$cmd" ] && exit 0
[[ $cmd == *git* && $cmd == *push* ]] || exit 0

if ! json=$(hook_calls) || [ "$(jq -r '.ok' <<<"$json" 2>/dev/null)" != true ]; then
  hook_decide ask "Could not parse this command (python3 missing, or unbalanced quotes) and it mentions a git push. Confirm it does not push to a claude/* branch, which is prohibited."
  exit 0
fi

deny() {
  hook_decide deny "Pushing to '$1' is prohibited: claude/* branches must never be pushed. Create a branch named <type>/<kebab-case-description> (feature, fix, chore, refactor, docs, test, security) and push that one instead."
  exit 0
}

asks=()

while IFS= read -r call; do
  dir=$(jq -r '.dir // ""' <<<"$call")
  [ "$(jq -r '.delete' <<<"$call")" = true ] && continue
  [ "$(jq -r '.dry' <<<"$call")" = true ] && continue

  current=""
  resolve_current() {
    [ -n "$current" ] && return 0
    [ -z "$dir" ] && return 1
    current=$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null) || return 1
  }

  refspecs=()
  while IFS= read -r r; do refspecs+=("$r"); done < <(jq -r '.refspecs[]?' <<<"$call")

  if [ "${#refspecs[@]}" -eq 0 ]; then
    # Bare `git push`: goes to the current branch (or its upstream).
    if resolve_current; then
      [[ $current =~ $CLAUDE_RE ]] && deny "$current"
    else
      asks+=("the current branch of a bare git push cannot be resolved")
    fi
    continue
  fi

  for spec in "${refspecs[@]}"; do
    spec=${spec#+}
    if [[ $spec == *:* ]]; then
      src=${spec%%:*}
      dst=${spec#*:}
      [ -z "$src" ] || [ -z "$dst" ] && continue
      [[ $dst =~ $CLAUDE_RE ]] && deny "$dst"
      continue
    fi
    # No colon: the name is both source and destination, except HEAD.
    if [ "$spec" = HEAD ]; then
      if resolve_current; then
        [[ $current =~ $CLAUDE_RE ]] && deny "$current"
      else
        asks+=("HEAD of this push cannot be resolved to a branch name")
      fi
    else
      [[ $spec =~ $CLAUDE_RE ]] && deny "$spec"
    fi
  done
done < <(jq -c '.calls[] | select(.tool == "git" and .sub == "push")' <<<"$json")

if [ "${#asks[@]}" -gt 0 ]; then
  hook_decide ask "${asks[0]}. Confirm the push does not target a claude/* branch, which is prohibited."
fi
exit 0
