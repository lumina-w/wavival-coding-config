#!/usr/bin/env bash
# Restore the Claude Code global config from this repo into ~/.claude/.
#
#   ./restore.sh --dry-run   print what would happen, touch nothing
#   ./restore.sh             apply
#
# CLAUDE.md, hooks/ and skills/<name>/ become symlinks into this repo.
# settings.json is copied (not linked): use ./sync-settings.sh to compare it
# with the versioned copy.
#
# Anything already present at a destination is moved to
# ~/.claude-dotfiles-backup/<timestamp>/ first. Links that already point at
# this repo, and a settings.json that is already identical, are left alone,
# so the script is safe to re-run.
set -euo pipefail

DRY_RUN=0
case "${1:-}" in
  "") ;;
  -n | --dry-run) DRY_RUN=1 ;;
  -h | --help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "unknown argument: $1 (try --dry-run)" >&2; exit 2 ;;
esac

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$REPO/claude"
DEST="$HOME/.claude"
BACKUP="$HOME/.claude-dotfiles-backup/$(date +%Y%m%d-%H%M%S)"

say() { printf '%-7s %s\n' "$1" "$2"; }

act() {
  if ((DRY_RUN)); then return 0; fi
  "$@"
}

backup_existing() {
  local target="$1" rel="${1#"$DEST"/}"
  say backup "$target -> $BACKUP/$rel"
  act mkdir -p "$(dirname "$BACKUP/$rel")"
  act mv "$target" "$BACKUP/$rel"
}

link_item() {
  local src="$1" dest="$2"
  if [[ ! -e "$src" ]]; then
    echo "missing source: $src" >&2
    exit 1
  fi
  if [[ -L "$dest" && "$(readlink -f "$dest")" == "$(readlink -f "$src")" ]]; then
    say ok "$dest"
    return
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    backup_existing "$dest"
  fi
  say link "$dest -> $src"
  act mkdir -p "$(dirname "$dest")"
  act ln -s "$src" "$dest"
}

# A byte-for-byte copy: the hook commands use a literal $HOME (expanded by the
# shell that runs them) and the permission rules use ~/, so nothing needs to
# be rewritten for this machine.
copy_settings() {
  local src="$SRC/settings.json" dest="$DEST/settings.json"
  if [[ -f "$dest" && ! -L "$dest" ]] && cmp -s "$src" "$dest"; then
    say ok "$dest (identical copy)"
    return
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    backup_existing "$dest"
  fi
  say copy "$src -> $dest"
  act mkdir -p "$DEST"
  act install -m 600 "$src" "$dest"
}

if ((DRY_RUN)); then echo "dry-run: nothing will be modified"; fi

act mkdir -p "$DEST" "$DEST/skills"

link_item "$SRC/CLAUDE.md" "$DEST/CLAUDE.md"
link_item "$SRC/hooks" "$DEST/hooks"

# Skills are linked one by one: ~/.claude/skills/synced is managed by Claude.
for skill in "$SRC"/skills/*/; do
  link_item "${skill%/}" "$DEST/skills/$(basename "$skill")"
done

copy_settings

if ((DRY_RUN)); then
  echo "dry-run finished"
else
  echo "done. Restart Claude Code. Credentials, history and settings.local.json are not part of this repo."
fi
