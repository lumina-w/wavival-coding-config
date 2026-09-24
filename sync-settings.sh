#!/usr/bin/env bash
# Show how the live ~/.claude/settings.json differs from the versioned copy.
#
#   ./sync-settings.sh [path/to/live/settings.json]
#
# Read-only: never writes to the repo or to ~/.claude. Lines marked "+" exist
# only in the live file, lines marked "-" only in the repo copy. Both sides are
# normalized first (JSON re-indented, this machine's $HOME written as $HOME),
# so formatting and path spelling do not show up as differences.
#
# Exit status: 0 identical, 1 different, 2 error.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SAVED="$REPO/claude/settings.json"
LIVE="${1:-$HOME/.claude/settings.json}"

for f in "$SAVED" "$LIVE"; do
  [[ -f "$f" ]] || { echo "not found: $f" >&2; exit 2; }
done

normalize() {
  python3 -c '
import json, os, sys
text = open(sys.argv[1]).read().replace(os.environ["HOME"], "$HOME")
print(json.dumps(json.loads(text), indent=2, ensure_ascii=False))
' "$1" 2>/dev/null
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
normalize "$SAVED" >"$tmp/repo.json" || { echo "invalid JSON: $SAVED" >&2; exit 2; }
normalize "$LIVE" >"$tmp/live.json" || { echo "invalid JSON: $LIVE" >&2; exit 2; }

if diff -u --label "repo: claude/settings.json" --label "live: $LIVE" \
  "$tmp/repo.json" "$tmp/live.json" >"$tmp/diff"; then
  echo "in sync: the repo copy matches $LIVE"
  exit 0
fi

cat "$tmp/diff"

added="$(grep -c '^+[^+]' "$tmp/diff" || true)"
removed="$(grep -c '^-[^-]' "$tmp/diff" || true)"
echo
echo "summary: $added line(s) only in the live file, $removed line(s) only in the repo copy"

# Reminder for the manual review, not a substitute for it. $HOME/ is flagged
# because the diff is normalized: a path under it is machine-specific.
suspect='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}|/home/|/Users/|\$HOME/|Bearer|gh[pousr]_[A-Za-z0-9]{10,}|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|SECRET|PASSWORD|TOKEN'
hits="$(grep '^+[^+]' "$tmp/diff" | grep -cE "$suspect" || true)"
if ((hits > 0)); then
  echo "warning: $hits new line(s) look sensitive or machine-specific (email, absolute path, credential)."
  echo "         Do not copy them into claude/settings.json; edit the repo copy by hand instead."
fi
echo "To adopt a change, edit claude/settings.json by hand, then review 'git diff' before committing."
exit 1
