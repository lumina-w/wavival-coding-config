#!/usr/bin/env python3
"""Cross-reference a repo's changes against its documentation.

Answers two questions that otherwise cost a lot of exploration on every run:
which files changed in this piece of work, and which docs in this repo could
plausibly be describing them. Classifying the changes into signals (deps,
migrations, env, routes, ci) is what turns "read all the docs" into "check
these three claims".

Usage:
    docs_scan.py [--cwd PATH] [--base REF]
"""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

EXCLUDED_ROOTS = [Path.home() / "Projects" / "fluidattacks"]

DOC_PATTERNS = [
    r"(^|/)CLAUDE\.md$",
    r"(^|/)AGENTS\.md$",
    r"(^|/)README[^/]*$",
    r"(^|/)CONTRIBUTING[^/]*$",
    r"(^|/)ARCHITECTURE[^/]*$",
    r"(^|/)\.env\.example$",
    r"(^|/)\.env\.sample$",
    r"(^|/)\.env\.template$",
    r"^docs/.*\.(md|mdx|rst|adoc)$",
    r"(^|/)docs/.*\.(md|mdx|rst|adoc)$",
    r"^[^/]*\.md$",
]

SIGNAL_PATTERNS = {
    "deps": [
        r"(^|/)[^/]*requirements[^/]*\.(txt|in)$",
        r"(^|/)requirements/[^/]*\.(txt|in)$",
        r"(^|/)constraints[^/]*\.txt$",
        r"(^|/)pyproject\.toml$",
        r"(^|/)poetry\.lock$",
        r"(^|/)Pipfile(\.lock)?$",
        r"(^|/)package\.json$",
        r"(^|/)(package-lock\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lockb)$",
        r"(^|/)Gemfile(\.lock)?$",
        r"(^|/)go\.(mod|sum)$",
        r"(^|/)Cargo\.(toml|lock)$",
        r"(^|/)composer\.(json|lock)$",
    ],
    "migrations": [
        r"(^|/)migrations/.*\.(py|sql|ts|js)$",
        r"(^|/)migrate/.*\.sql$",
        r"(^|/)prisma/schema\.prisma$",
        r"(^|/)alembic/versions/.*\.py$",
    ],
    "models": [
        r"(^|/)models?\.py$",
        r"(^|/)models/.*\.(py|ts)$",
        r"(^|/)schema\.(py|ts|graphql|sql)$",
        r"(^|/)entities?/.*\.(ts|py)$",
    ],
    "routes": [
        r"(^|/)urls\.py$",
        r"(^|/)views\.py$",
        r"(^|/)viewsets?\.py$",
        r"(^|/)serializers\.py$",
        r"(^|/)routes?\.(ts|tsx|js|jsx|py)$",
        r"(^|/)router\.(ts|tsx|js|jsx)$",
        r"(^|/)(app|pages)/.*/(page|route|layout)\.(ts|tsx|js|jsx)$",
        r"(^|/)api/.*\.(ts|py)$",
    ],
    "env": [
        r"(^|/)settings\.py$",
        r"(^|/)settings/.*\.py$",
        r"(^|/)config\.(py|ts|js|json|toml|yaml|yml)$",
        r"(^|/)\.env\.(example|sample|template)$",
    ],
    "ci": [
        r"^\.github/workflows/.*\.ya?ml$",
        r"(^|/)Dockerfile[^/]*$",
        r"(^|/)docker-compose[^/]*\.ya?ml$",
        r"(^|/)Makefile$",
        r"(^|/)nginx[^/]*\.conf$",
        r"^\.gitlab-ci\.ya?ml$",
    ],
    "commands": [
        r"(^|/)package\.json$",
        r"(^|/)Makefile$",
        r"(^|/)justfile$",
        r"(^|/)manage\.py$",
        r"(^|/)pytest\.ini$",
        r"(^|/)(tox|setup)\.cfg$",
    ],
}


def git(args, cwd):
    try:
        out = subprocess.run(
            ["git", *args], cwd=cwd, capture_output=True, text=True, timeout=20
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if out.returncode != 0:
        return None
    return out.stdout


def is_excluded(path):
    try:
        resolved = Path(path).resolve()
    except OSError:
        return False
    for root in EXCLUDED_ROOTS:
        try:
            resolved.relative_to(root)
            return True
        except ValueError:
            continue
    return False


def matches_any(path, patterns):
    return any(re.search(p, path) for p in patterns)


def resolve_base(cwd, requested):
    """The ref this branch's work should be diffed against."""
    if requested:
        return requested
    head = git(["symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"], cwd)
    if head:
        return head.strip().replace("refs/remotes/", "")
    for candidate in ("origin/main", "origin/master", "main", "master"):
        if git(["rev-parse", "--verify", "--quiet", candidate], cwd):
            return candidate
    return None


def changed_files(cwd, base):
    """Everything this branch touched: committed since base, staged, unstaged, untracked."""
    paths = set()

    if base:
        merge_base = git(["merge-base", base, "HEAD"], cwd)
        if merge_base:
            out = git(["diff", "--name-only", merge_base.strip(), "HEAD"], cwd)
            if out:
                paths.update(out.split())

    for args in (
        ["diff", "--name-only", "HEAD"],
        ["diff", "--name-only", "--cached"],
        ["ls-files", "--others", "--exclude-standard"],
    ):
        out = git(args, cwd)
        if out:
            paths.update(out.split())

    return sorted(p for p in paths if p)


def repo_docs(cwd):
    out = git(["ls-files"], cwd)
    if not out:
        return []
    return sorted(p for p in out.split() if matches_any(p, DOC_PATTERNS))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cwd")
    parser.add_argument("--base", help="ref to diff against (default: origin/HEAD)")
    args = parser.parse_args()

    cwd = args.cwd or str(Path.cwd())

    root = git(["rev-parse", "--show-toplevel"], cwd)
    if not root:
        print(json.dumps({"error": "not a git repository", "cwd": cwd}))
        return 1
    root = root.strip()

    if is_excluded(root):
        print(json.dumps({"excluded": True, "repo_root": root}))
        return 2

    base = resolve_base(root, args.base)
    changed = changed_files(root, base)
    docs = repo_docs(root)

    signals = {}
    for name, patterns in SIGNAL_PATTERNS.items():
        hits = [p for p in changed if matches_any(p, patterns)]
        if hits:
            signals[name] = hits

    branch = git(["rev-parse", "--abbrev-ref", "HEAD"], root)

    payload = {
        "repo_root": root,
        "repo": Path(root).name,
        "branch": branch.strip() if branch else None,
        "base": base,
        "excluded": False,
        "changed_files": changed,
        "changed_docs": [p for p in changed if matches_any(p, DOC_PATTERNS)],
        "docs_in_repo": docs,
        "signals": signals,
    }
    print(json.dumps(payload, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
