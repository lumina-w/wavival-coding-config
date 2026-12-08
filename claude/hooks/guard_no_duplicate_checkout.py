#!/usr/bin/env python3
"""PreToolUse/Bash guard: one folder per repo; parallel work goes in worktrees.

A repo lives in exactly one folder (its main checkout). Parallel work happens
in worktrees inside that folder, under `<repo>/.agents/worktrees/<name>`, the
same path for every agent (engineering-standards agent standard), never one
tool's own folder such as `.claude/worktrees/`. This guard denies the ways a
second copy of a repo's code gets created next to it:

- `git worktree add <path>` whose path is outside
  `<main checkout>/.agents/worktrees/`, such as a sibling `repo-dev` folder.
- `git clone` of a repo that already has a checkout in the destination's
  parent folder (same `origin`, compared as host/owner/name), or into a folder
  inside an existing checkout of that same repo.
- `cp -r|-R|-a`, `rsync` or `ditto` whose source is a repo checkout (a folder
  holding `.git`).

Paths are resolved statically through `cd`, `git -C`, subshells and
`bash -c` (lib/invocations.py for git; the same walk is not available for cp,
so a relative cp source is taken from the payload's cwd). Ask, never a silent
pass, when a worktree or clone destination cannot be resolved. A deny wins
over ask. No escape hatch.
"""
import json
import os
import re
import shlex
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.realpath(__file__))

WORKTREES = os.path.join(".agents", "worktrees")
WT_OPTS_WITH_VALUE = {"-b", "-B", "--orphan", "--reason"}
CLONE_OPTS_WITH_VALUE = {
    "-o", "--origin", "-b", "--branch", "-u", "--upload-pack", "--reference",
    "--reference-if-able", "--separate-git-dir", "--depth", "--shallow-since",
    "--shallow-exclude", "-j", "--jobs", "-c", "--config", "--filter",
    "--server-option", "--template", "--bundle-uri", "--ref-format",
}
COPY_TOOLS = {"cp", "rsync", "ditto"}


def decide(decision, reason):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": decision,
        "permissionDecisionReason": reason,
    }}))
    sys.exit(0)


def git(path, *args):
    try:
        out = subprocess.run(["git", "-C", path, *args], capture_output=True,
                             text=True, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return None
    return out.stdout.strip() if out.returncode == 0 else None


def main_checkout(path):
    """Main worktree root of the repo containing path, or None."""
    common = git(path, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if not common:
        return None
    common = os.path.realpath(common)
    if os.path.basename(common) == ".git":
        return os.path.dirname(common)
    return None  # bare repo or unusual layout


def repo_id(url):
    """host/owner/name of a remote URL, lowercased, without .git."""
    if not url:
        return None
    url = url.strip().rstrip("/")
    m = re.match(r"^[\w.+-]+@([^:]+):(.+)$", url)  # scp-like ssh
    if m:
        host, path = m.groups()
    else:
        m = re.match(r"^[a-z][a-z0-9+.-]*://(?:[^@/]+@)?([^/:]+)(?::\d+)?/(.+)$",
                     url, re.I)
        if not m:
            return os.path.realpath(url) if os.path.isdir(url) else None
        host, path = m.groups()
    path = re.sub(r"\.git$", "", path)
    return f"{host}/{path}".lower()


def norm(base, path):
    return os.path.normpath(os.path.join(base, os.path.expanduser(path)))


def positionals(args, with_value):
    out, i = [], 0
    while i < len(args):
        a = args[i]
        if a == "--":
            out.extend(args[i + 1:])
            break
        if a in with_value:
            i += 2
            continue
        if a.startswith("-"):
            i += 1
            continue
        out.append(a)
        i += 1
    return out


def check_worktree(call, asks):
    args = call.get("args") or []
    if not args or args[0] != "add":
        return
    pos = positionals(args[1:], WT_OPTS_WITH_VALUE)
    base = call.get("dir")
    if not pos or not base:
        asks.append("no se pudo resolver la ruta de este `git worktree add`")
        return
    root = main_checkout(base)
    if not root:
        asks.append("no se pudo resolver el repo de este `git worktree add`")
        return
    target = norm(base, pos[0])
    allowed = os.path.join(root, WORKTREES)
    if os.path.commonpath([target, allowed]) != allowed or target == allowed:
        decide("deny",
               f"Prohibido crear una carpeta paralela del repo ({target}). "
               f"Un repo tiene una sola carpeta; el trabajo en paralelo va en "
               f"un worktree dentro de ella: "
               f"git worktree add {os.path.join(allowed, '<nombre>')} <rama>.")


def check_clone(call, asks):
    pos = positionals(call.get("args") or [], CLONE_OPTS_WITH_VALUE)
    base = call.get("dir")
    if not pos:
        return
    url = pos[0]
    wanted = repo_id(url)
    if not base or not wanted:
        asks.append("no se pudo resolver el origen o el destino de este `git clone`")
        return
    if len(pos) > 1:
        dest = norm(base, pos[1])
    else:
        dest = norm(base, re.sub(r"\.git$", "", url.rstrip("/").split("/")[-1].split(":")[-1]))
    # Inside an existing checkout of the same repo.
    probe = dest
    while not os.path.isdir(probe) and probe != os.path.dirname(probe):
        probe = os.path.dirname(probe)
    inside = main_checkout(probe)
    if inside and repo_id(git(inside, "remote", "get-url", "origin")) == wanted:
        decide("deny", f"Prohibido clonar {url} dentro de su propia carpeta ({inside}). "
                       "Usa un worktree en .agents/worktrees/ de esa carpeta.")
    # A sibling checkout of the same repo next to the destination.
    parent = os.path.dirname(dest)
    try:
        entries = os.listdir(parent)
    except OSError:
        return
    for name in entries:
        sib = os.path.join(parent, name)
        if sib == dest or not os.path.exists(os.path.join(sib, ".git")):
            continue
        if repo_id(git(sib, "remote", "get-url", "origin")) == wanted:
            decide("deny",
                   f"Prohibido clonar {url} otra vez: ya existe su carpeta {sib}. "
                   f"Un repo tiene una sola carpeta; el trabajo en paralelo va en "
                   f"un worktree: git -C {sib} worktree add "
                   f"{os.path.join(sib, WORKTREES, '<nombre>')} <rama>.")


def copy_sources(tokens):
    """(tool, sources) of every recursive cp/rsync/ditto in a token list."""
    found, i = [], 0
    while i < len(tokens):
        tool = os.path.basename(tokens[i])
        if tool in COPY_TOOLS:
            j = i + 1
            args = []
            while j < len(tokens) and tokens[j] not in ("&&", "||", ";", "|", "&"):
                args.append(tokens[j])
                j += 1
            flags = "".join(a.lstrip("-") for a in args if a.startswith("-") and not a.startswith("--"))
            longs = [a for a in args if a.startswith("--")]
            recursive = (tool != "cp" or set(flags) & set("rRa")
                         or "--recursive" in longs or "--archive" in longs)
            pos = [a for a in args if not a.startswith("-")]
            if recursive and len(pos) >= 2:
                found.append((tool, pos[:-1]))
            i = j
        else:
            i += 1
    return found


def check_copies(cmd, cwd):
    try:
        lexer = shlex.shlex(cmd, posix=True, punctuation_chars=";&|")
        lexer.whitespace_split = True
        tokens = list(lexer)
    except ValueError:
        return
    # Unwrap bash -c / sh -c strings one level.
    for k, t in enumerate(tokens[:-2]):
        if os.path.basename(t) in ("bash", "sh", "zsh") and tokens[k + 1] == "-c":
            check_copies(tokens[k + 2], cwd)
    for tool, sources in copy_sources(tokens):
        for src in sources:
            path = norm(cwd, src.rstrip("/"))
            if os.path.exists(os.path.join(path, ".git")):
                decide("deny",
                       f"Prohibido copiar el repo {path} con {tool}: crearía otra "
                       f"carpeta con el mismo código. Usa un worktree: "
                       f"git -C {path} worktree add "
                       f"{os.path.join(path, WORKTREES, '<nombre>')} <rama>.")


def main():
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw)
        cmd = (payload.get("tool_input") or {}).get("command") or ""
        cwd = payload.get("cwd") or os.getcwd()
    except ValueError:
        cmd, cwd = raw, os.getcwd()
    if not cmd:
        return
    asks = []
    if "git" in cmd and ("worktree" in cmd or "clone" in cmd):
        proc = subprocess.run(
            [sys.executable, os.path.join(HERE, "lib", "invocations.py"), "--cwd", cwd],
            input=cmd, capture_output=True, text=True)
        try:
            parsed = json.loads(proc.stdout)
        except ValueError:
            parsed = {"ok": False}
        if not parsed.get("ok"):
            decide("ask", "No se pudo analizar este comando y menciona git worktree o "
                          "git clone. Confirma que no crea otra carpeta del mismo repo.")
        for call in parsed.get("calls", []):
            if call.get("tool") != "git":
                continue
            if call.get("sub") == "worktree":
                check_worktree(call, asks)
            elif call.get("sub") == "clone":
                check_clone(call, asks)
    if any(t in cmd for t in COPY_TOOLS):
        check_copies(cmd, cwd)
    if asks:
        decide("ask", f"{asks[0][0].upper()}{asks[0][1:]}. Confirma que no crea otra "
                      "carpeta del mismo repo fuera de .agents/worktrees/.")


if __name__ == "__main__":
    main()
