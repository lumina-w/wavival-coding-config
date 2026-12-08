#!/usr/bin/env bash
# Install the global instructions (claude/CLAUDE.md) for every other coding
# agent on the machine, so all of them follow the same rules as Claude Code.
#
#   ./install-agent-instructions.sh --dry-run   print what would happen, touch nothing
#   ./install-agent-instructions.sh             apply
#
# Destinations, one per agent (each is that tool's user-level rules file):
#   Codex                 ~/.codex/AGENTS.md
#   OpenCode              ~/.config/opencode/AGENTS.md
#   Antigravity (agy)     ~/.gemini/GEMINI.md
#
# Each destination gets a copy, not a symlink, so a tool that refuses or
# drops links outside its own folder still reads it. A destination that is
# already identical is left alone. Anything else there is moved to
# ~/.claude-dotfiles-backup/<timestamp>/agents/ first, so re-running is safe.
# Claude Code itself is handled by restore.sh.
set -euo pipefail

DRY_RUN=0
case "${1:-}" in
  "") ;;
  -n | --dry-run) DRY_RUN=1 ;;
  -h | --help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "unknown argument: $1 (try --dry-run)" >&2; exit 2 ;;
esac

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$REPO/claude/CLAUDE.md"
BACKUP="$HOME/.claude-dotfiles-backup/$(date +%Y%m%d-%H%M%S)/agents"

DESTS=(
  "$HOME/.codex/AGENTS.md"
  "$HOME/.config/opencode/AGENTS.md"
  "$HOME/.gemini/GEMINI.md"
)

[[ -f "$SRC" ]] || { echo "missing $SRC" >&2; exit 1; }

say() { printf '%-7s %s\n' "$1" "$2"; }
act() { if (( DRY_RUN )); then return 0; fi; "$@"; }

for dest in "${DESTS[@]}"; do
  if [[ -f "$dest" && ! -L "$dest" ]] && cmp -s "$SRC" "$dest"; then
    say ok "$dest"
    continue
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    rel="${dest#"$HOME"/}"
    say backup "$dest -> $BACKUP/$rel"
    act mkdir -p "$(dirname "$BACKUP/$rel")"
    act mv "$dest" "$BACKUP/$rel"
  fi
  say copy "$SRC -> $dest"
  act mkdir -p "$(dirname "$dest")"
  act install -m 600 "$SRC" "$dest"
done
