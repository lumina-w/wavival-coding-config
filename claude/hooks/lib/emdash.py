#!/usr/bin/env python3
"""Find the em-dash (U+2014) in added lines, files or plain text.

  emdash.py diff             unified diff on stdin: only added lines are judged
  emdash.py files ROOT       NUL-separated paths on stdin, relative to ROOT
  emdash.py text LABEL       plain text on stdin (a commit message)

Each hit is printed as `LABEL:LINE: snippet`, where LABEL is the file path (or
the given label). The character itself is never printed, so the output is safe
to embed in a hook reason. Always exits 0; no output means no hit.
"""
import os
import re
import sys

sys.dont_write_bytecode = True

EM = "\u2014"
HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@")
MAX_FILE_BYTES = 2_000_000


def snippet(line):
    return line.replace(EM, "<U+2014>").strip()[:80]


def report(label, number, line):
    print(f"{label}:{number}: {snippet(line)}")


def scan_diff(text):
    path = None
    number = 0
    in_hunk = False
    for line in text.splitlines():
        if line.startswith("diff --git "):
            in_hunk = False
            path = None
        elif not in_hunk and line.startswith("+++ "):
            name = line[4:].strip().strip('"')
            path = None if name == "/dev/null" else name[2:] if name.startswith("b/") else name
        elif line.startswith("@@"):
            match = HUNK.match(line)
            if match:
                number = int(match.group(1))
                in_hunk = True
        elif in_hunk and line.startswith("+"):
            if EM in line:
                report(path or "?", number, line[1:])
            number += 1
        elif in_hunk and line.startswith(" "):
            number += 1


CAT_HEREDOC = re.compile(r"^\$\(\s*cat\s+<<-?\s*['\"\\]?\w+['\"]?[ \t]*\n")


def scan_text(label, text):
    # A `-m "$(cat <<'EOF' ...)"` value: number the lines of the message itself.
    text = CAT_HEREDOC.sub("", text, count=1)
    for number, line in enumerate(text.splitlines(), 1):
        if EM in line:
            report(label, number, line)


def scan_files(root, names):
    for name in names:
        full = os.path.join(root, name)
        try:
            if not os.path.isfile(full) or os.path.getsize(full) > MAX_FILE_BYTES:
                continue
            with open(full, "rb") as handle:
                data = handle.read()
        except OSError:
            continue
        if b"\0" in data[:8000]:
            continue
        scan_text(name, data.decode("utf-8", "replace"))


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    raw = sys.stdin.buffer.read().decode("utf-8", "replace")
    if mode == "diff":
        scan_diff(raw)
    elif mode == "files" and len(sys.argv) > 2:
        scan_files(sys.argv[2], [n for n in raw.split("\0") if n])
    elif mode == "text" and len(sys.argv) > 2:
        scan_text(sys.argv[2], raw)


if __name__ == "__main__":
    main()
