#!/usr/bin/env python3
"""Write manifest.txt: "version <git short hash or date>", then "<path> <bytes>" for every installable file.

Run from anywhere; the repo root is this script's parent folder. Sizes are of the LF form of each file, which is
what GitHub serves, so a checkout with CRLF line ends still gives the right numbers.
"""
import datetime
import os
import subprocess
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def version():
    try:
        r = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=ROOT, capture_output=True, text=True)
        if r.returncode == 0 and r.stdout.strip():
            return r.stdout.strip()
    except OSError:
        pass
    return datetime.date.today().strftime("%Y%m%d")


def files():
    found = []
    for folder, _, names in os.walk(os.path.join(ROOT, "src")):
        found += [os.path.join(folder, n) for n in names if n.endswith(".lua")]
    for sub in ("data", "eeprom"):
        d = os.path.join(ROOT, sub)
        if os.path.isdir(d):
            found += [os.path.join(d, n) for n in os.listdir(d) if n.endswith(".lua")]
    example = os.path.join(ROOT, "config.example.lua")
    if os.path.exists(example):
        found.append(example)
    return sorted(os.path.relpath(p, ROOT).replace(os.sep, "/") for p in found)


def main():
    lines = ["version " + version()]
    sums = []
    for rel in files():
        with open(os.path.join(ROOT, rel), "rb") as f:
            data = f.read().replace(b"\r\n", b"\n")
        lines.append("%s %d" % (rel, len(data)))
        sums.append("%s %d" % (rel, zlib.adler32(data)))
    with open(os.path.join(ROOT, "manifest.txt"), "w", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    # Adler-32 of each file (LF form): an update fetches only the files that changed. A separate file, because the
    # update code already installed reads manifest.txt line by line as "<path> <bytes>" and must keep working.
    with open(os.path.join(ROOT, "manifest.sums"), "w", newline="\n") as f:
        f.write("\n".join(sums) + "\n")
    print("manifest.txt: %d files, %s" % (len(lines) - 1, lines[0]))


if __name__ == "__main__":
    main()
