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

# The hook as restore.sh installs it: a copy in ~/.claude/hooks that finds the
# clone through ~/.claude/.wavival-coding-config, and runs restore.sh after a
# pull that touches claude/hooks.
printf '#!/usr/bin/env bash\ntouch "%s/restored"\n' "$T" >"$T/seed/restore.sh"
chmod +x "$T/seed/restore.sh"
git -C "$T/seed" add restore.sh
git -C "$T/seed" commit -q -m "chore(config): add restore stub"
git -C "$T/seed" push -q origin main
bash "$HOOK" --force >/dev/null
mkdir -p "$T/home/.claude/hooks"
cp "$HOOK" "$T/home/.claude/hooks/update_config.sh"
printf 'repo=%s\ncommit=x\n' "$T/clone" >"$T/home/.claude/.wavival-coding-config"
echo "# change" >>"$T/seed/claude/hooks/update_config.sh"
git -C "$T/seed" commit -q -am "chore(config): change a hook"
git -C "$T/seed" push -q origin main
out=$(bash "$T/home/.claude/hooks/update_config.sh" --force)
check "copied hook finds the clone through the marker" "$(head_of "$T/seed")" "$(head_of "$T/clone")"
check "hook change runs restore.sh" 1 "$([ -f "$T/restored" ] && echo 1 || echo 0)"
check "refresh is reported" 1 "$(grep -c 'refreshed' <<<"$out")"

rm -f "$T/restored"
advance five
bash "$T/home/.claude/hooks/update_config.sh" --force >/dev/null
check "change outside hooks does not run restore.sh" 0 "$([ -f "$T/restored" ] && echo 1 || echo 0)"

printf '#!/usr/bin/env bash\ntouch "%s/agents"\n' "$T" >"$T/seed/install-agent-instructions.sh"
chmod +x "$T/seed/install-agent-instructions.sh"
git -C "$T/seed" add install-agent-instructions.sh
git -C "$T/seed" commit -q -m "chore(config): add agent instructions stub"
git -C "$T/seed" push -q origin main
bash "$T/home/.claude/hooks/update_config.sh" --force >/dev/null
check "change outside CLAUDE.md does not refresh the agents" 0 "$([ -f "$T/agents" ] && echo 1 || echo 0)"
echo "# rule" >"$T/seed/claude/CLAUDE.md"
git -C "$T/seed" add claude/CLAUDE.md
git -C "$T/seed" commit -q -m "docs(config): change the instructions"
git -C "$T/seed" push -q origin main
out=$(bash "$T/home/.claude/hooks/update_config.sh" --force)
check "CLAUDE.md change refreshes the agents" 1 "$([ -f "$T/agents" ] && echo 1 || echo 0)"
check "agents refresh is reported" 1 "$(grep -c 'other agents refreshed' <<<"$out")"

rm -f "$T/home/.claude/.wavival-coding-config"
advance six
bash "$T/home/.claude/hooks/update_config.sh" --force >/dev/null
check "copy without a marker does nothing" 0 "$([ "$(head_of "$T/seed")" = "$(head_of "$T/clone")" ] && echo 1 || echo 0)"

echo "update config: $pass passed, $fail failed"
[ "$fail" = 0 ]
