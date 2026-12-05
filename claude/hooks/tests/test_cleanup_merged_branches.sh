#!/usr/bin/env bash
# Test harness for ~/.claude/hooks/cleanup_merged_branches.py.
# Real repos under a temp HOME: a bare remote with dev, a work clone with linked
# worktrees, and a fake `gh` on PATH that reports merged PRs from $T/prs.json.
set -uo pipefail

HOOK="$(cd "$(dirname "$0")/.." && pwd)/cleanup_merged_branches.py"
pass=0
fail=0

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_SYSTEM=/dev/null
mkdir -p "$HOME" "$T/bin"
git config --global user.name Test
git config --global user.email t@example.com
git config --global init.defaultBranch dev
git config --global core.hooksPath /dev/null

cat >"$T/bin/gh" <<EOF
#!/usr/bin/env bash
cat "$T/prs.json" 2>/dev/null || echo '[]'
EOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

check() { # label condition...
  local label=$1
  shift
  if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $label"; fi
}
not() { ! "$@"; }
has_branch() { git -C "$1" show-ref --verify --quiet "refs/heads/$2"; }
has_remote_branch() { git -C "$T/remote.git" show-ref --verify --quiet "refs/heads/$1"; }
g() { git -C "$1" "${@:2}" >/dev/null 2>&1; }

commit_file() { # repo file content message
  printf '%s\n' "$3" >"$1/$2"
  g "$1" add "$2"
  g "$1" commit -m "$4"
}

new_repo() { # dir
  rm -rf "$T/remote.git" "$1" "$T/prs.json"
  git init -q --bare "$T/remote.git"
  git clone -q "$T/remote.git" "$1" 2>/dev/null
  commit_file "$1" README.md base "initial"
  g "$1" push -u origin dev
}

# Branch with one commit, pushed, squash-merged into dev, remote branch deleted.
squash_merged_branch() { # repo branch
  g "$1" switch -c "$2" dev
  commit_file "$1" "${2//\//-}.txt" "$2" "work on $2"
  g "$1" push -u origin "$2"
  g "$1" switch dev
  g "$1" merge --squash "$2"
  g "$1" commit -m "squash $2"
  g "$1" push origin dev
  g "$1" push origin --delete "$2"
}

hook() { # event cwd
  jq -nc --arg e "$1" --arg c "$2" '{hook_event_name:$e,cwd:$c}' | python3 "$HOOK" --hook
}

manual() { python3 "$HOOK" --force "$@" >/dev/null; }

R="$HOME/Projects/app/repo"

echo "squash-merged branch in a linked worktree is removed"
new_repo "$R"
squash_merged_branch "$R" feature/done
g "$R" worktree add "$R-done" feature/done
manual "$R"
check "worktree removed" not test -d "$R-done"
check "branch deleted" not has_branch "$R" feature/done

echo "new branch without upstream is kept"
new_repo "$R"
g "$R" branch feature/fresh dev
manual "$R"
check "fresh branch kept" has_branch "$R" feature/fresh

echo "gone upstream with unmerged changes is kept"
new_repo "$R"
g "$R" switch -c feature/lost dev
commit_file "$R" lost.txt lost "unmerged work"
g "$R" push -u origin feature/lost
g "$R" push origin --delete feature/lost
g "$R" switch dev
manual "$R"
check "unmerged branch kept" has_branch "$R" feature/lost

echo "dirty worktree is kept"
new_repo "$R"
squash_merged_branch "$R" feature/dirty
g "$R" worktree add "$R-dirty" feature/dirty
echo scratch >"$R-dirty/untracked.txt"
manual "$R"
check "dirty worktree kept" test -d "$R-dirty"
check "dirty branch kept" has_branch "$R" feature/dirty

echo "worktree holding the session cwd is kept"
new_repo "$R"
squash_merged_branch "$R" feature/here
g "$R" worktree add "$R-here" feature/here
manual "$R-here"
check "session worktree kept" test -d "$R-here"

echo "main worktree on a merged branch switches to dev"
new_repo "$R"
squash_merged_branch "$R" feature/main
g "$R" switch feature/main
manual "$R"
check "main worktree on dev" test "$(git -C "$R" branch --show-current)" = dev
check "main branch deleted" not has_branch "$R" feature/main

echo "merged PR deletes local and remote branch"
new_repo "$R"
g "$R" switch -c feature/pr dev
commit_file "$R" pr.txt pr "pr work"
g "$R" push -u origin feature/pr
g "$R" switch dev
jq -nc --arg o "$(git -C "$R" rev-parse feature/pr)" '[{headRefName:"feature/pr",headRefOid:$o,isCrossRepository:false}]' >"$T/prs.json"
manual "$R"
check "pr branch deleted" not has_branch "$R" feature/pr
check "pr remote branch deleted" not has_remote_branch feature/pr

echo "commits after the PR merge are kept"
new_repo "$R"
g "$R" switch -c feature/more dev
commit_file "$R" more.txt one "first"
g "$R" push -u origin feature/more
jq -nc --arg o "$(git -C "$R" rev-parse feature/more)" '[{headRefName:"feature/more",headRefOid:$o,isCrossRepository:false}]' >"$T/prs.json"
commit_file "$R" more.txt two "after merge"
g "$R" switch dev
manual "$R"
check "ahead branch kept" has_branch "$R" feature/more
check "ahead remote kept" has_remote_branch feature/more

echo "protected branches are never deleted"
new_repo "$R"
g "$R" branch stg dev
g "$R" push -u origin stg
jq -nc --arg o "$(git -C "$R" rev-parse stg)" '[{headRefName:"stg",headRefOid:$o,isCrossRepository:false}]' >"$T/prs.json"
manual "$R"
check "stg kept" has_branch "$R" stg

echo "folder of repos is scanned"
new_repo "$R"
squash_merged_branch "$R" feature/scan
manual "$HOME/Projects/app"
check "nested repo cleaned" not has_branch "$R" feature/scan

echo "hook throttles to 12 hours, PostToolUse ignores the throttle"
new_repo "$R"
hook SessionStart "$R" >/dev/null
squash_merged_branch "$R" feature/later
hook UserPromptSubmit "$R" >/dev/null
check "throttled run skipped" has_branch "$R" feature/later
out=$(hook PostToolUse "$R")
check "forced run cleaned" not has_branch "$R" feature/later
check "hook output is json" jq -e '.hookSpecificOutput.hookEventName == "PostToolUse"' <<<"$out" >/dev/null

echo "disabled with CLAUDE_BRANCH_CLEANUP=0"
new_repo "$R"
squash_merged_branch "$R" feature/off
CLAUDE_BRANCH_CLEANUP=0 manual "$R"
check "disabled run kept branch" has_branch "$R" feature/off

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
