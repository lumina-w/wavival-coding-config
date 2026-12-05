#!/usr/bin/env python3
"""Print the subject line of every inline commit message found in a shell
command read from stdin, each terminated by a NUL byte.

A commit counts as inline when it carries -m / --message with a value that can
be read without running the shell: quoted text, or the `$(cat <<'EOF' ...)`
heredoc pattern. Commits that open an editor, read a file (-F), reuse a message
(-C, -c), or whose message is built by the shell ($VAR, $(...), backticks) print
nothing: the git commit-msg hook is the one that sees those.

Nothing is executed. If the command cannot be tokenized (for example unbalanced
quotes) nothing is printed.
"""
import re
import shlex
import sys

SHELLS = {"bash", "sh", "zsh", "dash", "ksh"}
SEPARATOR = re.compile(r"^[;&|()\n]+$")
# `git` global options that take their value as a separate word.
GLOBAL_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace",
                     "--config-env", "--super-prefix"}
# `git commit` long options that take their value as a separate word.
LONG_WITH_VALUE = {"--author", "--date", "--cleanup", "--fixup", "--squash",
                   "--reedit-message", "--reuse-message", "--file", "--template",
                   "--pathspec-from-file", "--trailer"}
# `git commit` short options that take a value (glued or as the next word).
SHORT_WITH_VALUE = set("FCct")
# Short options whose value can only be glued (`-S<keyid>`, `-u<mode>`).
SHORT_GLUED_ONLY = set("Su")
HEREDOC = re.compile(r"^\$\(\s*cat\s+<<(-?)\s*['\"\\]?(\w+)['\"]?")
UNEXPANDED = re.compile(r"\$\(|\$\{|\$[A-Za-z_]|`")


def tokenize(script):
    lex = shlex.shlex(script, posix=True, punctuation_chars=";&|()\n")
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = ""
    return list(lex)


def subject_of(value):
    """First line of the message, or None when the shell would build it."""
    match = HEREDOC.match(value)
    if match:
        dash, delimiter = match.groups()
        body = []
        for line in value.split("\n")[1:]:
            if (line.lstrip("\t") if dash else line) == delimiter:
                break
            body.append(line)
        lines = body
    else:
        lines = value.split("\n")
    first = next((line.rstrip() for line in lines if line.strip()), "")
    if not match and UNEXPANDED.search(first):
        return None
    return first


def commit_message(args):
    """Value of the first -m/--message in the arguments of `git commit`."""
    i = 0
    while i < len(args):
        arg = args[i]
        if SEPARATOR.match(arg):
            return None
        if arg == "--":
            return None
        if arg.startswith("--"):
            name, eq, value = arg.partition("=")
            # git accepts any unambiguous prefix of a long option.
            if len(name) >= 4 and "--message".startswith(name):
                if eq:
                    return value
                return args[i + 1] if i + 1 < len(args) else None
            if name in LONG_WITH_VALUE and not eq:
                i += 1
        elif arg.startswith("-") and len(arg) > 1:
            for pos in range(1, len(arg)):
                char = arg[pos]
                if char == "m":
                    rest = arg[pos + 1:]
                    if rest:
                        return rest
                    return args[i + 1] if i + 1 < len(args) else None
                if char in SHORT_WITH_VALUE:
                    if not arg[pos + 1:]:
                        i += 1
                    break
                if char in SHORT_GLUED_ONLY:
                    break
        i += 1
    return None


def command_end(tokens, start):
    end = start
    while end < len(tokens) and not SEPARATOR.match(tokens[end]):
        end += 1
    return end


def scan(tokens, depth=0):
    subjects = []
    i = 0
    while i < len(tokens):
        token = tokens[i]
        is_shell_c = re.fullmatch(r"-[A-Za-z]*c", token) and any(
            t.rsplit("/", 1)[-1] in SHELLS for t in tokens[max(0, i - 3):i])
        if depth < 3 and (token == "eval" or is_shell_c) and i + 1 < len(tokens):
            try:
                subjects += scan(tokenize(tokens[i + 1]), depth + 1)
            except ValueError:
                pass
            i += 2
            continue
        if token.rsplit("/", 1)[-1] == "git":
            j = i + 1
            while j < len(tokens) and tokens[j].startswith("-"):
                j += 2 if tokens[j] in GLOBAL_WITH_VALUE else 1
            if j < len(tokens) and tokens[j] == "commit":
                end = command_end(tokens, j + 1)
                value = commit_message(tokens[j + 1:end])
                if value is not None:
                    subject = subject_of(value)
                    if subject is not None:
                        subjects.append(subject)
                i = end
                continue
        i += 1
    return subjects


def main():
    try:
        tokens = tokenize(sys.stdin.read())
    except ValueError:
        return
    for subject in scan(tokens):
        sys.stdout.write(subject + "\0")


if __name__ == "__main__":
    main()
