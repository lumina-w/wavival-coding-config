#!/usr/bin/env bash
# Test harness for update_config.sh: a throwaway origin and clone, with the
# hook copied into the clone as it is in the real repo (claude/hooks/).
set -uo pipefail

SRC="$(cd "$(dirname "$0")/.." && pwd)/update_config.sh"
pass=0
fail=0

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_SYSTEM=/dev/null
git config --global user.name Test
git config --global user.email t@example.com
git config --global init.defaultBranch main

git init -q --bare "$T/origin.git"
git clone -q "$T/origin.git" "$T/seed" 2>/dev/null
mkdir -p "$T/seed/claude/hooks"
cp "$SRC" "$T/seed/claude/hooks/update_config.sh"
echo one >"$T/seed/file"
git -C "$T/seed" add -A
git -C "$T/seed" commit -q -m "chore(config): seed"
git -C "$T/seed" push -q origin main
git clone -q "$T/origin.git" "$T/clone"
HOOK="$T/clone/claude/hooks/update_config.sh"

advance() { # push a new commit to origin
  echo "$1" >>"$T/seed/file"
  git -C "$T/seed" commit -q -am "chore(config): $1"
  git -C "$T/seed" push -q origin main
}
head_of() { git -C "$1" rev-parse HEAD; }
check() { # name expected actual
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected $2, got $3)"; fi
}

advance two
out=$(bash "$HOOK")
check "fast-forwards a clean clone on main" "$(head_of "$T/seed")" "$(head_of "$T/clone")"
check "reports the update" 1 "$(grep -c 'updated' <<<"$out")"

advance three
bash "$HOOK" >/dev/null
check "throttled within 12 hours" 0 "$([ "$(head_of "$T/seed")" = "$(head_of "$T/clone")" ] && echo 1 || echo 0)"

bash "$HOOK" --force >/dev/null
check "--force ignores the throttle" "$(head_of "$T/seed")" "$(head_of "$T/clone")"

advance four
echo local >>"$T/clone/file"
err=$(bash "$HOOK" --force 2>&1 >/dev/null)
check "dirty clone is left alone" 0 "$([ "$(head_of "$T/seed")" = "$(head_of "$T/clone")" ] && echo 1 || echo 0)"
check "dirty clone is reported" 1 "$(grep -c 'uncommitted' <<<"$err")"
git -C "$T/clone" checkout -q -- file

git -C "$T/clone" switch -q -c feature/work
err=$(bash "$HOOK" --force 2>&1 >/dev/null)
check "work branch is left alone" 1 "$(grep -c "on 'feature/work'" <<<"$err")"
git -C "$T/clone" switch -q main

CLAUDE_CONFIG_UPDATE=0 bash "$HOOK" --force >/dev/null
check "CLAUDE_CONFIG_UPDATE=0 disables it" 0 "$([ "$(head_of "$T/seed")" = "$(head_of "$T/clone")" ] && echo 1 || echo 0)"

bash "$HOOK" --force >/dev/null
rc=$?
check "exit status is 0" 0 "$rc"
check "updates once back on main" "$(head_of "$T/seed")" "$(head_of "$T/clone")"

echo "update config: $pass passed, $fail failed"
[ "$fail" = 0 ]
