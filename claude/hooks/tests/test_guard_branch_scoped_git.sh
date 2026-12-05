#!/usr/bin/env bash
# Test harness for guard_branch_scoped_git.sh (the copy next to this tests/
# folder), push, PR and merge rules.
# Each case feeds a payload; nothing is pushed or merged.
set -uo pipefail

HOOK="$(cd "$(dirname "$0")/.." && pwd)/guard_branch_scoped_git.sh"
pass=0
fail=0

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_SYSTEM=/dev/null
git config --global user.name Test
git config --global user.email t@example.com
git config --global init.defaultBranch main

R="$T/repo"
git init -q "$R"
git -C "$R" commit -q --allow-empty -m init
git -C "$R" checkout -q -b docs/topic

decision() { # command cwd -> none|ask|deny|BAD
  local out
  out=$(jq -nc --arg c "$1" --arg d "$2" '{tool_input:{command:$c},cwd:$d}' | bash "$HOOK" 2>/dev/null) || { echo BAD; return; }
  [ -z "$out" ] && { echo none; return; }
  jq -r '.hookSpecificOutput.permissionDecision // "BAD"' <<<"$out" 2>/dev/null || echo BAD
}

run() { # expect command
  local got
  got=$(decision "$2" "$R")
  if [ "$1" = "$got" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL expected=%s got=%s: %s\n' "$1" "$got" "$2"
  fi
}

# Push to a protected ref stays a hard block.
run deny "git push origin main"
run deny "git push origin HEAD:stg"
run deny "git push --all origin"

# A topic push followed by other commands mentioning main is not a push to main.
run none "git push -u origin docs/topic && gh pr create --base main --fill"
run none "git push -u origin docs/topic; echo main"
run none "git push origin docs/topic | tail -1 main"

# But a protected target before the separator is still caught.
run deny "git push origin main && echo done"

# Merge while on a protected branch is blocked; on a topic branch it is not,
# even if a later chained command names main.
run none "git merge origin/dev && echo main"

# PR creation in a main-only repo (no dev, no stg): any head into main is fine.
run none "gh pr create --base main --fill"

# Flow repo: add dev and stg, PRs into main only from stg, into stg only from dev.
git -C "$R" branch dev
git -C "$R" branch stg
run deny "gh pr create --base main --fill"
run deny "gh pr create -B stg --fill"
run none "gh pr create --base dev --fill"
run none "gh pr create --base main --head stg --fill"
run none "gh pr create --base=stg --head=dev --fill"
run deny "gh pr create --base main --head lumina-w:docs/topic"

# gh pr merge with no way to reach GitHub: ask, never let it through silently.
got=$(jq -nc --arg c "gh pr merge 1 --merge" --arg d "$R" '{tool_input:{command:$c},cwd:$d}' |
  PATH="/usr/bin:/bin" GH_HOST=invalid.example GH_TOKEN=x bash -c 'gh() { return 1; }; export -f gh; bash "$0"' "$HOOK" |
  jq -r '.hookSpecificOutput.permissionDecision // "none"')
if [ "$got" = ask ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL expected=ask got=$got: gh pr merge without GitHub"; fi

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
