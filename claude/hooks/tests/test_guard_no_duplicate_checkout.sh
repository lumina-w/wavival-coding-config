#!/usr/bin/env bash
# Test harness for ~/.claude/hooks/guard_no_duplicate_checkout.py.
set -uo pipefail

HOOK="$(cd "$(dirname "$0")/.." && pwd)/guard_no_duplicate_checkout.py"
pass=0
fail=0

decision() { # payload-json -> none|ask|deny|BAD
  local out
  out=$(printf '%s' "$1" | python3 "$HOOK" 2>/dev/null) || { echo BAD; return; }
  [ -z "$out" ] && { echo none; return; }
  jq -r '.hookSpecificOutput.permissionDecision // "BAD"' <<<"$out" 2>/dev/null || echo BAD
}

run() { # expect command cwd
  local got
  got=$(decision "$(jq -nc --arg c "$2" --arg d "$3" '{tool_input:{command:$c},cwd:$d}')")
  if [ "$1" = "$got" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL [%s] expected=%s got=%s\n' "$2" "$1" "$got"
  fi
}

base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT
repo="$base/app"
git init -q "$repo"
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$repo" remote add origin https://github.com/acme/app.git
other="$base/other"
git init -q "$other"
git -C "$other" remote add origin git@github.com:acme/other.git

echo "== deny: worktree outside .agents/worktrees =="
run deny "git worktree add ../app-dev dev" "$repo"  # allow-parent-path: the sibling path this guard must deny
run deny "git worktree add -b feature/x $base/app-x" "$repo"
run deny "git -C $repo worktree add /tmp/elsewhere dev" "$base"
run deny "cd $repo && git worktree add ../app-copy" "$base"  # allow-parent-path: the sibling path this guard must deny
run deny "git worktree add .agents/worktrees" "$repo"
run deny "git worktree add .claude/worktrees/feat-x -b feature/x" "$repo"

echo "== pass: worktree inside .agents/worktrees =="
run none "git worktree add .agents/worktrees/feat-x -b feature/x" "$repo"
run none "git -C $repo worktree add $repo/.agents/worktrees/dev dev" "$base"
run none "git worktree list" "$repo"
run none "git worktree remove .agents/worktrees/feat-x" "$repo"

echo "== ask: worktree path cannot be resolved =="
run ask "cd \$DIR && git worktree add x" "$repo"

echo "== deny: second clone of an existing repo =="
run deny "git clone https://github.com/acme/app.git app-dev" "$base"
run deny "git clone git@github.com:acme/app app-2" "$base"
run deny "git clone https://github.com/Acme/App $base/app-copy" "/tmp"
run deny "git clone https://github.com/acme/app.git tmp" "$repo"

echo "== pass: clone of a repo with no checkout there =="
run none "git clone https://github.com/acme/new.git" "$base"
run none "git clone https://github.com/acme/app.git /tmp/unrelated-$$/app" "$base"

echo "== deny: copying a checkout =="
run deny "cp -r app app-dev" "$base"
run deny "cp -a $repo /tmp/x" "/tmp"
run deny "rsync -a app/ app-dev/" "$base"
run deny "bash -c 'cp -R app app2'" "$base"

echo "== pass: copies that are not a checkout =="
run none "cp -r app/.github /tmp/gh" "$base"
run none "cp app/README.md /tmp/" "$base"
run none "echo cp -r is fine in text" "$base"

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
