#!/usr/bin/env bash
# Weekly organization of the personal folders of $HOME, run by
# organize-home.timer (Sundays). Starts a headless Claude Code session with
# prompt.md: it classifies the personal folders into Google Drive without
# repeating any data, renames to the naming convention, leaves what it cannot
# classify in ~/A/por-clasificar/, and writes a report in
# ~/A/docs/reportes-organizacion/. The log (one JSON event per line) shows
# every step.
#
#   organize-home.sh [--dry-run]    --dry-run changes nothing, only reports
set -euo pipefail

MODE=apply
[ "${1:-}" = "--dry-run" ] && MODE=dry-run

here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
state="${XDG_STATE_HOME:-$HOME/.local/state}/organize-home"
mkdir -p "$state"
log="$state/$(date +%F)-$MODE.log"

exec 9>"$state/lock"
flock -n 9 || { echo "organize-home: another run is in progress" >&2; exit 0; }

claude_bin="$(command -v claude || echo "$HOME/.local/bin/claude")"

read_only=(
  "Read" "Glob" "Grep"
  "Bash(ls:*)" "Bash(find:*)" "Bash(du:*)" "Bash(stat:*)" "Bash(file:*)"
  "Bash(md5sum:*)" "Bash(sort:*)" "Bash(uniq:*)" "Bash(grep:*)" "Bash(awk:*)"
  "Bash(cut:*)" "Bash(wc:*)" "Bash(head:*)" "Bash(tail:*)" "Bash(date:*)"
  "Bash(sed:*)" "Bash(tr:*)" "Bash(cat:*)" "Bash(echo:*)" "Bash(printf:*)" "Bash(xargs:*)"
  "Bash(rclone backend query:*)" "Bash(tar -tzf:*)" "Bash(tar -tf:*)" "Bash(tar -tzvf:*)" "Bash(tar -tvf:*)" "Bash(rclone cat:*)" "Bash(join:*)" "Bash(comm:*)" "Bash(pdftotext:*)" "Bash(rclone lsd:*)"
  "Bash(rpm -q:*)" "Bash(rpm -qp:*)" "Bash(flatpak list:*)"
  "Bash(rclone lsf:*)" "Bash(rclone lsl:*)" "Bash(rclone md5sum:*)" "Bash(rclone check:*)"
  "Write" "Bash(mkdir:*)"
)
changes=("Edit" "Bash(mv:*)" "Bash(rm:*)" "Bash(rmdir:*)" "Bash(rclone copyto:*)" "Bash(rclone deletefile:*)" "Bash(rclone mkdir:*)" "Bash(rclone moveto:*)" "Bash(rclone rmdir:*)")

allowed=("${read_only[@]}")
disallowed=()
if [ "$MODE" = apply ]; then
  allowed+=("${changes[@]}")
else
  disallowed=("${changes[@]}" "Bash(rclone copy:*)" "Bash(rclone move:*)" "Bash(rclone sync:*)" "Bash(rclone delete:*)" "Bash(rclone purge:*)")
fi

# rclone talks to Google from inside the Bash sandbox. ~/Projects is off
# limits: the deny rules block reading and editing there, the Bash sandbox derives
# its filesystem limits from them, and any Bash command naming the folder is
# refused before it runs.
# Plugins and MCP servers are turned off: a plugin hook (GitKraken's
# `gk ai hook run --blocking`) hung headless runs for over an hour before their
# first command. The user's own hooks, such as the file naming guard, still load.
projects="$HOME/Projects"
# Folders starred in the file manager (Nautilus) are never touched, like
# ~/Pictures. Nautilus keeps the stars in a SQLite store.
starred=$(python3 -I - "$HOME/.local/share/nautilus/tags/meta.db" <<'PY' 2>/dev/null || true
import sqlite3, sys, urllib.parse
try:
    db = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True)
    rows = db.execute('SELECT r.Uri FROM Resource r JOIN "nautilus:File" f ON f.ID = r.ID WHERE f."nautilus:starred" = 1')
    for (uri,) in rows:
        if uri.startswith("file://"):
            print(urllib.parse.unquote(uri[7:]))
except Exception:
    pass
PY
)
plugins_off=$(jq -c '(.enabledPlugins // {}) | map_values(false)' "$HOME/.claude/settings.json" 2>/dev/null || echo '{}')
protected=$(printf '%s\n%s\n' "$HOME/Pictures" "$starred" | jq -Rsc 'split("\n") | map(select(length > 0))')
settings=$(jq -nc --arg p "/$projects" --arg raw "$projects" --argjson off "$plugins_off" --argjson prot "$protected" '{
  enabledPlugins: $off,
  sandbox: {network: {allowedDomains: ["www.googleapis.com", "oauth2.googleapis.com"]}},
  permissions: {deny: [
    "Read(\($p)/**)", "Edit(\($p)/**)",
    "Bash(*\($raw)*)", "Bash(*~/Projects*)", "Bash(*$HOME/Projects*)", "Bash(*/Projects*)", "Bash(*Projects/*)",
    "Bash(*Pictures*)"
  ] + ($prot | map("Edit(/\(.)/**)", "Bash(*\(.)*)"))}
}')

cd "$HOME"
set +e
{
  echo "== organize-home $MODE $(TZ=America/Bogota date '+%F %R') COT"
  timeout --kill-after=1m 3h "$claude_bin" -p "$(cat "$here/prompt.md")

MODE=$MODE
STARRED_LOCAL=$starred" \
    --permission-mode acceptEdits \
    --settings "$settings" \
    --strict-mcp-config \
    --allowedTools "${allowed[@]}" \
    ${disallowed[@]+--disallowedTools "${disallowed[@]}"} \
    --output-format stream-json --verbose
} >"$log" 2>&1
status=$?
set -e

report="$(grep -o "$HOME/A/docs/reportes-organizacion/[a-z0-9-]*\.md" "$log" | tail -1 || true)"
if command -v notify-send >/dev/null 2>&1; then
  notify-send "Organizacion semanal ($MODE)" "${report:-Sin informe, revisa $log}" || true
fi
exit "$status"
