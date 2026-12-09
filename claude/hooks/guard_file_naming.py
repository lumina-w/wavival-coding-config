#!/usr/bin/env python3
"""PreToolUse guard (Write and Bash): personal files follow the naming convention.

Applies to names created under the personal folders of $HOME (A, Downloads,
Desktop, Documents, Pictures, Music, Videos, plus files directly in $HOME) and
to Google Drive destinations (`gdrive:` rclone paths). Code repositories
(anything else, such as ~/Projects) keep their own conventions and are never
checked. Dotfiles are skipped.

A name passes when its stem (the name without its last extension):
  - is kebab-case: lowercase ASCII letters and digits split by single hyphens,
  - is at most MAX_LEN characters,
  - writes dates as yyyy-mm-dd, never dd-mm-yyyy or dd-mm-yy,
  - has no "final", "copia" or "copy" word (variants are -2, -3),
and its extension is lowercase letters and digits.

What gets checked:
  - Write: the file name, plus every folder the write would create.
  - Bash: the destination of mv/cp (the source name when the destination is an
    existing folder), every operand of mkdir/touch, `>`/`>>` targets, and the
    destination of `rclone copyto/moveto`.

Denies with the reason and a suggested name. Silent (allow) otherwise, and on
any payload or parsing problem: a naming nudge never blocks unrelated work.
"""
import json
import os
import re
import shlex
import sys
import unicodedata

MAX_LEN = 60
PERSONAL_DIRS = ("A", "Downloads", "Desktop", "Documents", "Pictures", "Music", "Videos")
BANNED_WORDS = {"final", "copia", "copy"}
KEBAB = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*")
EXT = re.compile(r"[a-z0-9]+(?:\.[a-z0-9]+)?")
SEPARATORS = {"&&", "||", ";", "|", "&", "\n"}


def split_name(name, is_dir):
    if is_dir or name.startswith("."):
        return name, ""
    stem, dot, ext = name.rpartition(".")
    if not dot or not stem:
        return name, ""
    if stem.lower().endswith(".tar"):
        stem, ext = stem[:-4], stem[-3:] + "." + ext
    return stem, ext


def bad_date(stem):
    """Return a dd-mm-yy(yy) date found in the stem, or None."""
    parts = stem.split("-")
    for i in range(len(parts) - 2):
        a, b, c = parts[i : i + 3]
        if not (a.isdigit() and b.isdigit() and c.isdigit()):
            continue
        if i > 0 and parts[i - 1].isdigit() and len(parts[i - 1]) == 4:
            continue  # tail of a yyyy-mm-dd date
        if len(a) == 2 and len(b) == 2 and len(c) in (2, 4) and 1 <= int(a) <= 31 and 1 <= int(b) <= 12:
            return a, b, c
    return None


def slug(text):
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    text = text.lower().replace("%", "-pct-").replace("&", "-y-")
    text = re.sub(r"[^a-z0-9]+", "-", text).strip("-")
    words = [w for w in text.split("-") if w and w not in BANNED_WORDS]
    return "-".join(words)


def suggest(name, is_dir):
    stem, ext = split_name(name, is_dir)
    new = slug(stem)
    date = bad_date(new)
    if date:
        d, m, y = date
        year = y if len(y) == 4 else "20" + y
        new = new.replace(f"{d}-{m}-{y}", f"{year}-{m}-{d}", 1)
    new = new[:MAX_LEN].rstrip("-") or "archivo"
    return new + ("." + ".".join(slug(e).replace("-", "") for e in ext.split(".")) if ext else "")


def problems(name, is_dir):
    if not name or name.startswith(".") or name in (".", ".."):
        return []
    stem, ext = split_name(name, is_dir)
    found = []
    if not KEBAB.fullmatch(stem):
        found.append("no es kebab-case (solo minusculas sin tildes, numeros y guiones simples)")
    if len(stem) > MAX_LEN:
        found.append(f"tiene {len(stem)} caracteres (maximo {MAX_LEN} sin la extension)")
    if bad_date(stem.lower()):
        found.append("la fecha va como yyyy-mm-dd")
    if BANNED_WORDS & set(re.split(r"[^a-z]+", stem.lower())):
        found.append("las variantes van con -2, -3, no con final/copia/copy")
    if ext and not EXT.fullmatch(ext):
        found.append("la extension va en minusculas")
    return found


def personal_root(path, home):
    """The personal root that contains path, or None when path is out of scope."""
    path = os.path.normpath(path)
    for d in PERSONAL_DIRS:
        root = os.path.join(home, d)
        if path.startswith(root + os.sep):
            return root
    if os.path.dirname(path) == home:
        return home
    return None


def names_to_check(path, home, is_dir):
    """(name, is_dir) pairs a write to `path` would create inside a personal root."""
    if path.startswith("gdrive:"):
        name = path.rstrip("/").rsplit("/", 1)[-1].split(":", 1)[-1]
        return [(name, is_dir)] if name else []
    root = personal_root(path, home)
    if root is None:
        return []
    out = [(os.path.basename(os.path.normpath(path)), is_dir)]
    parent = os.path.dirname(os.path.normpath(path))
    while parent != root and parent.startswith(root + os.sep) and not os.path.exists(parent):
        out.append((os.path.basename(parent), True))
        parent = os.path.dirname(parent)
    return out


def resolve(word, cwd, home):
    if word.startswith("gdrive:"):
        return word
    word = os.path.expandvars(os.path.expanduser(word.replace("${HOME}", home).replace("$HOME", home)))
    if "$" in word or "`" in word:
        return None  # an unresolved variable or substitution: the real name is unknown
    return word if os.path.isabs(word) else os.path.join(cwd, word)


def operands(words):
    out = []
    end = False
    for w in words:
        if not end and w == "--":
            end = True
        elif end or not w.startswith("-"):
            out.append(w)
    return out


HEREDOC = re.compile(r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1")


def strip_heredocs(command):
    """Drop heredoc bodies: their text is data, not words of the command."""
    out = []
    pending = []
    for line in command.split("\n"):
        if pending:
            if line.strip() == pending[0]:
                pending.pop(0)
            continue
        out.append(line)
        pending = [m.group(2) for m in HEREDOC.finditer(line)]
    return "\n".join(out)


def bash_targets(command, cwd, home):
    """(path, is_dir) pairs the command would create or rename."""
    lexer = shlex.shlex(strip_heredocs(command), posix=True, punctuation_chars=";&|<>\n")
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    tokens = list(lexer)
    segments, cur = [], []
    for t in tokens:
        if t in SEPARATORS or (t and set(t) <= set(";&|\n")):
            segments.append(cur)
            cur = []
        else:
            cur.append(t)
    segments.append(cur)

    targets = []
    for seg in segments:
        words = []
        i = 0
        while i < len(seg):
            if seg[i] in (">", ">>") and i + 1 < len(seg):
                targets.append((resolve(seg[i + 1], cwd, home), False))
                i += 2
                continue
            if seg[i] in ("<", "<<"):
                i += 2
                continue
            words.append(seg[i])
            i += 1
        while words and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", words[0]):
            words = words[1:]
        if words and words[0] == "sudo":
            words = words[1:]
        if not words:
            continue
        prog, args = os.path.basename(words[0]), words[1:]
        ops = operands(args)
        if prog == "cd":
            new = resolve(ops[0], cwd, home) if ops else home
            cwd = new or cwd
            continue
        if prog in ("mv", "cp") and len(ops) >= 2:
            dest = resolve(ops[-1], cwd, home)
            if dest is None:
                continue
            if os.path.isdir(dest):
                targets += [(os.path.join(dest, os.path.basename(s.rstrip("/"))), os.path.isdir(resolve(s, cwd, home) or "")) for s in ops[:-1]]
            else:
                targets.append((dest, os.path.isdir(resolve(ops[0], cwd, home) or "")))
        elif prog == "mkdir":
            targets += [(resolve(o, cwd, home), True) for o in ops]
        elif prog == "touch":
            targets += [(resolve(o, cwd, home), False) for o in ops]
        elif prog == "rclone" and ops and ops[0] in ("copyto", "moveto") and len(ops) >= 3:
            targets.append((resolve(ops[-1], cwd, home), False))
    return [(p, d) for p, d in targets if p]


def main():
    try:
        payload = json.load(sys.stdin)
    except Exception:
        return
    home = os.environ.get("HOME", "")
    if not home:
        return
    tool = payload.get("tool_name", "")
    tin = payload.get("tool_input") or {}
    cwd = payload.get("cwd") or os.getcwd()

    if tool == "Write":
        targets = [(tin.get("file_path", ""), False)] if tin.get("file_path") else []
    elif tool == "Bash":
        try:
            targets = bash_targets(tin.get("command", ""), cwd, home)
        except ValueError:
            return
    else:
        return

    issues = []
    seen = set()
    for path, is_dir in targets:
        for name, name_is_dir in names_to_check(path, home, is_dir):
            if name in seen:
                continue
            seen.add(name)
            found = problems(name, name_is_dir)
            if found:
                issues.append(f'"{name}": {"; ".join(found)}. Sugerido: "{suggest(name, name_is_dir)}"')

    if issues:
        reason = (
            "Convencion de nombres (skill file-naming-convention) en carpetas personales y Drive: "
            + " | ".join(issues[:6])
            + (f" | y {len(issues) - 6} mas" if len(issues) > 6 else "")
        )
        print(json.dumps({"hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": reason,
        }}))


if __name__ == "__main__":
    main()
