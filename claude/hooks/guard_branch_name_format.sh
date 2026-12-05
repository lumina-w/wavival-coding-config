#!/usr/bin/env bash
# PreToolUse/Bash guard: a branch created through git must be named
# <type>/<kebab-case-description>, with type one of feature, fix, chore,
# refactor, docs, test, security. Invalid names are denied.
#
# Judged: `git checkout -b/-B`, `git switch -c/-C/--create`, `git branch <name>`
# (creation, not listing or deletion), `git branch -m/-c <old> <new>` (the new
# name), and `git worktree add -b/-B`. Chained commands, `bash -c`, `git -C`,
# `cd` and quoting are all covered by lib/invocations.py.
#
# Ask, never a silent pass, when the name cannot be read statically (variables,
# globs, command substitution) or the command cannot be tokenized. Not judged:
# `git worktree add <path>` without -b, where git derives the branch name from
# the path, and refs created by `git push` or `gh`.
#
# Independent from guard_branch_scoped_git.sh, which judges where the branch
# starts. Any deny wins over ask. No escape hatch.
set -uo pipefail
# Character ranges must mean ASCII, whatever the user's locale says.
export LC_ALL=C

# shellcheck source=lib/hook_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook_common.sh"

BRANCH_TYPES='feature|fix|chore|refactor|docs|test|security'
BRANCH_RE="^($BRANCH_TYPES)/[a-z0-9]+(-[a-z0-9]+)*\$"
BRANCH_EXAMPLE='feature/add-login-page'

# Why a name is invalid, in words the author can act on.
diagnose() {
  local name=$1 type desc why=()
  if [[ $name != */* ]]; then
    why+=("no type prefix")
    desc=$name
  else
    type=${name%%/*}
    desc=${name#*/}
    [[ $type =~ ^($BRANCH_TYPES)$ ]] || why+=("type '$type' is not allowed")
  fi
  [[ $desc == *[A-Z]* ]] && why+=("uppercase letters")
  [[ $desc == *_* ]] && why+=("underscores")
  [[ $desc == *--* ]] && why+=("a double hyphen")
  [[ $desc == -* || $desc == *- ]] && why+=("a leading or trailing hyphen")
  [[ $desc == */* && $name == */* ]] && why+=("more than one slash")
  [[ $name == */ || -z $desc ]] && why+=("an empty description")
  if [ "${#why[@]}" -eq 0 ]; then
    why+=("characters outside a-z, 0-9 and single hyphens")
  fi
  local out='' item
  for item in "${why[@]}"; do out+="${out:+, }$item"; done
  printf '%s' "$out"
}

hook_read_input
[ -z "$cmd" ] && exit 0
[[ $cmd == *git* ]] || exit 0
[[ $cmd == *checkout* || $cmd == *switch* || $cmd == *branch* || $cmd == *worktree* ]] || exit 0

asks=()

if ! json=$(hook_calls) || [ "$(jq -r '.ok' <<<"$json" 2>/dev/null)" != true ]; then
  hook_decide ask "Could not parse this command (python3 missing, or unbalanced quotes) and it mentions git branch creation. Confirm any new branch is named <type>/<kebab-case-description> with type feature, fix, chore, refactor, docs, test or security."
  exit 0
fi

while IFS= read -r call; do
  dir=$(jq -r '.dir // ""' <<<"$call")

  while IFS= read -r name; do
    [[ $name =~ $BRANCH_RE ]] && continue
    hook_decide deny "Branch name '$name' is invalid: $(diagnose "$name"). Expected <type>/<kebab-case-description> matching $BRANCH_RE, with type one of ${BRANCH_TYPES//|/, }. Example: $BRANCH_EXAMPLE"
    exit 0
  done < <(jq -r '.creates[]?' <<<"$call")

  if [ "$(jq -r '.unsure // false' <<<"$call")" = true ]; then
    asks+=("git $(jq -r '.sub' <<<"$call"): the new branch name cannot be read statically (variable, glob, command substitution or missing value)")
  fi
done < <(jq -c '.calls[] | select(.tool == "git" and (.sub | IN("checkout", "switch", "branch", "worktree")))' <<<"$json")

if [ "${#asks[@]}" -gt 0 ]; then
  hook_decide ask "${asks[0]}. Confirm it will be named <type>/<kebab-case-description> with type feature, fix, chore, refactor, docs, test or security."
fi
exit 0
