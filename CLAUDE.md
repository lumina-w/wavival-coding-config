# CLAUDE.md: wavival-coding-config

Instructions for working on this repo. The global instructions that every
session on the machine loads are a different file, `claude/CLAUDE.md`, which
`restore.sh` links to `~/.claude/CLAUDE.md`. Read `README.md` for the full
description of each piece.

## What this repo is

- The versioned copy of wavival's user-level Claude Code configuration:
  `claude/CLAUDE.md`, `claude/settings.json`, two hooks in `claude/hooks/` and
  the `docs-sync` skill in `claude/skills/`.
- `restore.sh` installs it into `~/.claude/` (symlinks, plus a copy of
  `settings.json`); `sync-settings.sh` diffs the live `settings.json` against
  the copy here.
- Cloned to `~/wavival-coding-config`. The scripts resolve the repo from their
  own location and must keep doing so: never hardcode the clone path in a
  script.

## What it is not

- Not the owner of the `dev -> stg -> main` convention of the Lúmina W product
  repos. That belongs to `@lumina-w/dev-standards`, installed in each product
  repo. Do not add new flow-specific rules here; add them to dev-standards.
- The only flow-specific pieces left are the fallback rules in
  `claude/hooks/guard_branch_scoped_git.sh` and the matching section of
  `claude/CLAUDE.md`, for repos that do not have dev-standards yet.
- Not CI: shared GitHub Actions workflows live in `lumina-w/agents`.

## Rules for changes

- Everything in this repo is in English: docs, comments, commit messages and
  PR text. The exceptions that already exist are runtime text shown in the
  Spanish chat (the hook reasons, `statusMessage` values in `settings.json`,
  the docs reminder) and the `docs-sync` skill text.
- No em dashes anywhere.
- One branch and one PR per task, against `main`. Never push to `main`.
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

`claude/hooks/guard_branch_scoped_git.sh` exits without checking anything when
the repo the command runs in has `node_modules/@lumina-w/dev-standards/` or a
`claude-hooks/` folder at its root. Keep that check first, before any rule:
in those repos the package's own hooks are the single source of truth for the
git rules. Everywhere else the guard asks or denies as documented in the
README.

## Verifying a change

There is no test suite or CI. Before opening a PR, run what applies:

```bash
bash -n claude/hooks/guard_branch_scoped_git.sh restore.sh sync-settings.sh
python3 -m py_compile claude/hooks/docs_sync_reminder.py claude/skills/docs-sync/scripts/docs_scan.py
python3 -m json.tool claude/settings.json >/dev/null

# Hook behavior: feed it the JSON Claude Code sends, with cwd set to a throwaway repo.
printf '{"tool_input":{"command":"git stash"},"cwd":"%s"}' "$PWD" | bash claude/hooks/guard_branch_scoped_git.sh

# Install without touching the real ~/.claude.
HOME="$(mktemp -d)" ./restore.sh --dry-run
```

For a hook change, check at least: a repo without dev-standards (the rule
fires), a repo with `node_modules/@lumina-w/dev-standards/` (silent), and a
directory that is not a git repo (rules fire as before). Put the results in
the PR's test plan.
