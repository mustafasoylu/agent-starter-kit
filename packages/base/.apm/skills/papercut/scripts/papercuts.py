"""List the papercut inbox ($PAPERCUT_DIR or ~/.claude/state/papercuts), newest first.

Usage: python3 -I papercuts.py list [--area A] [--repo R]
Exit 1 when a file can't be parsed (the list still prints).
"""

import os
import re
import sys

INBOX = os.path.expanduser(os.environ.get("PAPERCUT_DIR", "~/.claude/state/papercuts"))
FIELDS = ("at", "area", "subject", "repo", "severity")


def parse(path):
    text = open(path, encoding="utf-8").read()
    m = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    if not m:
        raise ValueError("no front matter")
    meta = {}
    for line in m.group(1).splitlines():
        if ":" in line:
            k, v = line.split(":", 1)
            meta[k.strip()] = v.split("#", 1)[0].strip()
    missing = [f for f in FIELDS if not meta.get(f)]
    if missing:
        raise ValueError("missing " + ", ".join(missing))
    seen = re.search(r"^## Seen again\n(.*)\Z", text, re.S | re.M)
    meta["seen"] = len([l for l in (seen.group(1) if seen else "").splitlines() if l.strip()])
    saw = re.search(r"^## Saw\n(.*?)(?=^## |\Z)", text, re.S | re.M)
    meta["saw"] = " ".join((saw.group(1) if saw else "").split())[:110]
    return meta


def main(argv):
    if not argv or argv[0] != "list":
        print(__doc__.strip())
        return 2
    want = dict(zip(argv[1::2], argv[2::2]))
    if not os.path.isdir(INBOX):
        print(f"inbox empty ({INBOX} does not exist)")
        return 0
    names = sorted((n for n in os.listdir(INBOX) if n.endswith(".md")), reverse=True)
    bad, shown = 0, 0
    for n in names:
        try:
            m = parse(os.path.join(INBOX, n))
        except (ValueError, OSError) as e:
            print(f"!! {n}: {e}")
            bad += 1
            continue
        if want.get("--area") not in (None, m["area"]) or (want.get("--repo") and want["--repo"] not in m["repo"]):
            continue
        again = f" (+{m['seen']} seen again)" if m["seen"] else ""
        print(f"{n}\n   {m['severity']:<10} {m['area']}/{m['subject']}  repo: {m['repo']}{again}\n   {m['saw']}")
        shown += 1
    print(f"{shown} papercut(s) in {INBOX}" + (f", {bad} unreadable" if bad else ""))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
