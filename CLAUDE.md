# CLAUDE.md: wavival-coding-config

Instructions for working on this repo. The global instructions that every
session on the machine loads are a different file, `claude/CLAUDE.md`, which
`restore.sh` copies to `~/.claude/CLAUDE.md`. Read `README.md` for the full
description of each piece.

## What this repo is

- The versioned copy of wavival's user-level Claude Code configuration:
  `claude/CLAUDE.md`, `claude/settings.json`, the global hooks in
  `claude/hooks/` (with `lib/` and `tests/`) and the `docs-sync` skill in
  `claude/skills/`.
- `restore.sh` installs it into `~/.claude/` (copies of `CLAUDE.md` and
  `hooks/`, a symlink per skill, and `settings.json` when missing); `sync-settings.sh` diffs the live `settings.json` against
  the copy here.
- Cloned to `~/Projects/wavival/platform/wavival-coding-config`. The scripts resolve the repo from their
  own location and must keep doing so: never hardcode the clone path in a
  script.

## What it is not

- Not the owner of the `dev -> stg -> main` convention of the Lúmina W product
  repos. That belongs to `@lumina-w/dev-standards`, installed in each product
  repo. Do not add new flow-specific rules here; add them to dev-standards.
- The exception is the owner's merge policy, which applies in every repo:
  `claude/hooks/guard_branch_scoped_git.sh` and the matching sections of
  `claude/CLAUDE.md`.
- Not the owner of shared CI: this repo calls the organization's shared
  workflows from `lumina-w/engineering-standards` and only keeps its own
  `verify` job, auto-merge and the daily sync (README, "CI, auto-merge and
  the daily sync").
- Not the source of the global instructions. `claude/CLAUDE.md` is a
  byte-for-byte copy of the text below the marker line of
  `docs/claude-instructions.md` in `lumina-w/engineering-standards`. Change it
  there first, copy it here, and run `./check-instructions.sh`.

## Rules for changes

- Everything in this repo is in English: docs, comments, commit messages and
  PR text. The exceptions that already exist are runtime text shown in the
  Spanish chat (the hook reasons, `statusMessage` values in `settings.json`,
  the docs reminder) and the `docs-sync` skill text.
- No em dashes anywhere.
- One branch and one PR per task, against `main`. Never push to `main`.
  Every PR auto-merges with a merge commit once the required checks pass, and
  its branch is deleted.
- Commits: Conventional Commits, `<type>(<scope>): <description>`, scope
  mandatory (`config` for configuration, `docs` for documentation).
- `.gitignore` is a whitelist. A new tracked file needs its own `!path` line,
  or git ignores it silently.
- Never commit credentials, `settings.local.json`, transcripts, absolute
  paths, emails or anything tied to one machine, employer or project. Run
  `./sync-settings.sh` before copying anything from a live `settings.json`,
  and edit `claude/settings.json` by hand.
- A change to a hook, a script or `settings.json` updates `README.md` in the
  same PR. A change to how the hooks behave also updates the matching text in
  `claude/CLAUDE.md`, which is what the model reads about them.

## The branch guard

`claude/hooks/guard_branch_scoped_git.sh` runs in every repo, including the
ones with dev-standards installed (decided by the owner on 2026-12-05, so the
merge policy holds everywhere). It asks or denies as documented in the
README. The live copy in `~/.claude/hooks/` and this one must stay identical.

## Verifying a change

CI (`.github/workflows/ci.yml`) runs all of this on every PR; run it locally
first:

```bash
bash -n claude/hooks/guard_branch_scoped_git.sh restore.sh sync-settings.sh
python3 -m py_compile claude/hooks/docs_sync_reminder.py claude/skills/docs-sync/scripts/docs_scan.py
python3 -m json.tool claude/settings.json >/dev/null

# Hook behavior: feed it the JSON Claude Code sends, with cwd set to a throwaway repo.
printf '{"tool_input":{"command":"git stash"},"cwd":"%s"}' "$PWD" | bash claude/hooks/guard_branch_scoped_git.sh

# Install without touching the real ~/.claude.
HOME="$(mktemp -d)" ./restore.sh --dry-run
```

For a hook change, run its script in `claude/hooks/tests/` and add a case
for the new behavior. For a change to `claude/CLAUDE.md`, run
`./check-instructions.sh`. Put the results in the PR's test plan.
