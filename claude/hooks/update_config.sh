#!/usr/bin/env bash
# SessionStart hook: keep this machine's clone of wavival-coding-config on the
# latest main, so the CLAUDE.md, hooks and skills that ~/.claude links to pick
# up what the daily sync and other PRs merged.
#
# At most once every 12 hours (stamp in the clone's git dir). Only a fast
# forward of main, and only when the clone is on main with a clean working
# tree: a clone checked out on a work branch, or with local edits, is left
# alone. Never fails the session; problems go to stderr.
#
#   update_config.sh [--force]    --force ignores the 12-hour throttle
set -uo pipefail

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

[ "${CLAUDE_CONFIG_UPDATE:-1}" = "0" ] && exit 0

# The hooks directory is a symlink into the clone; resolve the clone from it.
hooks_dir="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
repo="${hooks_dir%/claude/hooks}"
git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || exit 0

stamp="$(git -C "$repo" rev-parse --absolute-git-dir)/claude-config-update.stamp"
if [ "$FORCE" = 0 ] && [ -f "$stamp" ]; then
  age=$(($(date +%s) - $(stat -c %Y "$stamp" 2>/dev/null || echo 0)))
  [ "$age" -lt 43200 ] && exit 0
fi
touch "$stamp" 2>/dev/null || true

branch="$(git -C "$repo" symbolic-ref --short -q HEAD || echo "")"
if [ "$branch" != "main" ]; then
  echo "wavival-coding-config: not updated, the clone is on '${branch:-detached HEAD}', not main" >&2
  exit 0
fi
if [ -n "$(git -C "$repo" status --porcelain --untracked-files=no)" ]; then
  echo "wavival-coding-config: not updated, the clone has uncommitted changes" >&2
  exit 0
fi

before="$(git -C "$repo" rev-parse HEAD)"
if ! timeout 30 git -C "$repo" pull -q --ff-only origin main 2>/dev/null; then
  echo "wavival-coding-config: git pull --ff-only failed" >&2
  exit 0
fi
after="$(git -C "$repo" rev-parse HEAD)"
if [ "$before" != "$after" ]; then
  echo "wavival-coding-config: updated $(git -C "$repo" rev-parse --short "$before")..$(git -C "$repo" rev-parse --short "$after")"
  if ! git -C "$repo" diff --quiet "$before" "$after" -- claude/settings.json; then
    echo "wavival-coding-config: claude/settings.json changed; run sync-settings.sh and restore.sh to apply it"
  fi
fi
exit 0
