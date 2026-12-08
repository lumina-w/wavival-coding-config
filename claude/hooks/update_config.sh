#!/usr/bin/env bash
# SessionStart hook: keep this machine's clone of wavival-coding-config on the
# latest main, and refresh the CLAUDE.md and hooks that restore.sh copied into
# ~/.claude (skills are links), so they pick up what the daily sync and other
# PRs merged.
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

# Run from the clone (or the old symlinked layout) the clone is the parent of
# claude/hooks. Run from the copy in ~/.claude/hooks, restore.sh recorded the
# clone in ~/.claude/.wavival-coding-config.
hooks_dir="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
if [[ "$hooks_dir" == */claude/hooks ]]; then
  repo="${hooks_dir%/claude/hooks}"
else
  repo="$(sed -n 's/^repo=//p' "$(dirname "$hooks_dir")/.wavival-coding-config" 2>/dev/null)"
fi
[ -n "$repo" ] && git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || exit 0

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
  # CLAUDE.md and hooks/ are copies in ~/.claude, so a pull alone does not
  # reach them.
  if ! git -C "$repo" diff --quiet "$before" "$after" -- claude/CLAUDE.md claude/hooks \
    && [ -x "$repo/restore.sh" ]; then
    if "$repo/restore.sh" >/dev/null 2>&1; then
      echo "wavival-coding-config: ~/.claude/CLAUDE.md and hooks/ refreshed"
    else
      echo "wavival-coding-config: restore.sh failed; run it by hand" >&2
    fi
  fi
  # The other agents (Codex, OpenCode, Antigravity) read their own copies of
  # the global instructions.
  if ! git -C "$repo" diff --quiet "$before" "$after" -- claude/CLAUDE.md \
    && [ -x "$repo/install-agent-instructions.sh" ]; then
    if "$repo/install-agent-instructions.sh" >/dev/null 2>&1; then
      echo "wavival-coding-config: instructions of the other agents refreshed"
    else
      echo "wavival-coding-config: install-agent-instructions.sh failed; run it by hand" >&2
    fi
  fi
  if ! git -C "$repo" diff --quiet "$before" "$after" -- claude/settings.json; then
    echo "wavival-coding-config: claude/settings.json changed; compare with sync-settings.sh, apply with restore.sh --settings"
  fi
fi
exit 0
