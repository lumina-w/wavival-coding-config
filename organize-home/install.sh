#!/usr/bin/env bash
# Installs the weekly home organizer: copies the script, prompt and units into
# ~/.local/share/organize-home and ~/.config/systemd/user, and enables the
# timer. Copies, not links, so they survive a worktree or branch switch; rerun
# after pulling changes.
#
#   install.sh [--dry-run]
set -euo pipefail

here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
dest="$HOME/.local/share/organize-home"
units="$HOME/.config/systemd/user"

run() { if [ "${1:-}" = "--dry-run" ] || [ "${DRY:-0}" = 1 ]; then shift; echo "would: $*"; else shift; "$@"; fi; }
[ "${1:-}" = "--dry-run" ] && DRY=1

run x mkdir -p "$dest" "$units"
run x cp -f "$here/organize-home.sh" "$dest/organize-home.sh"
run x cp -f "$here/prompt.md" "$dest/prompt.md"
run x cp -f "$here/organize-home.service" "$units/organize-home.service"
run x cp -f "$here/organize-home.timer" "$units/organize-home.timer"
if [ "${DRY:-0}" != 1 ]; then
  systemctl --user daemon-reload
  systemctl --user enable --now organize-home.timer
  systemctl --user list-timers organize-home.timer --no-pager
else
  echo "would: systemctl --user enable --now organize-home.timer"
fi
