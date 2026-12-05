#!/usr/bin/env python3
"""Delete local branches and worktrees whose work is already merged.

Runs as a Claude Code hook (SessionStart and UserPromptSubmit, throttled to
once every 12 hours per repo; PostToolUse after `gh pr merge`, unthrottled)
and by hand:

    cleanup_merged_branches.py [--force] [--dry-run] [PATH]

Scope: the git repo that contains the session cwd. When the cwd is not inside
a repo (a folder that groups several repos), every repo up to three levels
below it.

A branch counts as merged only when one of these holds:
  - a merged PR from that branch into the integration branch (origin/dev,
    else the remote's default branch) has the branch tip as its head, or
    contains it (the local branch is behind what was merged);
  - its upstream is gone after `git fetch --prune` and its changes are already
    in the integration branch (fast-forward or squash-equivalent).
A branch with commits after the merge, a dirty or locked worktree, and the
worktree the session runs inside are never touched; they are reported instead.

For each merged branch: remove its linked worktree (`git worktree remove`,
never forced), or switch the main worktree to the integration branch, then
`git branch -D`, then delete the remote branch if it still points at the
merged commit. `git worktree prune` drops worktrees whose folder is gone.

Disable with CLAUDE_BRANCH_CLEANUP=0.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path

THROTTLE_SECONDS = 12 * 3600
STAMP_NAME = "claude-branch-cleanup.stamp"
PROTECTED = {"dev", "stg", "staging", "main", "master", "trunk", "develop", "production", "prod"}
SCAN_DEPTH = 3
SKIP_DIRS = {"node_modules", ".venv", "venv", "dist", "build", ".git", "vendor", "coverage"}
FETCH_TIMEOUT = 30


def run(args: list[str], cwd: Path | str, timeout: int = 30) -> subprocess.CompletedProcess:
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0", LC_ALL="C")
    try:
        return subprocess.run(args, cwd=cwd, capture_output=True, text=True, timeout=timeout, env=env)
    except (subprocess.TimeoutExpired, FileNotFoundError, NotADirectoryError) as exc:
        return subprocess.CompletedProcess(args, 124, "", str(exc))


def git(cwd: Path | str, *args: str, timeout: int = 30) -> subprocess.CompletedProcess:
    return run(["git", *args], cwd, timeout)


def inside(child: Path, parent: Path) -> bool:
    try:
        child.resolve().relative_to(parent.resolve())
        return True
    except ValueError:
        return False


@dataclass
class Worktree:
    path: Path
    branch: str | None
    main: bool
    locked: bool
    prunable: bool


@dataclass
class Report:
    repo: Path
    done: list[str] = field(default_factory=list)
    skipped: list[str] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)


class Repo:
    def __init__(self, top: Path, session_cwd: Path, dry_run: bool):
        self.top = top
        self.session_cwd = session_cwd
        self.dry_run = dry_run
        self.report = Report(top)
        self.remote = ""
        self.integration = ""

    def g(self, *args: str, cwd: Path | None = None, timeout: int = 30) -> subprocess.CompletedProcess:
        return git(cwd or self.top, *args, timeout=timeout)

    def ok(self, *args: str, cwd: Path | None = None) -> str | None:
        res = self.g(*args, cwd=cwd)
        return res.stdout.strip() if res.returncode == 0 else None

    def act(self, description: str, *args: str, cwd: Path | None = None, timeout: int = 30) -> bool:
        if self.dry_run:
            self.report.done.append(f"[dry-run] {description}")
            return True
        res = self.g(*args, cwd=cwd, timeout=timeout)
        if res.returncode != 0:
            err = (res.stderr or res.stdout).strip().splitlines()
            self.report.errors.append(f"{description}: {err[-1] if err else 'failed'}")
            return False
        self.report.done.append(description)
        return True

    def pick_remote(self) -> bool:
        remotes = (self.ok("remote") or "").split()
        if not remotes:
            return False
        self.remote = "origin" if "origin" in remotes else remotes[0]
        return True

    def pick_integration(self) -> bool:
        if self.ok("show-ref", "--verify", "--quiet", f"refs/remotes/{self.remote}/dev") is not None:
            self.integration = "dev"
            return True
        head = self.ok("symbolic-ref", "-q", f"refs/remotes/{self.remote}/HEAD")
        if head:
            self.integration = head.split("/", 3)[-1]
            return True
        for name in ("main", "master"):
            if self.ok("show-ref", "--verify", "--quiet", f"refs/remotes/{self.remote}/{name}") is not None:
                self.integration = name
                return True
        return False

    def worktrees(self) -> list[Worktree]:
        raw = self.ok("worktree", "list", "--porcelain") or ""
        result: list[Worktree] = []
        for block in raw.split("\n\n"):
            lines = block.strip().splitlines()
            if not lines:
                continue
            path = Path(lines[0].split(" ", 1)[1])
            branch = next((l.split(" ", 1)[1].removeprefix("refs/heads/") for l in lines if l.startswith("branch ")), None)
            result.append(Worktree(
                path=path,
                branch=branch,
                main=not result,
                locked=any(l.startswith("locked") for l in lines),
                prunable=any(l.startswith("prunable") for l in lines),
            ))
        return result

    def merged_pr_heads(self) -> dict[str, set[str]]:
        res = run(
            ["gh", "pr", "list", "--state", "merged", "--base", self.integration, "--limit", "500",
             "--json", "headRefName,headRefOid,isCrossRepository"],
            self.top, timeout=40,
        )
        heads: dict[str, set[str]] = {}
        if res.returncode != 0:
            return heads
        try:
            for pr in json.loads(res.stdout or "[]"):
                if not pr.get("isCrossRepository"):
                    heads.setdefault(pr["headRefName"], set()).add(pr["headRefOid"])
        except (json.JSONDecodeError, KeyError):
            pass
        return heads

    def is_ancestor(self, a: str, b: str) -> bool:
        return self.g("merge-base", "--is-ancestor", a, b).returncode == 0

    def squash_equivalent(self, tip: str, base: str) -> bool:
        mb = self.ok("merge-base", tip, base)
        tree = self.ok("rev-parse", f"{tip}^{{tree}}")
        if not mb or not tree:
            return False
        tmp = self.ok("commit-tree", tree, "-p", mb, "-m", "squash probe")
        if not tmp:
            return False
        cherry = self.ok("cherry", base, tmp) or ""
        return cherry.startswith("-")

    def merged(self, name: str, tip: str, gone: bool, pr_heads: dict[str, set[str]]) -> tuple[bool, str]:
        base = f"{self.remote}/{self.integration}"
        oids = pr_heads.get(name)
        if oids:
            if tip in oids or any(self.is_ancestor(tip, oid) for oid in oids):
                return True, "merged PR"
            return False, "has commits after its PR was merged"
        if gone:
            if self.is_ancestor(tip, base) or self.squash_equivalent(tip, base):
                return True, "upstream gone, changes in " + base
            return False, "upstream gone but changes not in " + base
        return False, ""

    def cleanup(self) -> Report:
        rep = self.report
        if not self.pick_remote():
            return rep
        for _ in range(3):
            fetch = self.g("fetch", "--prune", "--quiet", self.remote, timeout=FETCH_TIMEOUT)
            if fetch.returncode == 0:
                break
            time.sleep(2)
        else:
            rep.errors.append(f"git fetch {self.remote} failed, nothing cleaned (stale refs are not trusted)")
            return rep
        if not self.pick_integration():
            return rep
        protected = PROTECTED | {self.integration}

        if not self.dry_run:
            self.g("worktree", "prune")
        wts = self.worktrees()
        by_branch = {w.branch: w for w in wts if w.branch and not w.prunable}
        pr_heads = self.merged_pr_heads()

        refs = self.ok("for-each-ref", "refs/heads", "--format=%(refname:short)\t%(objectname)\t%(upstream:track)") or ""
        for line in refs.splitlines():
            name, tip, track = (line.split("\t") + ["", ""])[:3]
            if name in protected:
                continue
            is_merged, why = self.merged(name, tip, track == "[gone]", pr_heads)
            if not is_merged:
                if why:
                    rep.skipped.append(f"{name}: {why}")
                continue
            wt = by_branch.get(name)
            if wt and not self.release_worktree(wt, name):
                continue
            if not self.act(f"deleted branch {name} ({why})", "branch", "-D", name):
                continue
            self.delete_remote(name, tip, pr_heads.get(name, set()))
        return rep

    def release_worktree(self, wt: Worktree, name: str) -> bool:
        rep = self.report
        if wt.locked:
            rep.skipped.append(f"{name}: worktree {wt.path} is locked")
            return False
        dirty = self.ok("status", "--porcelain", cwd=wt.path)
        if dirty is None or dirty:
            rep.skipped.append(f"{name}: worktree {wt.path} has uncommitted changes")
            return False
        if wt.main:
            if not self.act(f"switched {wt.path} to {self.integration}", "switch", "--quiet", self.integration, cwd=wt.path):
                return False
            self.g("merge", "--ff-only", "--quiet", f"{self.remote}/{self.integration}", cwd=wt.path)
            return True
        if inside(self.session_cwd, wt.path):
            rep.skipped.append(f"{name}: this session runs inside {wt.path}")
            return False
        return self.act(f"removed worktree {wt.path}", "worktree", "remove", str(wt.path))

    def delete_remote(self, name: str, tip: str, pr_oids: set[str]) -> None:
        remote_sha = self.ok("rev-parse", "--verify", "-q", f"refs/remotes/{self.remote}/{name}")
        if not remote_sha:
            return
        if remote_sha != tip and remote_sha not in pr_oids:
            self.report.skipped.append(f"{self.remote}/{name}: remote has commits that were not merged")
            return
        self.act(f"deleted {self.remote}/{name}", "push", "--quiet", self.remote, "--delete", name, timeout=FETCH_TIMEOUT)


def find_repos(cwd: Path) -> list[Path]:
    top = git(cwd, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if top.returncode == 0:
        common = Path(top.stdout.strip())
        main = common.parent if common.name == ".git" else Path(git(cwd, "rev-parse", "--show-toplevel").stdout.strip())
        return [main]
    if cwd.resolve() in (Path.home().resolve(), Path("/")):
        return []
    repos: list[Path] = []

    def walk(d: Path, depth: int) -> None:
        if depth > SCAN_DEPTH:
            return
        try:
            entries = sorted(p for p in d.iterdir() if p.is_dir() and not p.is_symlink())
        except OSError:
            return
        for p in entries:
            if p.name in SKIP_DIRS:
                continue
            if (p / ".git").is_dir():
                repos.append(p)
            else:
                walk(p, depth + 1)

    walk(cwd, 1)
    return repos


def throttled(repo: Path) -> bool:
    common = git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir").stdout.strip()
    if not common:
        return True
    stamp = Path(common) / STAMP_NAME
    try:
        if time.time() - stamp.stat().st_mtime < THROTTLE_SECONDS:
            return True
    except OSError:
        pass
    try:
        stamp.touch()
    except OSError:
        pass
    return False


def cleanup(cwd: Path, force: bool, dry_run: bool) -> list[Report]:
    repos = find_repos(cwd)
    if not force and not dry_run:
        repos = [r for r in repos if not throttled(r)]
    if not repos:
        return []
    with ThreadPoolExecutor(max_workers=4) as pool:
        return list(pool.map(lambda r: Repo(r, cwd, dry_run).cleanup(), repos))


def summary(reports: list[Report], verbose: bool) -> str:
    lines: list[str] = []
    for rep in reports:
        items = rep.done + [f"error: {e}" for e in rep.errors]
        if verbose:
            items += [f"kept: {s}" for s in rep.skipped]
        if items:
            lines.append(f"{rep.repo}:")
            lines += [f"  - {i}" for i in items]
    return "\n".join(lines)


def hook_main() -> int:
    try:
        payload = json.load(sys.stdin)
    except (json.JSONDecodeError, ValueError):
        payload = {}
    event = payload.get("hook_event_name", "")
    cwd = Path(payload.get("cwd") or os.getcwd())
    force = event == "PostToolUse"
    text = summary(cleanup(cwd, force=force, dry_run=False), verbose=False)
    if not text:
        return 0
    message = "Merged branch cleanup:\n" + text
    out: dict = {"systemMessage": message}
    if event in ("SessionStart", "UserPromptSubmit", "PostToolUse"):
        out["hookSpecificOutput"] = {"hookEventName": event, "additionalContext": message}
    print(json.dumps(out))
    return 0


def main() -> int:
    if os.environ.get("CLAUDE_BRANCH_CLEANUP") == "0":
        return 0
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("path", nargs="?", help="repo or folder of repos (default: cwd)")
    parser.add_argument("--hook", action="store_true", help="read a Claude Code hook payload from stdin")
    parser.add_argument("--force", action="store_true", help="ignore the 12 hour throttle")
    parser.add_argument("--dry-run", action="store_true", help="report what would be deleted")
    args = parser.parse_args()
    if args.hook:
        return hook_main()
    cwd = Path(args.path or os.getcwd())
    text = summary(cleanup(cwd, force=args.force, dry_run=args.dry_run), verbose=True)
    print(text or "Nothing to clean.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
