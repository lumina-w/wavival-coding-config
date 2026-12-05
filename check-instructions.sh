#!/usr/bin/env bash
# Check that claude/CLAUDE.md is a byte-for-byte copy of the global
# instructions kept in lumina-w/engineering-standards
# (docs/claude-instructions.md, everything below its marker line). The
# lumina-w agents read that file in CI; this repo installs claude/CLAUDE.md
# as ~/.claude/CLAUDE.md, so the two must not drift.
#
#   ./check-instructions.sh                  compare with engineering-standards main (needs gh)
#   ./check-instructions.sh path/to/file.md  compare with a local copy of that file
#   ./check-instructions.sh --update [path]  overwrite claude/CLAUDE.md with the standards text
#
# Read-only unless --update. Exit status: 0 identical (or updated), 1 different
# (diff printed), 2 error.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCAL="$REPO/claude/CLAUDE.md"
MARKER='<!-- verbatim-copy-of: wavival-coding-config/claude/CLAUDE.md -->'

UPDATE=0
if [[ "${1:-}" == "--update" ]]; then
  UPDATE=1
  shift
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

if [[ $# -ge 1 ]]; then
  [[ -f "$1" ]] || { echo "not found: $1" >&2; exit 2; }
  cp "$1" "$tmp/standards.md"
else
  gh api -H 'Accept: application/vnd.github.raw' \
    'repos/lumina-w/engineering-standards/contents/docs/claude-instructions.md?ref=main' \
    >"$tmp/standards.md" || { echo "could not fetch docs/claude-instructions.md with gh" >&2; exit 2; }
fi

# Keep what follows the marker line, minus the blank line right after it.
if ! python3 - "$tmp/standards.md" "$MARKER" >"$tmp/body.md" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
marker = sys.argv[2] + "\n"
if text.count(marker) != 1:
    sys.exit(1)
sys.stdout.write(text.split(marker, 1)[1].removeprefix("\n"))
PY
then
  echo "marker line not found exactly once in docs/claude-instructions.md" >&2
  exit 2
fi

if ((UPDATE)); then
  cp "$tmp/body.md" "$LOCAL"
  echo "claude/CLAUDE.md updated from engineering-standards docs/claude-instructions.md"
  exit 0
fi

if cmp -s "$tmp/body.md" "$LOCAL"; then
  echo "claude/CLAUDE.md matches engineering-standards docs/claude-instructions.md"
  exit 0
fi
diff -u --label engineering-standards --label claude/CLAUDE.md "$tmp/body.md" "$LOCAL" || true
exit 1
