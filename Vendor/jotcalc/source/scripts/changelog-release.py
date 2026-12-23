#!/usr/bin/env python3
"""Collate changes/unreleased/*.json into changelog.json.

Usage: changelog-release.py <version> [--repo DIR] [--changelog PATH] [--date YYYY-MM-DD]
                            [--require-entries]

Reads <repo>/changes/unreleased/*.json (each {"type": "feature"|"fix", "text": "..."}),
prepends {"version", "date", "features": [...], "fixes": [...]} to the "releases"
array of the changelog file (default <repo>/changelog.json, created if missing),
then deletes the consumed entry files. Everything is validated before anything
is written; a malformed entry, a duplicate version or an unreadable changelog
refuses with exit 1 and changes nothing. No entries: prints a note and exits 0
without touching anything (exit 3 with --require-entries). Entries are ordered
by file name so the output is deterministic.
Call it from an app's build/deploy script, then commit changelog.json and the
removed entries with the release.
"""
import argparse
import datetime
import json
import os
import sys

TYPES = {"feature": "features", "fix": "fixes"}


def die(msg, code=1):
    sys.stderr.write("changelog-release: " + msg + "\n")
    sys.exit(code)


def load_entries(entry_dir):
    names = sorted(n for n in os.listdir(entry_dir) if n.endswith(".json"))
    entries, errors = [], []
    for n in names:
        p = os.path.join(entry_dir, n)
        try:
            with open(p, encoding="utf-8") as f:
                d = json.load(f)
        except Exception as e:
            errors.append("%s: not valid JSON (%s)" % (n, e))
            continue
        if not isinstance(d, dict) or set(d) != {"type", "text"}:
            errors.append('%s: must be an object with exactly "type" and "text"' % n)
        elif d["type"] not in TYPES:
            errors.append('%s: "type" must be "feature" or "fix", got %r' % (n, d["type"]))
        elif not isinstance(d["text"], str) or not d["text"].strip():
            errors.append('%s: "text" must be a non-empty string' % n)
        else:
            entries.append((p, d["type"], d["text"].strip()))
    return entries, errors


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("version")
    ap.add_argument("--repo", default=".")
    ap.add_argument("--changelog")
    ap.add_argument("--date")
    ap.add_argument("--require-entries", action="store_true")
    a = ap.parse_args()

    if not a.version.strip():
        die("version is empty")
    date = a.date or datetime.date.today().isoformat()
    try:
        datetime.date.fromisoformat(date)
    except ValueError:
        die("--date must be YYYY-MM-DD")
    repo = os.path.abspath(a.repo)
    entry_dir = os.path.join(repo, "changes", "unreleased")
    out = os.path.abspath(a.changelog) if a.changelog else os.path.join(repo, "changelog.json")
    if not os.path.isdir(entry_dir):
        die("%s does not exist; this repo has not opted in" % entry_dir)

    entries, errors = load_entries(entry_dir)
    if errors:
        die("refusing, malformed entries:\n  " + "\n  ".join(errors))
    if not entries:
        sys.stderr.write("changelog-release: no entries in %s; changelog unchanged\n" % entry_dir)
        sys.exit(3 if a.require_entries else 0)

    data = {"releases": []}
    if os.path.exists(out):
        try:
            with open(out, encoding="utf-8") as f:
                data = json.load(f)
        except Exception as e:
            die("cannot read %s (%s)" % (out, e))
        if not isinstance(data, dict) or not isinstance(data.get("releases"), list):
            die('%s must be {"releases": [...]}' % out)
    if any(isinstance(r, dict) and r.get("version") == a.version for r in data["releases"]):
        die("version %s already exists in %s" % (a.version, out))

    release = {
        "version": a.version,
        "date": date,
        "features": [t for _, k, t in entries if k == "feature"],
        "fixes": [t for _, k, t in entries if k == "fix"],
    }
    data["releases"].insert(0, release)

    os.makedirs(os.path.dirname(out), exist_ok=True)
    tmp = out + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, out)
    for p, _, _ in entries:
        os.remove(p)
    print("changelog-release: %s -> %s (%d features, %d fixes), %d entries consumed"
          % (a.version, out, len(release["features"]), len(release["fixes"]), len(entries)))


if __name__ == "__main__":
    main()
