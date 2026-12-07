#!/usr/bin/env bash
# Test harness for ~/.claude/hooks/guard_branch_name_format.sh.
set -uo pipefail

HOOK="$(cd "$(dirname "$0")/.." && pwd)/guard_branch_name_format.sh"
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

types=(feature fix chore refactor docs test security)

echo "== pass: valid names, every type, every creation form =="
for t in "${types[@]}"; do
  run none "git checkout -b $t/add-login-page"
  run none "git checkout -B $t/add-login-page"
  run none "git switch -c $t/add-login-page"
  run none "git switch -C $t/add-login-page"
  run none "git switch --create $t/add-login-page"
  run none "git branch $t/add-login-page"
  run none "git branch $t/add-login-page origin/dev"
  run none "git worktree add -b $t/add-login-page ../wt dev"  # allow-parent-path: test input, not a path of this repo
  run none "git worktree add -B $t/add-login-page ../wt dev"  # allow-parent-path: test input, not a path of this repo
done
run none 'git checkout -b fix/x'
run none 'git checkout -b fix/x1-y2-z3'
run none 'git checkout -b feature/2024-plan'
run none 'git checkout -b fix/jira-123-broken-login'
run none 'git checkout -b feature/x dev'
run none 'git checkout -b feature/x origin/dev'
run none 'git checkout -bfeature/glued'
run none 'git branch -m old feature/renamed'
run none 'git branch -m feature/renamed-current'
run none 'git branch -c old feature/copied'
run none 'git branch -f feature/x dev'
run none 'git branch --track feature/x origin/dev'

echo "== pass: matching is broad (chains, -C, cd, bash -c, quotes, subshells) =="
run none 'git -C ../x checkout -b feature/x'  # allow-parent-path: test input, not a path of this repo
run none 'cd ../x && git checkout -b feature/x'  # allow-parent-path: test input, not a path of this repo
run none 'git status && git fetch && git checkout -b feature/x dev'
run none 'git status; git switch -c fix/x'
run none 'bash -c "git checkout -b feature/x"'
run none "bash -c 'cd /tmp; git switch -c fix/x'"
run none 'git checkout -b "feature/quoted-name"'
run none "git checkout -b 'feature/quoted-name'"
run none '(cd wt && git checkout -b feature/x)'
run none 'git --no-pager -c user.name=a checkout -b feature/x'
run none '/usr/bin/git checkout -b feature/x'
run none $'git fetch\ngit checkout -b feature/x'
run none 'git checkout -b feature/x 2>&1 | tail -1'

echo "== pass: not a creation =="
run none 'git branch'
run none 'git branch -a'
run none 'git branch -r'
run none 'git branch -vv'
run none 'git branch --list "feat*"'
run none 'git branch --show-current'
run none 'git branch --contains HEAD'
run none 'git branch --merged dev'
run none 'git branch -d Old_Branch'
run none 'git branch -D Old_Branch'
run none 'git branch --delete Old_Branch'
run none 'git branch -u origin/dev'
run none 'git branch --set-upstream-to=origin/dev'
run none 'git checkout Bad_Name'
run none 'git checkout dev'
run none 'git checkout -- file.txt'
run none 'git checkout .'
run none 'git switch dev'
run none 'git switch -'
run none 'git worktree list'
run none 'git worktree add ../wt dev'  # allow-parent-path: test input, not a path of this repo
run none 'git worktree remove ../wt'  # allow-parent-path: test input, not a path of this repo
run none 'git status'
run none 'git commit -m "fix(ui): x"'
run none 'ls'
run none 'echo git checkout -b Bad_Name > /dev/null'
run none 'gh pr create --title "x" --body "run git checkout -b Bad_Name"'

echo "== pass: heredocs, comments and redirections that merely mention it =="
run none $'cat > README.md <<\'EOF\'\ngit checkout -b Bad_Name\nEOF\necho done'
run none $'cat <<EOF\ngit switch -c NoType\nEOF'
run none $'# git checkout -b Bad_Name\ngit status'

echo "== deny: invalid names =="
run deny 'git checkout -b Feature/x'
run deny 'git checkout -b feature/Add-Login'
run deny 'git checkout -b feature/add_login'
run deny 'git checkout -b add-login'
run deny 'git checkout -b feature'
run deny 'git checkout -b feature/'
run deny 'git checkout -b hotfix/add-login'
run deny 'git checkout -b feat/add-login'
run deny 'git checkout -b feature/add--login'
run deny 'git checkout -b feature/-add'
run deny 'git checkout -b feature/add-'
run deny 'git checkout -b feature/a/b'
run deny 'git checkout -b feature/add.login'
run deny 'git checkout -b "feature/add login"'
run deny 'git checkout -b FIX/x'
run deny 'git checkout -b fix/JIRA-123-broken-login'
run deny 'git checkout -b dev'
run deny 'git checkout -b main'
run deny 'git checkout -B Feature/x'
run deny 'git switch -c Feature/x'
run deny 'git switch -C feature/add_login'
run deny 'git switch --create feature/add_login'
run deny 'git switch --create=feature/add_login'
run deny 'git branch Feature/x'
run deny 'git branch feature/x_y origin/dev'
run deny 'git branch -m old Bad_Name'
run deny 'git branch -m Bad_Name'
run deny 'git branch -c old Bad_Name'
run deny 'git branch -f Bad_Name dev'
run deny 'git worktree add -b Feature/x ../wt dev'  # allow-parent-path: test input, not a path of this repo
run deny 'git worktree add -B feature/add_login ../wt dev'  # allow-parent-path: test input, not a path of this repo
run deny 'git checkout -bBad_Name'
run deny 'git -C ../x checkout -b Bad_Name'  # allow-parent-path: test input, not a path of this repo
run deny 'cd ../x && git checkout -b Bad_Name'  # allow-parent-path: test input, not a path of this repo
run deny 'git status && git checkout -b Bad_Name'
run deny 'git status; git switch -c Bad_Name'
run deny 'bash -c "git checkout -b Bad_Name"'
run deny "bash -c 'cd /tmp && git switch -c Bad_Name'"
run deny 'git checkout -b "Bad_Name"'
run deny '(cd wt && git checkout -b Bad_Name)'
run deny 'git --no-pager -c user.name=a checkout -b Bad_Name'
run deny '/usr/bin/git checkout -b Bad_Name'
run deny $'git fetch\ngit checkout -b Bad_Name'
run deny 'git checkout -b Bad_Name 2>&1 | tail -1'
run deny 'git checkout -b feature/ok && git checkout -b Bad_Name'
run deny 'git checkout -b Bad_Name origin/dev'

echo "== deny: reason names the cause and gives an example =="
reason() { printf '%s' "$(jq -nc --arg c "$1" '{tool_input:{command:$c},cwd:"/tmp"}')" | bash "$HOOK" | jq -r '.hookSpecificOutput.permissionDecisionReason'; }
expect_reason() { # command needle
  local r
  r=$(reason "$1")
  if [[ $r == *"$2"* && $r == *"feature/add-login-page"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL [reason %s] missing "%s": %s\n' "$1" "$2" "$r"; fi
}
expect_reason 'git checkout -b Feature/x' "type 'Feature' is not allowed"
expect_reason 'git checkout -b feature/Add' 'uppercase letters'
expect_reason 'git checkout -b feature/a_b' 'underscores'
expect_reason 'git checkout -b add-login' 'no type prefix'
expect_reason 'git checkout -b hotfix/x' "type 'hotfix' is not allowed"
expect_reason 'git checkout -b feature/a--b' 'a double hyphen'

echo "== ask: name cannot be read with certainty =="
run ask 'git checkout -b "$BRANCH"'
run ask 'git checkout -b $BRANCH'
run ask 'git checkout -b feature/$(date +%s)'
run ask 'git checkout -b "feature/$NAME"'
run ask 'git switch -c "$B"'
run ask 'git branch "$B"'
run ask 'git worktree add -b "$B" ../wt dev'  # allow-parent-path: test input, not a path of this repo
run ask 'git checkout -b feature/*'
run ask 'git checkout -b'
run ask 'git switch -c'
run ask 'git checkout -b `date`'
run ask 'echo "unbalanced && git checkout -b feature/x'
run ask 'git branch --unknown-flag feature/x'

echo "== deny wins over ask when both appear =="
run deny 'git checkout -b "$B" && git checkout -b Bad_Name'

echo "== payload edge cases =="
check none 'empty stdin' "$(decision '')"
check none 'no command field' "$(decision '{"tool_input":{}}')"
check none 'non-git tool input' "$(decision '{"tool_input":{"command":"ls -la"},"cwd":"/tmp"}')"
check deny 'raw fallback (unparseable payload)' "$(decision 'not json git checkout -b Bad_Name')"
check none 'no cwd field' "$(decision '{"tool_input":{"command":"git checkout -b feature/x"}}')"

echo "== exact output shape =="
out=$(printf '%s' '{"tool_input":{"command":"git checkout -b Bad_Name"},"cwd":"/tmp"}' | bash "$HOOK")
if jq -e '.hookSpecificOutput.hookEventName == "PreToolUse" and .hookSpecificOutput.permissionDecision == "deny"' <<<"$out" >/dev/null 2>&1; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL output shape: $out"; fi

printf '\nbranch name format: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
