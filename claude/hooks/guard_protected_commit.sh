#!/usr/bin/env bash
# PreToolUse/Bash guard: `git commit` is denied outright while the branch it
# would land on is main, master, stg or dev. Those branches only move through a
# PR or a merge, never through a direct commit.
#
# Independent from guard_branch_scoped_git.sh (which only asks about commits when
# other worktrees exist) and guard_merge_confirmation.sh. When several hooks
# fire on the same call, deny wins over ask, so they never conflict.
#
# Deny when the branch is known and protected. Ask when it cannot be determined
# (not a repo, detached HEAD, unborn branch, directory not resolvable
# statically): a silent pass is never the answer. There is deliberately no
# escape hatch: no env var, no flag, no cwd exemption. Registered without an
# `if` filter on purpose: the filter is best-effort, this script must always run
# and decide by itself.
set -uo pipefail

deny() {
  printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Direct commit to a protected branch (main/stg/dev) is not allowed. Create a feature branch from dev and open a PR."}}'
  exit 0
}

ask() {
  jq -nc --arg reason "$1" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "ask",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
}

input=$(cat)
if cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null); then
  parsed=1
  cwd=$(jq -r '.cwd // ""' <<<"$input" 2>/dev/null)
else
  # Unparseable payload: match against the raw text instead of skipping it.
  parsed=0
  cmd=$input
  cwd=""
fi
[ -z "$cmd" ] && exit 0
[ -z "$cwd" ] && cwd=$PWD

# Join line continuations first, then drop quotes and backslashes so
# `git "commit"` still matches. Newlines become `;` so multi-line scripts keep
# their command boundaries.
cmd=${cmd//\\$'\n'/ }
flat=$(printf '%s' "$cmd" | tr -d "\"'\\\\" | tr '\n' ';' | tr -s '[:space:]' ' ')

# Broad net, not anchored to the start of a command, so `&&`, `;`, `|`, `$(...)`
# and `bash -c "..."` are all covered. Global flags may sit between `git` and
# `commit`. The trailing delimiter keeps `commit-tree` and `commit-graph` out.
git_commit_re='(^|[^[:alnum:]_-])git([[:space:]]+-[^[:space:]]+([[:space:]]+[^[:space:]]+)?)*[[:space:]]+commit([[:space:];&|)]|$)'
[[ $flat =~ $git_commit_re ]] || exit 0

if [ "$parsed" -eq 0 ]; then
  ask "Could not parse the hook payload and the raw text mentions a git commit. Confirm this commit does not land on main, master, stg or dev."
fi

# Absolute path for $2 relative to $1, or failure when it cannot be known
# without running the shell (variables, globs, `cd -`, `~user`).
resolve() {
  local base=$1 p=$2
  case $p in
    '~' | '~/'*) p=$HOME${p#\~} ;;
    '~'* | - | '') return 1 ;;
  esac
  case $p in
    *'$'* | *'`'* | *'*'* | *'?'* | *'['*) return 1 ;;
  esac
  case $p in
    /*) ;;
    *)
      [ -n "$base" ] || return 1
      p=$base/$p
      ;;
  esac
  printf '%s' "$p"
}

# Walk the command left to right to find where each commit would land. The
# event cwd is only the starting point: `cd <dir> && git commit` and
# `git -C <dir> commit` land elsewhere, which is routine with sibling worktrees.
dirs=()
unresolved=0
dir=$cwd
segments=$(printf '%s' "$flat" | tr ';&|()`' '\n')
while IFS= read -r seg; do
  read -r -a t <<<"$seg"
  for ((i = 0; i < ${#t[@]}; i++)); do
    case ${t[i]} in
      GIT_DIR=* | GIT_WORK_TREE=*) unresolved=1 ;;
      cd | pushd) dir=$(resolve "$dir" "${t[i + 1]:-$HOME}") || dir="" ;;
      popd) dir="" ;;
      git | */git)
        gdir=$dir
        j=$((i + 1))
        while [[ ${t[j]:-} == -* ]]; do
          case ${t[j]} in
            -C)
              gdir=$(resolve "$gdir" "${t[j + 1]:-}") || gdir=""
              j=$((j + 2))
              ;;
            -c | --namespace | --config-env | --super-prefix) j=$((j + 2)) ;;
            --git-dir | --work-tree)
              gdir=""
              j=$((j + 2))
              ;;
            --git-dir=* | --work-tree=*)
              gdir=""
              j=$((j + 1))
              ;;
            *) j=$((j + 1)) ;;
          esac
        done
        if [[ ${t[j]:-} == commit ]]; then
          if [ -n "$gdir" ]; then dirs+=("$gdir"); else unresolved=1; fi
        fi
        ;;
    esac
  done
done <<<"$segments"

# The net above is broader than this parser. If they disagree, ask.
[ "${#dirs[@]}" -eq 0 ] && unresolved=1

# Any protected target denies, even when other targets are unknown or fine.
for d in "${dirs[@]}"; do
  branch=$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null) || branch=""
  case $branch in
    main | master | stg | dev) deny ;;
    '' | HEAD) unresolved=1 ;;
  esac
done

if [ "$unresolved" -eq 1 ]; then
  ask "Cannot determine which branch this git commit would land on (not a repo, detached HEAD, unborn branch, or a directory that cannot be resolved statically). Confirm it is not main, master, stg or dev."
fi

exit 0
