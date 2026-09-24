#!/usr/bin/env python3
"""Stop hook: remind Claude to sync the repo's docs when a change likely stales them.

Only fires when the session edited something structural (deps, migrations,
models, routes, env, ci, commands) AND did not touch any doc. That pairing is
what keeps this from nagging on every cosmetic edit.

Patterns are imported from the docs-sync skill so there is a single definition
of what counts as a doc and what counts as a signal.
"""

import json
import sys
from pathlib import Path

SKILL_SCRIPTS = Path.home() / ".claude" / "skills" / "docs-sync" / "scripts"
sys.dont_write_bytecode = True  # importing the skill script must not litter it with __pycache__
sys.path.insert(0, str(SKILL_SCRIPTS))

try:
    from docs_scan import DOC_PATTERNS, SIGNAL_PATTERNS, is_excluded, matches_any
except ImportError:
    sys.exit(0)

EDIT_TOOLS = {"Edit", "Write", "MultiEdit", "NotebookEdit"}

REMINDER = (
    "Esta sesión tocó archivos que suelen dejar la documentación del repo "
    "desactualizada ({signals}) y no se actualizó ningún doc. Invoca el skill "
    "`docs-sync` para revisar CLAUDE.md, README, docs/ y .env.example y corregir "
    "solo lo que el cambio haya vuelto falso. Si compruebas que no quedó nada "
    "desactualizado, dilo en una línea y termina."
)


def allow():
    sys.exit(0)


def edited_paths(transcript_path, cwd):
    """Repo-relative paths of every file the session edited."""
    try:
        lines = Path(transcript_path).read_text(encoding="utf-8").splitlines()
    except OSError:
        return []

    paths = []
    for line in lines:
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        content = (entry.get("message") or {}).get("content")
        if not isinstance(content, list):
            continue
        for block in content:
            if not isinstance(block, dict) or block.get("type") != "tool_use":
                continue
            if block.get("name") not in EDIT_TOOLS:
                continue
            raw = (block.get("input") or {}).get("file_path")
            if not raw:
                continue
            try:
                paths.append(str(Path(raw).resolve().relative_to(cwd)))
            except ValueError:
                paths.append(raw)
    return paths


def main():
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        allow()

    if payload.get("stop_hook_active"):
        allow()

    try:
        cwd = Path(payload.get("cwd") or Path.cwd()).resolve()
    except OSError:
        allow()

    if is_excluded(cwd):
        allow()

    paths = edited_paths(payload.get("transcript_path", ""), cwd)
    if not paths:
        allow()

    if any(matches_any(p, DOC_PATTERNS) for p in paths):
        allow()

    hit = [
        name
        for name, patterns in SIGNAL_PATTERNS.items()
        if any(matches_any(p, patterns) for p in paths)
    ]
    if not hit:
        allow()

    reason = REMINDER.format(signals=", ".join(sorted(hit)))
    json.dump({"decision": "block", "reason": reason}, sys.stdout)
    sys.exit(0)


if __name__ == "__main__":
    main()
