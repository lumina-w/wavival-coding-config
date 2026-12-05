#!/usr/bin/env bash
# Test harness for ~/.claude/hooks/guard_no_claude_branch_push.sh.
set -uo pipefail

HOOK="$(cd "$(dirname "$0")/.." && pwd)/guard_no_claude_branch_push.sh"
pass=0
fail=0

decision() { # payload-json -> none|ask|deny|BAD
  local out
  out=$(printf '%s' "$1" | bash "$HOOK" 2>/dev/null) || { echo BAD; return; }
  [ -z "$out" ] && { echo none; return; }
  jq -r '.hookSpecificOutput.permissionDecision // "BAD"' <<<"$out" 2>/dev/null || echo BAD
}

check() { # expect label got
  if [ "$1" = "$3" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL [%s] expected=%s got=%s\n' "$2" "$1" "$3"
  fi
}

run() { # expect command [cwd]
  check "$1" "$2" "$(decision "$(jq -nc --arg c "$2" --arg d "${3:-/tmp}" '{tool_input:{command:$c},cwd:$d}')")"
}

repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
git -C "$repo" init -q
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$repo" checkout -q -b claude/session-123
claude_repo=$repo
ok_repo=$(mktemp -d)
trap 'rm -rf "$repo" "$ok_repo"' EXIT
git -C "$ok_repo" init -q
git -C "$ok_repo" checkout -q -b fix/real-task

echo "== deny: explicit destinations =="
run deny "git push origin claude/foo"
run deny "git push -u origin claude/foo"
run deny "git push origin HEAD:claude/foo"
run deny "git push origin feature/x:claude/foo"
run deny "git push origin +feature/x:refs/heads/claude/foo"
run deny "git push origin refs/heads/claude/foo"
run deny "git push --force-with-lease origin claude/foo"
run deny "git -C /tmp push origin claude/foo"
run deny "cd /tmp && git push origin claude/foo"
run deny "bash -c 'git push origin claude/foo'"
run deny "git fetch && git push origin claude/foo"

echo "== deny: implicit current branch =="
run deny "git push" "$claude_repo"
run deny "git push origin" "$claude_repo"
run deny "git push origin HEAD" "$claude_repo"
run deny "git push -u origin HEAD" "$claude_repo"
run deny "git -C $claude_repo push"

echo "== pass: valid branches =="
run none "git push origin fix/real-task"
run none "git push -u origin feature/add-login-page"
run none "git push origin HEAD:fix/real-task"
run none "git push" "$ok_repo"
run none "git push origin HEAD" "$ok_repo"
run none "git push origin claudette/foo"
run none "git push origin fix/claude/foo"

echo "== pass: not a push, delete, dry run =="
run none "git status"
run none "echo git push origin claude/foo"
run none "git push --delete origin claude/foo"
run none "git push origin :claude/foo"
run none "git push --dry-run origin claude/foo"
run none "git checkout -b fix/x"

echo "== ask: cannot be resolved =="
run ask "git push" "/nonexistent-dir-for-test"
run ask "git push origin 'claude/foo"

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
