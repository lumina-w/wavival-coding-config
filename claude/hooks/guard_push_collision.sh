#!/usr/bin/env bash
# PreToolUse/Bash guard: before a `git push`, fetch and check that the branch
# being pushed does not collide with what is already on the remote. It replaces
# the manual "check for collisions before every push" step of CLAUDE.md.
#
# For each push (chained, `bash -c`, `-C`, `cd` and quoting all covered by
# lib/invocations.py) it runs, in the directory the push runs in:
#   git fetch --all --prune
#   git merge-tree --write-tree --name-only <target> <pushed ref>
# against two targets, when they exist:
#   - the remote branch being pushed to (a diverged remote branch), and
#   - the integration base: <remote>/dev, else the remote's default branch.
# CONFLICT in either is a deny that lists the conflicting files.
#
# The destination comes from the command: `src:dst` refspecs, a bare branch
# name, or the current branch and its upstream when the push names nothing.
# A push to a URL is matched to the configured remote that has the same URL
# (credentials, `.git` and ssh/https spelling ignored). The `-c key=value`
# options of the push are passed to fetch, so `-c url.<x>.insteadOf=<y>` works.
#
# Ask, never a silent pass, when: the fetch fails (no network, unreachable
# remote, unknown remote), there is no upstream and no destination is named,
# the destination cannot be mapped to a remote, the pushed ref cannot be
# resolved, the directory cannot be resolved statically, or merge-tree itself
# fails (for example unrelated histories).
#
# Not checked, because there is nothing to merge: --delete and `:dst` pushes,
# --tags without a branch, --dry-run, tag and non-branch refs. --all and
# --mirror are denied by guard_branch_scoped_git.sh.
#
# Independent from the other guards. Any deny wins over ask. No escape hatch.
set -uo pipefail
export LC_ALL=C GIT_TERMINAL_PROMPT=0

# shellcheck source=lib/hook_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook_common.sh"

FETCH_TIMEOUT=${PUSH_GUARD_FETCH_TIMEOUT:-40}
MAX_FILES=10

hook_read_input
[ -z "$cmd" ] && exit 0
[[ $cmd == *git* && $cmd == *push* ]] || exit 0

if ! json=$(hook_calls) || [ "$(jq -r '.ok' <<<"$json" 2>/dev/null)" != true ]; then
  hook_decide ask "Could not parse this command (python3 missing, or unbalanced quotes) and it mentions a git push. Run the collision check by hand: git fetch --all --prune, then git merge-tree --write-tree <base> HEAD."
  exit 0
fi

asks=()
declare -A fetch_rc=() fetch_err=()
DIR=""
GOPTS=()

git_() { git "${GOPTS[@]}" -C "$DIR" "$@"; }

# Credentials and .git / ssh / https spelling stripped, for comparing URLs.
norm_url() {
  local u=${1%/}
  u=${u%.git}
  u=$(printf '%s' "$u" | sed -E 's#^[a-zA-Z+.-]+://([^@/]+@)?#//#; s#^[^@/:]+@([^:/]+):#//\1/#')
  printf '%s' "${u,,}"
}

# Name of the configured remote that $1 (a name or a URL) refers to.
resolve_remote() {
  local arg=$1 name
  if git_ remote get-url "$arg" >/dev/null 2>&1 && git_ remote | grep -qxF -- "$arg"; then
    printf '%s' "$arg"
    return 0
  fi
  while IFS= read -r name; do
    if [ "$(norm_url "$(git_ remote get-url "$name" 2>/dev/null)")" = "$(norm_url "$arg")" ]; then
      printf '%s' "$name"
      return 0
    fi
  done < <(git_ remote 2>/dev/null)
  return 1
}

redact() { sed -E 's#://[^/@[:space:]]+@#://***@#g'; }

ensure_fetched() { # 0 when the repo of $DIR is fetched (once per repo)
  local key err
  key=$(git_ rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || key=$DIR
  if [ -z "${fetch_rc[$key]+x}" ]; then
    err=$(timeout "$FETCH_TIMEOUT" git "${GOPTS[@]}" -C "$DIR" fetch --all --prune --quiet 2>&1 >/dev/null)
    fetch_rc[$key]=$?
    if [ "${fetch_rc[$key]}" -eq 124 ]; then
      fetch_err[$key]="timed out after ${FETCH_TIMEOUT}s"
    else
      fetch_err[$key]=$(printf '%s\n' "$err" | grep -v '^[[:space:]]*$' | tail -1 | redact | cut -c1-160)
    fi
  fi
  if [ "${fetch_rc[$key]}" -ne 0 ]; then
    asks+=("git fetch --all --prune failed in $DIR (${fetch_err[$key]:-no error output}), so the push cannot be checked for collisions")
    return 1
  fi
  return 0
}

# The remote branch the push lands on, and the base the work is meant for.
targets_for() { # remote dst
  local remote=$1 dst=$2 base='' head b
  if git_ show-ref --verify --quiet "refs/remotes/$remote/$dst"; then
    printf '%s\n' "$remote/$dst"
  fi
  if git_ show-ref --verify --quiet "refs/remotes/$remote/dev"; then
    base=$remote/dev
  elif head=$(git_ symbolic-ref -q "refs/remotes/$remote/HEAD" 2>/dev/null); then
    base=${head#refs/remotes/}
  else
    for b in main master; do
      if git_ show-ref --verify --quiet "refs/remotes/$remote/$b"; then
        base=$remote/$b
        break
      fi
    done
  fi
  [ -n "$base" ] && [ "$base" != "$remote/$dst" ] && printf '%s\n' "$base"
  return 0
}

check_pair() { # remote src dst
  local remote=$1 src=$2 dst=$3 sha target out rc files count list errfile merge_err
  sha=$(git_ rev-parse --verify -q "$src^{commit}" 2>/dev/null) || {
    asks+=("cannot resolve '$src' to a commit in $DIR, so the push cannot be checked for collisions")
    return 0
  }
  ensure_fetched || return 0
  while IFS= read -r target; do
    [ -z "$target" ] && continue
    errfile=$(mktemp)
    out=$(git_ merge-tree --write-tree --name-only "$target" "$sha" 2>"$errfile")
    rc=$?
    merge_err=$(head -1 "$errfile")
    rm -f "$errfile"
    case $rc in
      0) ;;
      1)
        files=$(printf '%s\n' "$out" | sed -n '2,/^$/p' | sed '/^$/d')
        count=$(printf '%s' "$files" | grep -c .)
        if [ "$count" -gt 0 ]; then
          list=$(printf '%s\n' "$files" | head -n "$MAX_FILES" | paste -sd ',' | sed 's/,/, /g')
          [ "$count" -gt "$MAX_FILES" ] && list="$list (and $((count - MAX_FILES)) more)"
          list="$count conflicting file(s): $list"
        else
          list=$(printf '%s\n' "$out" | grep -m3 '^CONFLICT' | paste -sd ';')
        fi
        hook_decide deny "Push of '$src' to $remote/$dst collides with $target: $list. Rebase or merge $target into your branch, resolve the conflicts, then push again (git merge-tree --write-tree $target $src)."
        exit 0
        ;;
      *)
        asks+=("git merge-tree against $target failed in $DIR ($(printf '%s' "${merge_err:-$(printf '%s' "$out" | head -1)}" | redact | cut -c1-120)), so the push cannot be checked for collisions")
        ;;
    esac
  done < <(targets_for "$remote" "$dst")
}

process_push() { # $1 = call JSON
  local call=$1 branch remote remote_arg upstream_ref dst src rs pairs=() spec_count
  DIR=$(jq -r '.dir // ""' <<<"$call")
  if [ -z "$DIR" ]; then
    asks+=("a git push runs in a directory that cannot be resolved statically, so it cannot be checked for collisions")
    return 0
  fi
  mapfile -t GOPTS < <(jq -r '.gopts[]?' <<<"$call")
  git_ rev-parse --git-dir >/dev/null 2>&1 || return 0

  [ "$(jq -r '.delete' <<<"$call")" = true ] && return 0
  [ "$(jq -r '.dry' <<<"$call")" = true ] && return 0
  [ "$(jq -r '.all_refs' <<<"$call")" = true ] && return 0

  mapfile -t specs < <(jq -r '.refspecs[]?' <<<"$call")
  spec_count=${#specs[@]}
  [ "$(jq -r '.tags' <<<"$call")" = true ] && [ "$spec_count" -eq 0 ] && return 0

  branch=$(git_ symbolic-ref --short -q HEAD 2>/dev/null || true)
  remote_arg=$(jq -r '.remote // ""' <<<"$call")

  if [ -z "$remote_arg" ]; then
    if [ -z "$branch" ]; then
      asks+=("git push names no remote and HEAD is detached in $DIR, so the destination cannot be determined")
      return 0
    fi
    remote=$(git_ config --get "branch.$branch.pushRemote" 2>/dev/null || git_ config --get remote.pushDefault 2>/dev/null || git_ config --get "branch.$branch.remote" 2>/dev/null || true)
    if [ -z "$remote" ]; then
      asks+=("git push names no remote and branch '$branch' has no upstream in $DIR, so the destination cannot be determined")
      return 0
    fi
    # With push.default=upstream the branch lands on its upstream name; with
    # simple, current or unset (the default) it lands on the same name.
    case $(git_ config --get push.default 2>/dev/null || true) in
      upstream | tracking) upstream_ref=$(git_ config --get "branch.$branch.merge" 2>/dev/null || true) ;;
      *) upstream_ref="" ;;
    esac
  else
    remote=$(resolve_remote "$remote_arg") || {
      asks+=("git push destination '$(printf '%s' "$remote_arg" | redact)' is neither a configured remote nor the URL of one in $DIR, so it cannot be checked for collisions")
      return 0
    }
    upstream_ref=""
  fi

  if [ "$spec_count" -eq 0 ]; then
    if [ -z "$branch" ]; then
      asks+=("git push names no branch and HEAD is detached in $DIR, so the destination cannot be determined")
      return 0
    fi
    dst=${upstream_ref#refs/heads/}
    [ -z "$dst" ] && dst=$branch
    pairs+=("$branch"$'\t'"$dst")
  else
    for rs in "${specs[@]}"; do
      rs=${rs#+}
      if [[ $rs == *[\*\?\[]* ]]; then
        asks+=("git push refspec '$rs' is a pattern, so its destination cannot be determined")
        continue
      fi
      if [[ $rs == *:* ]]; then
        src=${rs%%:*}
        dst=${rs#*:}
      else
        src=$rs
        dst=$rs
      fi
      [ -z "$src" ] && continue
      [ -z "$dst" ] && dst=$src
      case $dst in
        refs/heads/*) dst=${dst#refs/heads/} ;;
        refs/*) continue ;;
        HEAD)
          if [ -z "$branch" ]; then
            asks+=("git push HEAD:HEAD with a detached HEAD in $DIR: the destination cannot be determined")
            continue
          fi
          dst=$branch
          ;;
      esac
      pairs+=("$src"$'\t'"$dst")
    done
  fi

  local pair
  for pair in "${pairs[@]}"; do
    check_pair "$remote" "${pair%%$'\t'*}" "${pair#*$'\t'}"
  done
}

while IFS= read -r call; do
  process_push "$call"
done < <(jq -c '.calls[] | select(.tool == "git" and .sub == "push")' <<<"$json")

if [ "${#asks[@]}" -gt 0 ]; then
  hook_decide ask "${asks[0]}. Verify by hand before pushing: git fetch --all --prune, then git merge-tree --write-tree <base> HEAD."
fi
exit 0
