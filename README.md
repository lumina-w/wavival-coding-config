# wavival-coding-config

Versioned backup of the global Claude Code configuration (`~/.claude/`), so it
survives a machine change.

## What is tracked

| Path in this repo | Restored to | How |
|---|---|---|
| `claude/CLAUDE.md` | `~/.claude/CLAUDE.md` | symlink |
| `claude/hooks/` (2 scripts) | `~/.claude/hooks/` | symlink (whole directory) |
| `claude/skills/docs-sync/` | `~/.claude/skills/docs-sync/` | symlink (one per skill) |
| `claude/settings.json` | `~/.claude/settings.json` | **copy, not a symlink** |
| `restore.sh` | n/a | installs everything above |
| `sync-settings.sh` | n/a | diffs the live `settings.json` against the copy here |

The two hooks are `guard_branch_scoped_git.sh` and `docs_sync_reminder.py`.
`guard_protected_commit.sh` and `guard_merge_confirmation.sh` were retired:
`@lumina-w/dev-standards`, installed in each repo, replaces them. `docs-sync` is the only
custom skill. There were no custom slash commands or subagents when this repo
was created.

`.gitignore` is a whitelist: everything not listed in the table is ignored, and
`*.local.json` and `*.bak` are ignored even inside tracked directories.

## What is left out on purpose, and why

| Left out | Why |
|---|---|
| `settings.local.json` | Per-machine by design. It holds approvals, identities and absolute paths of the machine it came from. See the warning below. |
| `plans/` | Generated planning notes. They contain paths and details of specific projects. |
| `plugins/` | Installed plugin code and marketplace caches. It is reproducible: the plugins are declared in `settings.json` (`enabledPlugins`). |
| `.credentials.json`, `~/.claude.json` | OAuth tokens for Claude and every MCP server, plus account and machine identity. Never store these in a repo. |
| `history.jsonl`, `projects/`, `sessions/`, `session-env/`, `file-history/`, `paste-cache/`, `shell-snapshots/`, `backups/`, `cache/` | Conversation transcripts and runtime state. They can contain pasted secrets and are huge. |
| `skills/synced/` | Skills that Claude syncs from your account. They are not yours to version. |
| `CLAUDE.md.bak` and other `*.bak` | Stale copies. |

`settings.json` was also pruned before it was versioned: only generic `allow`
rules were kept, and everything tied to a project, an employer, a machine, an
email or a credential was dropped. Claude Code asks again when it needs a rule
that is not here.

> **Warning about `settings.local.json`:** it is not in this repo and must
> never be copied from another machine. Review or regenerate it by hand on each
> new machine. A copied file can carry approvals you never gave here and paths
> that do not exist. Claude Code recreates it as you approve prompts.

## Restore on a new machine

```bash
git clone <repo-url> ~/wavival-coding-config
~/wavival-coding-config/restore.sh --dry-run   # review what would happen
~/wavival-coding-config/restore.sh
```

The repo must live at `~/wavival-coding-config`, because the symlinks point to it.
Restart Claude Code afterwards. Credentials are not stored here, so
authenticate again and reinstall any plugin that did not come back on its own
(`/plugin`).

### If `~/.claude/` already has content

`restore.sh` never overwrites. Anything already at a destination
(`CLAUDE.md`, `hooks/`, `skills/docs-sync/`, `settings.json`) is moved to
`~/.claude-dotfiles-backup/<timestamp>/` first, with the same relative layout.
Only the paths above are touched: the rest of `~/.claude/` (including
`skills/synced/`) stays where it is. Links that already point at this repo and
a `settings.json` that is already identical are skipped, so re-running is safe.

To undo, remove the symlinks and move the backed-up files back.

## Manual restore (what `restore.sh` does)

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

## `settings.json` is a copy, not a link

Claude Code writes to `settings.json` whenever you approve "always allow". Through
a symlink those entries, with their absolute paths and any emails, would land
straight in this repo's working tree. A copy keeps them local until you decide.

Nothing is rewritten when the copy is installed. Hook commands use a literal
`$HOME`, which the shell that runs them expands, and permission rules use
`~/`, the documented home-relative syntax.

To see what changed on this machine before committing:

```bash
~/wavival-coding-config/sync-settings.sh
```

It only prints a diff (exit 0 identical, 1 different) and warns about new lines
that look sensitive or machine-specific. It never writes anything. To adopt a
change, edit `claude/settings.json` by hand, then review `git diff`.

## Keeping the rest up to date

`CLAUDE.md`, `hooks/` and `skills/docs-sync/` are symlinks, so editing them in
`~/.claude/` already edits this repo. A new skill under `~/.claude/skills/` is
not picked up automatically: move it into `claude/skills/` and re-run
`restore.sh`.

## Things to know

- `git push *`, `git config *` and `git merge *` are allowed in `settings.json`.
  The real barrier is the hooks: `guard_branch_scoped_git.sh` here and, in
  each repo, the ones `@lumina-w/dev-standards` installs. So do not restore
  `settings.json` without them. `restore.sh` installs this repo's hooks
  together with it.
- `autoMode.environment` in `settings.json` still lists the `.env` paths and
  the trusted repo of one specific project. Adjust it for the projects on each
  machine.
