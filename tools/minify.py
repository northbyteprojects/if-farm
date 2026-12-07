#!/usr/bin/env python3
"""Shrink a Lua file for an EEPROM: drop comments, blank lines and indentation, squeeze spaces.

Strings, long strings and long comments are handled as the Lua lexer would. Lines are never joined, and a space
is only dropped next to punctuation where that cannot change how the code is read (never around '-', '.', '['
or quotes).

    python tools/minify.py in.lua [out.lua] [--limit 4096]

Prints the byte size; exits 1 if it is over the limit (default 4096, the EEPROM code size).
"""
import re
import sys

SAFE = set("=,;(){}]+*/%^#<>~:")
WORD = re.compile(r"[A-Za-z0-9_]")


def long_bracket(src, i):
    """If src[i:] starts a long bracket '[' '='* '[', return its level, else None."""
    if src[i] != "[":
        return None
    j = i + 1
    while j < len(src) and src[j] == "=":
        j += 1
    if j < len(src) and src[j] == "[":
        return j - i - 1
    return None


def skip_long(src, i, level):
    """i is at the opening bracket; return the index just past the closing bracket."""
    close = "]" + "=" * level + "]"
    start = i + level + 2
    k = src.find(close, start)
    if k < 0:
        raise SyntaxError("unterminated long bracket")
    return k + len(close)


def minify(src):
    src = src.replace("\r\n", "\n").replace("\r", "\n")
    out = []          # finished lines
    line = []         # pieces of the current line
    last = ""         # last character emitted on this line
    pending = False   # whitespace seen since the last token
    i, n = 0, len(src)

    def emit(text):
        nonlocal last, pending
        if pending and last:
            first = text[0]
            drop = (last in SAFE or first in SAFE) and not (last in "-." or first in "-.")
            if not drop:
                line.append(" ")
        pending = False
        line.append(text)
        last = text[-1]

    def newline():
        nonlocal last, pending, line
        if line:
            out.append("".join(line))
        line, last, pending = [], "", False

    while i < n:
        c = src[i]
        if c == "\n":
            newline()
            i += 1
        elif c in " \t":
            pending = True
            i += 1
        elif c == "-" and src.startswith("--", i):
            level = long_bracket(src, i + 2)
            if level is not None:
                i = skip_long(src, i + 2, level)
                pending = True
            else:
                k = src.find("\n", i)
                i = n if k < 0 else k
        elif c in "\"'":
            j = i + 1
            while j < n and src[j] != c:
                if src[j] == "\\":
                    j += 1
                elif src[j] == "\n":
                    raise SyntaxError("newline in string at offset %d" % i)
                j += 1
            if j >= n:
                raise SyntaxError("unterminated string")
            emit(src[i:j + 1])
            i = j + 1
        elif c == "[" and long_bracket(src, i) is not None:
            end = skip_long(src, i, long_bracket(src, i))
            emit(src[i:end])
            i = end
        else:
            # a run of code characters up to whitespace, quote, bracket-start or comment start
            j = i + 1
            while j < n and src[j] not in " \t\n\"'" and not src.startswith("--", j) and not (
                    src[j] == "[" and long_bracket(src, j) is not None):
                j += 1
            emit(src[i:j])
            i = j
    newline()
    return "\n".join(out) + "\n"


def main(argv):
    limit = 4096
    args = []
    k = 0
    while k < len(argv):
        if argv[k] == "--limit":
            limit = int(argv[k + 1])
            k += 2
        else:
            args.append(argv[k])
            k += 1
    if not args:
        print(__doc__)
        return 2
    with open(args[0], "r", encoding="ascii", newline="") as f:
        src = f.read()
    result = minify(src)
    data = result.encode("ascii")
    if len(args) > 1:
        with open(args[1], "wb") as f:
            f.write(data)
    print("%s: %d -> %d bytes (limit %d)" % (args[0], len(src.encode("ascii")), len(data), limit))
    if len(data) > limit:
        print("TOO BIG by %d bytes" % (len(data) - limit))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
