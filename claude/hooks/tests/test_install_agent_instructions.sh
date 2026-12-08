#!/usr/bin/env bash
# Tests for install-agent-instructions.sh, run against a throwaway HOME.
set -euo pipefail

TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="${TESTS%/claude/hooks/tests}"
SCRIPT="$REPO/install-agent-instructions.sh"
SRC="$REPO/claude/CLAUDE.md"
FAIL=0

check() {
  if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAIL=1; fi
}

DESTS=(.codex/AGENTS.md .config/opencode/AGENTS.md .gemini/GEMINI.md)

H="$(mktemp -d)"
trap 'rm -rf "$H"' EXIT

HOME="$H" bash "$SCRIPT" --dry-run >/dev/null
check "dry run writes nothing" '[[ -z "$(find "$H" -mindepth 1 -print -quit)" ]]'

mkdir -p "$H/.codex"
echo "old personal profile" >"$H/.codex/AGENTS.md"
HOME="$H" bash "$SCRIPT" >/dev/null
for d in "${DESTS[@]}"; do
  check "installs $d" 'cmp -s "$SRC" "$H/$d" && [[ ! -L "$H/$d" ]]'
done
check "backs up a different file" 'grep -rqs "old personal profile" "$H/.claude-dotfiles-backup"'

out="$(HOME="$H" bash "$SCRIPT")"
check "re-run is a no-op" '[[ "$(grep -c "^ok" <<<"$out")" == 3 && -z "$(grep -v "^ok" <<<"$out")" ]]'

ln -sf /nonexistent "$H/.gemini/GEMINI.md"
HOME="$H" bash "$SCRIPT" >/dev/null
check "replaces a dangling symlink" '[[ -f "$H/.gemini/GEMINI.md" && ! -L "$H/.gemini/GEMINI.md" ]]'

check "rejects unknown arguments" '! HOME="$H" bash "$SCRIPT" --bogus 2>/dev/null'

exit "$FAIL"
