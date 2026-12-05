#!/usr/bin/env bash
# Test harness for ~/.claude/hooks/guard_push_collision.sh.
# Real repos: a bare remote, a work clone and a peer clone that pushes
# conflicting changes. Nothing here pushes anything: the hook only fetches and
# runs merge-tree, and each case just feeds it a payload.
set -uo pipefail

HOOK="$(cd "$(dirname "$0")/.." && pwd)/guard_push_collision.sh"
pass=0
fail=0
SECTION=""
section() { SECTION=$1; echo "$1"; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_SYSTEM=/dev/null
git config --global user.name Test
git config --global user.email t@example.com
git config --global init.defaultBranch dev

check() { # expect label got
  if [ "$1" = "$3" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL [%s] (%s) expected=%s got=%s\n' "$2" "$SECTION" "$1" "$3"
  fi
}

decision() { # payload -> none|ask|deny|BAD
  local out
  out=$(printf '%s' "$1" | bash "$HOOK" 2>/dev/null) || { echo BAD; return; }
  [ -z "$out" ] && { echo none; return; }
  jq -r '.hookSpecificOutput.permissionDecision // "BAD"' <<<"$out" 2>/dev/null || echo BAD
}

payload() { jq -nc --arg c "$1" --arg d "$2" '{tool_input:{command:$c},cwd:$d}'; }

run() { # expect command cwd
  check "$1" "$2" "$(decision "$(payload "$2" "$3")")"
}

reason() { printf '%s' "$(payload "$1" "$2")" | bash "$HOOK" 2>/dev/null | jq -r '.hookSpecificOutput.permissionDecisionReason // ""'; }

expect_reason() { # command cwd needle...
  local cmd=$1 dir=$2 r n
  shift 2
  r=$(reason "$cmd" "$dir")
  for n in "$@"; do
    if [[ $r == *"$n"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL [reason %s] missing "%s": %s\n' "$cmd" "$n" "$r"; fi
  done
}

g() { git -C "$1" "${@:2}" >/dev/null 2>&1; }

commit_file() { # repo file content message
  printf '%s\n' "$3" >"$1/$2"
  g "$1" add "$2"
  g "$1" commit -m "$4"
}

# ---- fixtures ---------------------------------------------------------------
BARE=$T/remote.git
git init -q --bare "$BARE"
SEED=$T/seed
git init -q "$SEED"
printf 'a1\na2\na3\n' >"$SEED/app.txt"
printf 'o1\no2\no3\n' >"$SEED/other.txt"
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do printf 'x\n' >"$SEED/f$i.txt"; done
g "$SEED" add -A
g "$SEED" commit -m "chore(core): seed"
g "$SEED" remote add origin "$BARE"
g "$SEED" push origin dev
g "$SEED" push origin dev:main
git --git-dir="$BARE" symbolic-ref HEAD refs/heads/dev

WORK=$T/work
PEER=$T/peer
git clone -q "$BARE" "$WORK"
git clone -q "$BARE" "$PEER"

# Local branches, all cut from the current (soon stale) origin/dev.
g "$WORK" checkout -q -b feature/clean origin/dev
commit_file "$WORK" other.txt $'o1\nmine\no3' "fix(ui): edit other"
g "$WORK" checkout -q -b feature/conflict origin/dev
commit_file "$WORK" app.txt $'a1\nmine\na3' "fix(ui): edit app"
g "$WORK" checkout -q -b feature/many origin/dev
printf 'a1\nmine\na3\n' >"$WORK/app.txt"
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do printf 'mine\n' >"$WORK/f$i.txt"; done
g "$WORK" add -A
g "$WORK" commit -m "fix(ui): edit many"
g "$WORK" checkout -q -b feature/div origin/dev
commit_file "$WORK" other.txt $'o1\nmine-div\no3' "fix(ui): edit other locally"
g "$WORK" checkout -q --orphan feature/orphan
g "$WORK" rm -rfq .
commit_file "$WORK" unrelated.txt 'alone' "chore(core): unrelated root"
g "$WORK" checkout -q feature/clean

# The peer publishes conflicting work: on dev, and on a branch named like ours.
g "$PEER" checkout -q -b feature/div origin/dev
commit_file "$PEER" other.txt $'o1\ntheirs-div\no3' "fix(ui): peer edits other"
g "$PEER" push origin feature/div
g "$PEER" checkout -q dev
printf 'a1\ntheirs\na3\n' >"$PEER/app.txt"
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do printf 'theirs\n' >"$PEER/f$i.txt"; done
g "$PEER" add -A
g "$PEER" commit -m "fix(ui): peer edits dev"
g "$PEER" push origin dev

on() { g "$WORK" checkout -q "$1"; }
# The commit dev pointed at before the peer pushed: branches cut from it conflict.
OLD_DEV=$(git -C "$WORK" rev-parse feature/clean~1)

section "== pass: a branch that merges cleanly =="
on feature/clean
run none 'git push origin feature/clean' "$WORK"
run none 'git push -u origin HEAD' "$WORK"
run none 'git push origin HEAD' "$WORK"
run none 'git push origin feature/clean:feature/clean' "$WORK"
run none 'git push origin HEAD:refs/heads/feature/clean' "$WORK"
run none 'git push origin +feature/clean' "$WORK"
run none 'git push --force-with-lease origin feature/clean' "$WORK"
run none 'git push origin feature/clean 2>&1 | tail -3' "$WORK"
run none 'git -C '"$WORK"' push origin feature/clean' /tmp
run none 'cd '"$WORK"' && git push origin feature/clean' /tmp
run none 'bash -c "git push origin feature/clean"' "$WORK"
run none 'git status && git push origin feature/clean' "$WORK"
run none 'git -c core.pager=cat push origin feature/clean' "$WORK"
run none 'git push origin feature/clean:feature/renamed' "$WORK"

section "== deny: real conflict against the base (origin/dev) =="
on feature/conflict
run deny 'git push origin feature/conflict' "$WORK"
run deny 'git push -u origin HEAD' "$WORK"
run deny 'git push origin HEAD' "$WORK"
run deny 'git push origin feature/conflict:feature/conflict' "$WORK"
run deny 'git push origin HEAD:refs/heads/feature/conflict' "$WORK"
run deny 'git push origin HEAD:feature/other-name' "$WORK"
run deny 'git push --force origin feature/conflict' "$WORK"
run deny 'git push --force-with-lease origin +feature/conflict' "$WORK"
run deny 'git push origin feature/conflict 2>&1 | tail -3' "$WORK"
run deny 'git -C '"$WORK"' push origin feature/conflict' /tmp
run deny 'cd '"$WORK"' && git push origin feature/conflict' /tmp
run deny 'pushd '"$WORK"' && git push origin feature/conflict' /tmp
run deny '(cd '"$WORK"' && git push origin feature/conflict)' /tmp
run deny 'bash -c "git push origin feature/conflict"' "$WORK"
run deny "bash -c 'cd $WORK && git push origin feature/conflict'" /tmp
run deny 'git status && git push origin feature/conflict' "$WORK"
run deny 'git push origin feature/clean && git push origin feature/conflict' "$WORK"
run deny 'git -c core.pager=cat push origin feature/conflict' "$WORK"
run deny '/usr/bin/git push origin feature/conflict' "$WORK"
run deny 'git push origin feature/conflict' "$WORK/.git/.."
# Pushing a branch other than the checked-out one judges that branch.
on feature/clean
run deny 'git push origin feature/conflict' "$WORK"
run none 'git push origin feature/clean' "$WORK"
on feature/conflict

section "== deny: the reason names the files, the branch and the base =="
expect_reason 'git push origin feature/conflict' "$WORK" 'app.txt' 'origin/dev' "feature/conflict" '1 conflicting file(s)' 'Rebase or merge'
expect_reason 'git push origin feature/many' "$WORK" 'app.txt' 'f01.txt' 'and 3 more' '13 conflicting file(s)'

section "== deny: upstream configured, no arguments =="
git -C "$WORK" config branch.feature/conflict.remote origin
git -C "$WORK" config branch.feature/conflict.merge refs/heads/feature/conflict
run deny 'git push' "$WORK"
run deny 'git push origin' "$WORK"
on feature/clean
git -C "$WORK" config branch.feature/clean.remote origin
git -C "$WORK" config branch.feature/clean.merge refs/heads/feature/clean
run none 'git push' "$WORK"
run none 'git push origin' "$WORK"

section "== a bare push follows push.default =="
# feature/many tracks origin/dev (it was cut from it). simple/current push to the
# same name; upstream would push into dev itself. Both collide here, but the
# named destination differs.
on feature/many
expect_reason 'git push' "$WORK" "to origin/feature/many"
git -C "$WORK" config push.default upstream
expect_reason 'git push' "$WORK" "to origin/dev"
git -C "$WORK" config push.default current
expect_reason 'git push' "$WORK" "to origin/feature/many"
git -C "$WORK" config --unset push.default

section "== deny: the remote branch being pushed to has diverged =="
on feature/div
run deny 'git push origin feature/div' "$WORK"
expect_reason 'git push origin feature/div' "$WORK" 'other.txt' 'origin/feature/div'
run deny 'git push --force origin feature/div' "$WORK"

section "== a push by URL is matched to the configured remote =="
on feature/conflict
run deny "git push $BARE feature/conflict" "$WORK"
run deny "git push $BARE HEAD" "$WORK"
git -C "$WORK" remote add mirror "file://$BARE"
run deny "git push file://$BARE feature/conflict" "$WORK"
on feature/clean
run none "git push $BARE feature/clean" "$WORK"
run none "git push file://$BARE HEAD" "$WORK"
git -C "$WORK" remote remove mirror

section "== ask: the remote is unreachable or unknown =="
CL2=$T/work2
git clone -q "$BARE" "$CL2"
g "$CL2" checkout -q -b feature/y origin/dev
git -C "$CL2" remote set-url origin "$T/does-not-exist.git"
run ask 'git push origin feature/y' "$CL2"
run ask 'git push -u origin HEAD' "$CL2"
run ask 'git push --force origin feature/y' "$CL2"
expect_reason 'git push origin feature/y' "$CL2" 'git fetch --all --prune failed' 'cannot be checked for collisions'
run ask 'git push nope feature/clean' "$WORK"
run ask 'git push https://example.invalid/o/r.git HEAD' "$WORK"
run ask 'git push git@example.invalid:o/r.git HEAD' "$WORK"

section "== ask: the destination cannot be determined =="
# Cut from a local branch, so it has no upstream (unlike branches cut from origin/dev).
g "$WORK" checkout -q -b feature/noup feature/clean
run ask 'git push' "$WORK"
g "$WORK" checkout -q --detach feature/clean
run ask 'git push' "$WORK"
run ask 'git push origin' "$WORK"
run ask 'git push origin HEAD' "$WORK"
run none 'git push origin HEAD:feature/clean' "$WORK"
run ask 'git push origin refs/heads/*:refs/heads/*' "$WORK"
run ask 'git push origin feature/does-not-exist' "$WORK"
on feature/clean
run ask 'cd "$WORKTREE" && git push origin feature/clean' /tmp
run ask 'git -C "$WORKTREE" push origin feature/clean' /tmp
run ask 'GIT_DIR=/x git push origin x' /tmp
run ask "git push origin 'unbalanced" "$WORK"

section "== ask: merge-tree itself fails (unrelated histories) =="
run ask 'git push origin feature/orphan' "$WORK"
expect_reason 'git push origin feature/orphan' "$WORK" 'git merge-tree against'

section "== ask: fetch takes too long =="
mkdir -p "$T/bin"
REAL_GIT=$(command -v git)
cat >"$T/bin/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do [ "\$a" = fetch ] && { sleep 5; exit 0; }; done
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$T/bin/git"
out=$(payload 'git push origin feature/clean' "$WORK" | PUSH_GUARD_FETCH_TIMEOUT=1 PATH="$T/bin:$PATH" bash "$HOOK" 2>/dev/null)
check ask 'slow fetch is cut off' "$(jq -r '.hookSpecificOutput.permissionDecision // "none"' <<<"$out")"
[[ $out == *"timed out after 1s"* ]] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL timeout reason: $out"; }

section "== pass: pushes with nothing to merge are not checked (no fetch, so an unreachable remote is fine) =="
run none 'git push origin --delete feature/y' "$CL2"
run none 'git push origin :feature/y' "$CL2"
run none 'git push -d origin feature/y' "$CL2"
run none 'git push --tags' "$CL2"
run none 'git push origin --tags' "$CL2"
run none 'git push --dry-run origin feature/y' "$CL2"
run none 'git push -n origin feature/y' "$CL2"
run none 'git push origin refs/tags/v1' "$CL2"
run none 'git push --all' "$CL2"
run none 'git push --mirror' "$CL2"

section "== -c options reach the fetch (url.insteadOf) =="
CL3=$T/work3
git clone -q "$BARE" "$CL3"
g "$CL3" checkout -q -b feature/z origin/dev
git -C "$CL3" remote set-url origin "git@example.invalid:remote.git"
run ask 'git push origin feature/z' "$CL3"
run none "git -c url.$T/.insteadOf=git@example.invalid: push origin feature/z" "$CL3"

section "== a linked worktree =="
on feature/clean
g "$WORK" worktree add -q -b feature/wt "$T/wt" "$OLD_DEV"
commit_file "$T/wt" app.txt $'a1\nwt\na3' "fix(ui): edit app in worktree"
run deny 'git push origin feature/wt' "$T/wt"
run deny "git -C $T/wt push origin HEAD" /tmp
run none 'git push origin feature/clean' "$WORK"

section "== a repo without dev: the base is the default branch =="
BARE2=$T/remote2.git
git init -q --bare -b main "$BARE2"
S2=$T/seed2
git init -q -b main "$S2"
printf 'a1\na2\na3\n' >"$S2/app.txt"
g "$S2" add -A
g "$S2" commit -m "chore(core): seed"
g "$S2" remote add origin "$BARE2"
g "$S2" push origin main
W2=$T/work-main
P2=$T/peer-main
git clone -q "$BARE2" "$W2"
git clone -q "$BARE2" "$P2"
g "$W2" checkout -q -b feature/m origin/main
commit_file "$W2" app.txt $'a1\nmine\na3' "fix(ui): mine"
commit_file "$P2" app.txt $'a1\ntheirs\na3' "fix(ui): theirs"
g "$P2" push origin main
run deny 'git push origin feature/m' "$W2"
expect_reason 'git push origin feature/m' "$W2" 'origin/main' 'app.txt'
g "$W2" checkout -q -b feature/m2 origin/main
run none 'git push origin feature/m2' "$W2"

section "== other commands and payloads =="
run none 'git status' "$WORK"
run none 'git pull' "$WORK"
run none 'git log --oneline origin/dev' "$WORK"
run none 'git remote -v' "$WORK"
run none 'ls' "$WORK"
run none 'echo git push origin feature/conflict' "$WORK"
run none 'gh pr create --title x --body "then git push origin feature/conflict"' "$WORK"
run none $'cat > notes.md <<\'EOF\'\ngit push origin feature/conflict\nEOF' "$WORK"
run none 'git push origin feature/conflict' /tmp
check none 'empty stdin' "$(decision '')"
check none 'no command field' "$(decision '{"tool_input":{}}')"

section "== the hook leaves the repo as it found it =="
on feature/clean
before=$(git -C "$WORK" status --porcelain; git -C "$WORK" rev-parse HEAD; git -C "$WORK" branch --show-current)
decision "$(payload 'git push origin feature/conflict' "$WORK")" >/dev/null
after=$(git -C "$WORK" status --porcelain; git -C "$WORK" rev-parse HEAD; git -C "$WORK" branch --show-current)
check "$before" 'working tree, HEAD and branch unchanged' "$after"

section "== url normalisation (credentials, .git and ssh/https spelling) =="
eval "$(sed -n '/^norm_url() {/,/^}/p' "$HOOK")"
check '//github.com/o/r' 'https' "$(norm_url 'https://github.com/o/r.git')"
check '//github.com/o/r' 'https with token' "$(norm_url 'https://ghp_secret@github.com/o/r.git')"
check '//github.com/o/r' 'https with user:pass' "$(norm_url 'https://user:pw@github.com/o/r')"
check '//github.com/o/r' 'scp-like ssh' "$(norm_url 'git@github.com:o/r.git')"
check '//github.com/o/r' 'ssh url' "$(norm_url 'ssh://git@github.com/o/r.git')"
check '//github.com/o/r' 'trailing slash and case' "$(norm_url 'HTTPS://GitHub.com/O/R/')"
check '/srv/git/r' 'local path' "$(norm_url '/srv/git/r.git')"

section "== the failure reason never leaks credentials =="
CL4=$T/work4
git clone -q "$BARE" "$CL4"
g "$CL4" checkout -q -b feature/q origin/dev
git -C "$CL4" remote set-url origin "https://ghp_TOPSECRET@127.0.0.1:1/o/r.git"
r=$(reason 'git push origin feature/q' "$CL4")
if [[ $r == *"fetch --all --prune failed"* && $r != *"TOPSECRET"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL credentials leaked or wrong reason: $r"; fi

printf '\npush collision: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
