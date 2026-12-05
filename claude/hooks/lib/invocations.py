#!/usr/bin/env python3
"""List the `git` and `gh pr merge` invocations found in a shell command.

Reads the command on stdin and prints one JSON document:

    {"ok": true, "calls": [...], "heredocs": [...]}
    {"ok": false}                       # the command could not be tokenized

Each call carries the directory it would run in, resolved statically through
`cd`, `pushd`, `git -C`, subshells and `bash -c` / `eval` strings (`null` when it
cannot be known without running the shell: variables, globs, `cd -`,
GIT_DIR, --git-dir). Nothing is executed.

Comments, heredoc bodies and redirections are removed before tokenizing, so a
`cat <<EOF` that merely documents `git checkout -b X` is not an invocation.
Heredoc bodies are returned separately: they are the message of
`git commit -F - <<EOF`.

Per-subcommand fields:
  commit    messages (every -m value), message_file, all, amend, paths,
            prior_adds (the `git add` calls earlier in the same command)
  add       paths, whole, tracked_only, dry
  push      remote, refspecs, delete, tags, all_refs, dry
  checkout / switch / branch / worktree
            creates (branch names created or renamed to), unsure
  gh pr merge
            target, repo, squash

Usage: invocations.py [--cwd DIR] < command
"""
import json
import os
import re
import sys

sys.dont_write_bytecode = True

from commit_messages import (  # noqa: E402
    GLOBAL_WITH_VALUE,
    LONG_WITH_VALUE,
    SEPARATOR,
    SHELLS,
    SHORT_GLUED_ONLY,
    SHORT_WITH_VALUE,
    tokenize,
)

# Commands whose words are data, not commands: `echo git push` runs nothing.
DATA_COMMANDS = {"echo", "printf", "grep", "egrep", "fgrep", "rg", "ag", "sed", "awk",
                 "cat", "head", "tail", "less", "man", "which", "type", "wc", "diff",
                 "cut", "sort", "tr", "tee", "test", "[", "[["}
ASSIGNMENT = re.compile(r"^[A-Za-z_]\w*=")
HEREDOC_OPEN = re.compile(r"<<(-?)[ \t]*(?:'([^']*)'|\"([^\"]*)\"|\\?([A-Za-z_]\w*))")
WORD_END = " \t\r\n;&|()<>"
DYNAMIC = re.compile(r"[$`*?\[{]")


def skip_word(script, i):
    """Index just past the shell word that starts at i, quotes respected."""
    n = len(script)
    while i < n:
        c = script[i]
        if c in "'\"":
            j = script.find(c, i + 1)
            i = n if j < 0 else j + 1
        elif c == "\\" and i + 1 < n:
            i += 2
        elif c in WORD_END:
            break
        else:
            i += 1
    return i


def preprocess(script):
    """Drop comments, redirections and heredoc bodies; return (script, bodies)."""
    out = []
    bodies = []
    pending = []
    quote = None
    i = 0
    n = len(script)
    while i < n:
        c = script[i]
        if quote:
            if quote == '"' and c == "\\" and i + 1 < n:
                out.append(script[i:i + 2])
                i += 2
                continue
            if c == quote:
                quote = None
            out.append(c)
            i += 1
            continue
        if c == "\\" and i + 1 < n:
            out.append(" " if script[i + 1] == "\n" else script[i:i + 2])
            i += 2
            continue
        if c in "'\"":
            quote = c
            out.append(c)
            i += 1
            continue
        if c == "#" and (i == 0 or script[i - 1] in " \t\n;&|("):
            j = script.find("\n", i)
            i = n if j < 0 else j
            continue
        if c == "<" and script.startswith("<<", i) and not script.startswith("<<<", i):
            match = HEREDOC_OPEN.match(script, i)
            if match:
                delimiter = next(g for g in match.groups()[1:] if g is not None)
                pending.append((match.group(1) == "-", delimiter))
                i = match.end()
                continue
        if c in "<>" and not script.startswith(("<(", ">("), i):
            j = i + 1
            if script.startswith("<<<", i):
                j = i + 3
            elif script.startswith(">>", i):
                j = i + 2
            if j < n and script[j] in "&|":
                j += 1
            while j < n and script[j] in " \t":
                j += 1
            text = "".join(out)
            digits = re.search(r"(?:^|(?<=[\s;&|()]))\d+$", text)
            if digits:
                out = [text[:digits.start()]]
            i = skip_word(script, j)
            continue
        if c == "\n" and pending:
            out.append("\n")
            i += 1
            for dash, delimiter in pending:
                body = []
                while i < n:
                    j = script.find("\n", i)
                    j = n if j < 0 else j
                    line = script[i:j]
                    i = min(j + 1, n)
                    if (line.lstrip("\t") if dash else line) == delimiter:
                        break
                    body.append(line)
                bodies.append("\n".join(body))
            pending = []
            continue
        out.append(c)
        i += 1
    return "".join(out), bodies


def resolve(base, path):
    """Absolute path for `path` relative to `base`, or None when unknowable."""
    if path is None or path in ("", "-"):
        return None
    if path == "~" or path.startswith("~/"):
        path = os.path.expanduser("~") + path[1:]
    elif path.startswith("~"):
        return None
    if DYNAMIC.search(path):
        return None
    if not path.startswith("/"):
        if not base:
            return None
        path = base + "/" + path
    return os.path.normpath(path)


def command_end(tokens, start):
    end = start
    while end < len(tokens) and not SEPARATOR.match(tokens[end]):
        end += 1
    return end


def short_chars(arg):
    return arg[1:] if arg.startswith("-") and not arg.startswith("--") else ""


def dynamic(value):
    return bool(DYNAMIC.search(value))


def parse_commit(args):
    messages, message_file = [], None
    all_files = amend = False
    paths = []
    i = 0
    while i < len(args):
        arg = args[i]
        if arg == "--":
            paths += args[i + 1:]
            break
        if arg.startswith("--"):
            name, eq, value = arg.partition("=")
            if len(name) >= 4 and "--message".startswith(name):
                if eq:
                    messages.append(value)
                elif i + 1 < len(args):
                    i += 1
                    messages.append(args[i])
            elif name == "--file":
                if eq:
                    message_file = value
                elif i + 1 < len(args):
                    i += 1
                    message_file = args[i]
            elif name == "--all":
                all_files = True
            elif name == "--amend":
                amend = True
            elif name in LONG_WITH_VALUE and not eq:
                i += 1
        elif arg.startswith("-") and len(arg) > 1:
            for pos in range(1, len(arg)):
                char = arg[pos]
                rest = arg[pos + 1:]
                if char in "mF":
                    value = rest
                    if not value and i + 1 < len(args):
                        i += 1
                        value = args[i]
                    if char == "m":
                        messages.append(value)
                    else:
                        message_file = value
                    break
                if char == "a":
                    all_files = True
                    continue
                if char in SHORT_WITH_VALUE:
                    if not rest:
                        i += 1
                    break
                if char in SHORT_GLUED_ONLY:
                    break
        else:
            paths.append(arg)
        i += 1
    return {"messages": messages, "message_file": message_file, "all": all_files,
            "amend": amend, "paths": paths}


def parse_add(args):
    paths, flags, short = [], [], set()
    rest = False
    for arg in args:
        if rest or not arg.startswith("-") or arg == "-":
            paths.append(arg)
        elif arg == "--":
            rest = True
        elif arg.startswith("--"):
            flags.append(arg.partition("=")[0])
        else:
            short |= set(short_chars(arg))
    every = bool({"-A", "-u"} & set(flags) or {"--all", "--update"} & set(flags)
                 or short & {"A", "u"})
    return {"paths": paths, "whole": every and not paths,
            "tracked_only": "--update" in flags or "u" in short,
            "dry": "--dry-run" in flags or "n" in short}


PUSH_WITH_VALUE = {"--repo", "--push-option", "--receive-pack", "--exec"}


def parse_push(args):
    positional, flags, short = [], [], set()
    i = 0
    while i < len(args):
        arg = args[i]
        if arg == "--":
            positional += args[i + 1:]
            break
        if arg.startswith("--"):
            name, eq, _ = arg.partition("=")
            flags.append(name)
            if name in PUSH_WITH_VALUE and not eq:
                i += 1
        elif arg.startswith("-") and len(arg) > 1:
            chars = short_chars(arg)
            short |= set(chars)
            if "o" in chars and chars.endswith("o"):
                i += 1
        else:
            positional.append(arg)
        i += 1
    return {"remote": positional[0] if positional else None,
            "refspecs": positional[1:],
            "delete": "--delete" in flags or "d" in short,
            "tags": "--tags" in flags,
            "all_refs": bool({"--all", "--mirror"} & set(flags)),
            "dry": "--dry-run" in flags or "n" in short}


# `git branch` flags that make it a listing, deletion or config command.
BRANCH_NO_CREATE_LONG = {
    "--delete", "--list", "--show-current", "--all", "--remotes", "--verbose",
    "--contains", "--no-contains", "--merged", "--no-merged", "--points-at",
    "--set-upstream-to", "--unset-upstream", "--edit-description", "--column",
    "--no-column", "--sort", "--format", "--abbrev", "--no-abbrev", "--ignore-case",
}
BRANCH_NEUTRAL_LONG = {
    "--force", "--track", "--no-track", "--create-reflog", "--quiet", "--color",
    "--no-color", "--recurse-submodules", "--no-recurse-submodules", "--omit-empty",
}
BRANCH_NO_CREATE_SHORT = set("dDlarvu")
BRANCH_NEUTRAL_SHORT = set("fqt")


def parse_branch(args):
    """Branch names `git branch` would create, and whether that is uncertain."""
    positional, moving, unsure = [], False, False
    listing = False
    rest = False
    for arg in args:
        if rest or not arg.startswith("-") or arg == "-":
            positional.append(arg)
        elif arg == "--":
            rest = True
        elif arg.startswith("--"):
            name = arg.partition("=")[0]
            if name in ("--move", "--copy"):
                moving = True
            elif name in BRANCH_NO_CREATE_LONG:
                listing = True
            elif name not in BRANCH_NEUTRAL_LONG:
                unsure = True
        else:
            for char in short_chars(arg):
                if char in "mMcC":
                    moving = True
                elif char in BRANCH_NO_CREATE_SHORT:
                    listing = True
                elif char not in BRANCH_NEUTRAL_SHORT:
                    unsure = True
    if listing or not positional:
        return [], unsure
    return ([positional[-1]] if moving else [positional[0]]), unsure


def parse_create_option(args, long_names, short_chars_):
    """Values of the branch-creating options of checkout / switch / worktree add."""
    names, unsure = [], False
    i = 0
    while i < len(args):
        arg = args[i]
        if arg == "--":
            break
        if arg.startswith("--"):
            name, eq, value = arg.partition("=")
            if name in long_names:
                if eq:
                    names.append(value)
                elif i + 1 < len(args):
                    i += 1
                    names.append(args[i])
                else:
                    unsure = True
        elif arg.startswith("-") and len(arg) > 1:
            for pos in range(1, len(arg)):
                if arg[pos] in short_chars_:
                    value = arg[pos + 1:]
                    if not value and i + 1 < len(args):
                        i += 1
                        value = args[i]
                    if value:
                        names.append(value)
                    else:
                        unsure = True
                    break
        i += 1
    return names, unsure


def creation(sub, args):
    if sub == "checkout":
        names, unsure = parse_create_option(args, {"--orphan"}, "bB")
    elif sub == "switch":
        names, unsure = parse_create_option(
            args, {"--orphan", "--create", "--force-create"}, "cC")
    elif sub == "branch":
        names, unsure = parse_branch(args)
    elif sub == "worktree" and args and args[0] == "add":
        names, unsure = parse_create_option(args[1:], set(), "bB")
    else:
        return None
    static = [name for name in names if not dynamic(name)]
    return {"creates": static, "unsure": unsure or len(static) != len(names)}


def parse_gh_merge(args):
    positional, squash, repo = [], False, None
    i = 0
    while i < len(args):
        arg = args[i]
        if arg.startswith("--"):
            name, eq, value = arg.partition("=")
            if name == "--squash":
                squash = True
            elif name == "--repo":
                repo = value if eq else (args[i + 1] if i + 1 < len(args) else None)
                i += 0 if eq else 1
            elif name in ("--body", "--body-file", "--subject", "--author-email",
                          "--match-head-commit") and not eq:
                i += 1
        elif arg.startswith("-") and len(arg) > 1:
            for pos in range(1, len(arg)):
                char = arg[pos]
                if char == "s":
                    squash = True
                elif char in "bFtAR":
                    value = arg[pos + 1:]
                    if not value:
                        i += 1
                        value = args[i] if i < len(args) else None
                    if char == "R":
                        repo = value
                    break
        else:
            positional.append(arg)
        i += 1
    return {"target": positional[0] if positional else None, "repo": repo,
            "squash": squash}


def parse_git(tokens, i, cwd_dir, env_repo):
    """Call record for the `git` word at tokens[i], or None when it has no subcommand."""
    n = len(tokens)
    gdir = None if env_repo else cwd_dir
    gopts = []
    j = i + 1
    while j < n and tokens[j].startswith("-"):
        option = tokens[j]
        if option == "-C":
            gdir = resolve(gdir, tokens[j + 1] if j + 1 < n else None)
            j += 2
        elif option == "-c":
            if j + 1 < n:
                gopts += ["-c", tokens[j + 1]]
            j += 2
        elif option in ("--git-dir", "--work-tree"):
            gdir = None
            j += 2
        elif option.startswith(("--git-dir=", "--work-tree=")):
            gdir = None
            j += 1
        elif option in GLOBAL_WITH_VALUE:
            j += 2
        else:
            j += 1
    if j >= n or SEPARATOR.match(tokens[j]):
        return None, j
    end = command_end(tokens, j + 1)
    sub, args = tokens[j], tokens[j + 1:end]
    call = {"tool": "git", "sub": sub, "args": args, "gopts": gopts, "dir": gdir}
    if sub == "commit":
        call.update(parse_commit(args))
    elif sub == "add":
        call.update(parse_add(args))
    elif sub == "push":
        call.update(parse_push(args))
    else:
        found = creation(sub, args)
        if found:
            call.update(found)
    return call, end


def walk(tokens, start_dir, depth, calls, state):
    current = start_dir
    stack = []
    env_repo = False
    at_start = True
    head = None
    i = 0
    while i < len(tokens):
        token = tokens[i]
        if SEPARATOR.match(token):
            for char in token:
                if char == "(":
                    stack.append(current)
                elif char == ")" and stack:
                    current = stack.pop()
            env_repo = False
            at_start = True
            head = None
            i += 1
            continue
        was_start, at_start = at_start, False
        if was_start and ASSIGNMENT.match(token):
            env_repo = env_repo or token.startswith(("GIT_DIR=", "GIT_WORK_TREE="))
            at_start = True
            i += 1
            continue
        if was_start:
            head = token.rsplit("/", 1)[-1]
        if head in DATA_COMMANDS:
            i += 1
            continue
        if was_start and token in ("cd", "pushd"):
            j = i + 1
            while j < len(tokens) and tokens[j] in ("-P", "-L", "-e", "-@", "--"):
                j += 1
            arg = None if j >= len(tokens) or SEPARATOR.match(tokens[j]) else tokens[j]
            current = resolve(current, "~" if arg is None else arg)
        elif was_start and token == "popd":
            current = None
        is_shell_c = re.fullmatch(r"-[A-Za-z]*c", token) and any(
            t.rsplit("/", 1)[-1] in SHELLS for t in tokens[max(0, i - 3):i])
        if depth < 3 and (token == "eval" or is_shell_c) and i + 1 < len(tokens):
            try:
                inner, bodies = preprocess(tokens[i + 1])
                state["heredocs"] += bodies
                walk(tokenize(inner), current, depth + 1, calls, state)
            except ValueError:
                state["ok"] = False
            i += 2
            continue
        base = token.rsplit("/", 1)[-1]
        if base == "git":
            call, end = parse_git(tokens, i, current, env_repo)
            if call:
                calls.append(call)
                i = end
                continue
        elif base == "gh" and tokens[i + 1:i + 3] == ["pr", "merge"]:
            end = command_end(tokens, i + 3)
            args = tokens[i + 3:end]
            call = {"tool": "gh", "sub": "pr merge", "args": args, "gopts": [],
                    "dir": current}
            call.update(parse_gh_merge(args))
            calls.append(call)
            i = end
            continue
        i += 1


def main():
    start = os.getcwd()
    argv = sys.argv[1:]
    if "--cwd" in argv and argv.index("--cwd") + 1 < len(argv):
        start = argv[argv.index("--cwd") + 1]
    state = {"ok": True, "heredocs": []}
    calls = []
    try:
        script, bodies = preprocess(sys.stdin.read())
        state["heredocs"] += bodies
        walk(tokenize(script), start, 0, calls, state)
    except ValueError:
        state["ok"] = False
    for index, call in enumerate(calls):
        if call["tool"] == "git" and call["sub"] == "commit":
            call["prior_adds"] = [c for c in calls[:index]
                                  if c["tool"] == "git" and c["sub"] == "add"]
            call["heredocs"] = state["heredocs"]
    json.dump({"ok": state["ok"], "calls": calls, "heredocs": state["heredocs"]},
              sys.stdout)


if __name__ == "__main__":
    main()
