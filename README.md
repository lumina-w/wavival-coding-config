# wavival-coding-config

Versioned backup of wavival's personal, user-level Claude Code configuration
(`~/.claude/`), so it survives a machine change and every change to it goes
through a reviewed PR.

It is installed once per machine and applies to every repo opened on that
machine, whatever its owner or branching model.

## What this repo is not

- **Not the git convention of the Lúmina W product repos.** The
  `dev -> stg -> main` flow, the commit format and the scopes of the product
  repos belong to [`@lumina-w/dev-standards`](https://github.com/lumina-w/dev-standards),
  installed inside each product repo. This repo does not own those rules and
  is not the place to change them.
- **Not CI.** Nothing here runs in GitHub Actions. The shared workflows of the
  organization live in [`lumina-w/agents`](https://github.com/lumina-w/agents).
- **Not a credential store.** No tokens, OAuth files, history or
  machine-specific approvals are tracked (see [What is left out](#what-is-left-out-on-purpose-and-why)).

What is still here and does know about `dev -> stg -> main`, and why:

- `claude/hooks/guard_branch_scoped_git.sh` keeps a copy of the branch rules
  (no push or merge into `main`/`stg`, new branches from `dev`). It is the
  fallback for repos that do not have dev-standards yet, and it steps aside in
  repos that do (see [The branch guard and dev-standards](#the-branch-guard-and-dev-standards)).
- `claude/CLAUDE.md` has a "Git: dev/stg/main flow (repos that use it)"
  section that describes that same fallback to the model.

Both are transitional: once every repo on this flow has dev-standards
installed, the flow-specific rules can be removed from here and this repo
becomes fully agnostic to it.

## Name and location

One convention, used everywhere: **the repo is cloned to
`~/wavival-coding-config`, the same name it has on GitHub.**

- The scripts do not hardcode that path. `restore.sh` and `sync-settings.sh`
  resolve the repo from their own location, so they work from any clone.
- The symlinks that `restore.sh` creates point to wherever the clone was when
  it ran. Moving or renaming the clone afterwards breaks them; re-run
  `restore.sh` from the new location to relink.
- Older machines may still have the clone at `~/lumina-w-dotfiles`, the name
  this repo had before. It keeps working there. To switch to the convention:
  `mv ~/lumina-w-dotfiles ~/wavival-coding-config && ~/wavival-coding-config/restore.sh`.
  `restore.sh` backs up the old, now dangling links and creates new ones.
- The backup folder `~/.claude-dotfiles-backup/` keeps its old name on
  purpose, so backups made before the rename stay in the same place.

## What is tracked

| Path in this repo | Restored to | How |
|---|---|---|
| `claude/CLAUDE.md` | `~/.claude/CLAUDE.md` | symlink |
| `claude/hooks/` (2 scripts) | `~/.claude/hooks/` | symlink (whole directory) |
| `claude/skills/docs-sync/` | `~/.claude/skills/docs-sync/` | symlink (one per skill) |
| `claude/settings.json` | `~/.claude/settings.json` | **copy, not a symlink** |
| `restore.sh` | n/a | installs everything above |
| `sync-settings.sh` | n/a | diffs the live `settings.json` against the copy here |
| `CLAUDE.md` (repo root) | n/a | instructions for working on this repo, not restored |

`.gitignore` is a whitelist: everything not listed in it is ignored, and
`*.local.json`, `*.bak`, `*.tmp` and Python bytecode are ignored even inside
tracked directories. A new file is only tracked after it is added to the
whitelist.

## What each piece does

### `claude/CLAUDE.md`: global instructions

Loaded by Claude Code in every session on the machine. A repo's own
`CLAUDE.md` takes precedence over it. Repos under `~/Projects/fluidattacks/`
are excluded from all of it. It covers:

- Language: chat in Spanish, everything written into a repo in English
  (except end-user copy, which follows the project).
- No em dashes anywhere.
- Response style and code comment rules.
- Git: one branch per task, branch naming, never committing on the default
  branch.
- Git: the dev/stg/main flow for repos that use it (the fallback described
  above), issue labels and issue templates.
- Git: collision checks before every commit and every push.
- Git: push and PR automatically, merge only when asked.
- Commit message and PR body conventions, testing, docs upkeep with the
  `docs-sync` skill, and bootstrapping a per-project `CLAUDE.md`.

### `claude/settings.json`: global settings

- `permissions.allow`: generic rules only. Everything tied to a project, an
  employer, a machine, an email or a credential was pruned before it was
  versioned; Claude Code asks again when it needs a rule that is not here.
- `hooks`: registers the two hooks below (`PreToolUse` on `Bash` for the
  branch guard, `Stop` for the docs reminder).
- `enabledPlugins`: the plugins to reinstall on a new machine.
- `model`, `theme`, notification flags and `autoMode`.
- `autoMode.environment` still lists the `.env` paths and the trusted repo of
  one specific project (terracore). Adjust it for the projects on each machine.

### `claude/hooks/guard_branch_scoped_git.sh`: branch guard

`PreToolUse` hook on `Bash`, registered twice in `settings.json`: for
`git *` commands (10 s timeout) and for `gh pr merge*` (15 s timeout). Needs
`jq` and `git`; the `gh pr merge` rule also uses `gh`.

It first decides whether to act at all:

1. Repo with dev-standards installed: exits at once, checks nothing (see the
   next section).
2. Repo under `~/Projects/fluidattacks/`: exits, out of scope.

Otherwise it applies these rules to the command:

| Rule | Decision |
|---|---|
| `git stash` (except `list` and `show`) | ask |
| `git checkout` / `git switch` that changes branch (`-b`, `-c` and `--` do not count) | ask |
| `git reset --hard`, `--merge` or `--keep` | ask |
| `git branch -d` / `-D`, `git worktree remove` | ask |
| `git push --all` or `--mirror` | deny |
| `git push` whose destination is `main` or `stg` (explicit refspec, or no refspec while on `main`/`stg`) | deny |
| `git merge` while on `main` or `stg` (except `--abort`) | deny |
| New branch (`checkout -b`, `switch -c`, `branch <name>`, `worktree add -b`) while other worktrees exist | ask, listing them |
| New branch that does not start from `dev`, only in repos that have a `dev` branch | ask |
| `git commit` while other worktrees exist | ask, listing them |
| `gh pr merge` whose PR base is `main` or `stg` (looked up with `gh pr view`; if the lookup fails, this rule does not fire) | deny |

"ask" means Claude Code shows a confirmation prompt with the reason; "deny"
blocks the command. The reasons are written in Spanish, the chat language.

### The branch guard and dev-standards

The guard does nothing in a repo that has dev-standards installed. It checks,
from the root of the repo the command runs in (`git rev-parse
--show-toplevel` on the hook's `cwd`):

- `node_modules/@lumina-w/dev-standards/` exists (the package is installed), or
- `claude-hooks/` exists at the repo root (the dev-standards repo itself).

If either is true, the hook exits with no output and Claude Code's normal
permission flow applies. If neither is true (or the directory is not a git
repo), it behaves exactly as before.

Why: dev-standards carries the same kind of rules for those repos, in two
layers (native git hooks, and Claude Code adapters that call them). Running
this global copy on top would mean two sources of truth for the same git
rules, and they already differ. For example, dev-standards allows a
`git push origin dev:stg` (the promotion chain), while this guard denies any
push to `stg`. In a repo with dev-standards, the repo's rules win.

The same reasoning retired the other two global hooks,
`guard_protected_commit.sh` and `guard_merge_confirmation.sh`: dev-standards
replaces them, so they were removed from this repo entirely. This guard is
kept, with the early exit, because most repos do not have dev-standards yet.

Things to know:

- The check looks for the installed package, not for its Claude Code layer.
  dev-standards' `setup.sh` links its adapters into `.claude/hooks/`, but
  registering them in `.claude/settings.json` is a manual step. In a repo where
  that step was skipped, only dev-standards' native git hooks (commit, push,
  merge) apply; nothing asks before `git stash`, `checkout` or `reset`.
- `node_modules/` must exist in the directory where the command runs. A fresh
  clone or a new worktree without `npm install` gets the global guard until the
  package is installed.

### `claude/hooks/docs_sync_reminder.py`: docs reminder

`Stop` hook (15 s timeout). At the end of a turn it reads the session
transcript and, if the session edited files that usually make docs stale
(dependencies, migrations, models, routes, env, CI, commands) and edited no
doc, it blocks the stop once and asks the model to run the `docs-sync` skill.
It imports its patterns from the skill's `docs_scan.py`, so there is one
definition of what counts as a doc and as a signal. It does nothing if the
skill is not installed, in fluidattacks repos, or when the stop was already
triggered by a hook.

### `claude/skills/docs-sync/`: the only custom skill

Keeps a repo's own docs (`CLAUDE.md`, README, `docs/`, `.env.example`) true
after a change: it finds the claims a change made false and fixes only those.
It does not create files, changelogs or "what's new" sections.
`scripts/docs_scan.py` lists what changed and which docs could describe it.
The skill text is in Spanish.

There were no custom slash commands or subagents when this repo was created.

### `restore.sh`

Installs everything in `claude/` into `~/.claude/`:

- `CLAUDE.md` and `hooks/`: symlinks into the repo.
- Each folder under `claude/skills/`: its own symlink, so
  `~/.claude/skills/synced/` (managed by Claude) is never touched.
- `settings.json`: copied with mode 600.

It never overwrites. Anything already at a destination is moved to
`~/.claude-dotfiles-backup/<timestamp>/` first, with the same relative
layout. Links that already point at this repo, and a `settings.json` that is
already identical, are left alone, so re-running it is safe. `--dry-run`
(`-n`) prints what it would do and touches nothing.

### `sync-settings.sh`

Read-only. Normalizes both files (re-indented JSON, this machine's `$HOME`
written as `$HOME`) and prints the diff between `claude/settings.json` and the
live `~/.claude/settings.json` (or a path passed as the first argument).
Exit status: 0 identical, 1 different, 2 error. It warns about new lines that
look sensitive or machine-specific (emails, absolute paths, tokens). It never
writes anything.

## Restore on a new machine

```bash
git clone <repo-url> ~/wavival-coding-config
~/wavival-coding-config/restore.sh --dry-run   # review what would happen
~/wavival-coding-config/restore.sh
```

Then:

1. Restart Claude Code.
2. Authenticate again: credentials are not stored here.
3. Reinstall any plugin that did not come back on its own (`/plugin`).
4. Adjust `autoMode.environment` in `~/.claude/settings.json` for the projects
   on this machine.
5. Install `jq`, which the branch guard needs.

### If `~/.claude/` already has content

Only `CLAUDE.md`, `hooks/`, `skills/<name>/` and `settings.json` are touched.
Whatever is at those paths is moved to `~/.claude-dotfiles-backup/<timestamp>/`
first. The rest of `~/.claude/`, including `skills/synced/`, stays where it
is. To undo, remove the symlinks and move the backed-up files back.

### Manual restore (what `restore.sh` does)

```bash
BACKUP=~/.claude-dotfiles-backup/$(date +%Y%m%d-%H%M%S)
mkdir -p ~/.claude/skills
for f in CLAUDE.md hooks skills/docs-sync settings.json; do
  if [ -e ~/.claude/"$f" ] || [ -L ~/.claude/"$f" ]; then
    mkdir -p "$BACKUP/$(dirname "$f")"
    mv ~/.claude/"$f" "$BACKUP/$f"
  fi
done

ln -s ~/wavival-coding-config/claude/CLAUDE.md ~/.claude/CLAUDE.md
ln -s ~/wavival-coding-config/claude/hooks ~/.claude/hooks
ln -s ~/wavival-coding-config/claude/skills/docs-sync ~/.claude/skills/docs-sync
install -m 600 ~/wavival-coding-config/claude/settings.json ~/.claude/settings.json
```

## What is left out on purpose, and why

| Left out | Why |
|---|---|
| `settings.local.json` | Per-machine by design. It holds approvals, identities and absolute paths of the machine it came from. See the warning below. |
| `.credentials.json`, `~/.claude.json` | OAuth tokens for Claude and every MCP server, plus account and machine identity. Never store these in a repo. |
| `history.jsonl`, `projects/`, `sessions/`, `session-env/`, `file-history/`, `paste-cache/`, `shell-snapshots/`, `backups/`, `cache/` | Conversation transcripts and runtime state. They can contain pasted secrets and are huge. |
| `plans/` | Generated planning notes. They contain paths and details of specific projects. |
| `plugins/` | Installed plugin code and marketplace caches. Reproducible: the plugins are declared in `settings.json` (`enabledPlugins`). |
| `skills/synced/` | Skills that Claude syncs from the account. They are not versioned here. |
| `CLAUDE.md.bak` and other `*.bak` | Stale copies. |

> **Warning about `settings.local.json`:** it is not in this repo and must
> never be copied from another machine. Review or regenerate it by hand on each
> new machine. A copied file can carry approvals you never gave here and paths
> that do not exist. Claude Code recreates it as you approve prompts.

## `settings.json` is a copy, not a link

Claude Code writes to `settings.json` whenever you approve "always allow".
Through a symlink those entries, with their absolute paths and any emails,
would land straight in this repo's working tree. A copy keeps them local until
you decide.

Nothing is rewritten when the copy is installed. Hook commands use a literal
`$HOME`, which the shell that runs them expands, and permission rules use
`~/`, the documented home-relative syntax.

To see what changed on this machine before committing:

```bash
~/wavival-coding-config/sync-settings.sh
```

To adopt a change, edit `claude/settings.json` by hand, then review
`git diff`.

## Keeping the rest up to date

`CLAUDE.md`, `hooks/` and `skills/docs-sync/` are symlinks, so editing them in
`~/.claude/` already edits this repo's working tree. Commit those edits on a
branch and open a PR. A new skill under `~/.claude/skills/` is not picked up
automatically: move it into `claude/skills/`, add it to the `.gitignore`
whitelist if needed, and re-run `restore.sh`.

## Versioning

There are no tags or releases. `main` is the only version, and every change
reaches it through a reviewed PR, never a direct push. A machine is up to date
when its clone is on the latest `main` (`git pull`), plus a `restore.sh` run
when `settings.json` changed or a skill was added.

## Things to know

- `git push *`, `git config *` and `git merge *` are allowed in
  `settings.json`. The real barrier is the hooks: `guard_branch_scoped_git.sh`
  here and, in each repo that has it, the ones `@lumina-w/dev-standards`
  installs. Do not restore `settings.json` without the hooks; `restore.sh`
  installs both together.
- The hooks need `jq`, `git` and `python3` on the `PATH`.
