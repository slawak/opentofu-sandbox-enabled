"""Resolve the newest stable provider tags, verifying the existing pins first."""

import argparse
import json
import re
import subprocess
from pathlib import Path


VERSION = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
TAG = re.compile(r"refs/tags/v(" + VERSION + r")(\^\{\})?")
SHA = re.compile(r"[0-9a-f]{40}")
REPO = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9][A-Za-z0-9._-]*")


def latest(pin):
    repo = pin["repo"]
    version = pin["version"]
    if not REPO.fullmatch(repo) or not re.fullmatch(VERSION, version) or not SHA.fullmatch(pin["sha"]):
        raise ValueError(f"invalid provider pin for {pin['source']}")

    refs = subprocess.check_output(
        ["git", "ls-remote", "--tags", f"https://github.com/{repo}.git", "refs/tags/v*"],
        text=True, timeout=120,
    )
    tags, peeled = {}, {}
    for line in refs.splitlines():
        sha, ref = line.split("\t")
        match = TAG.fullmatch(ref)
        if not match:
            continue
        number, annotated = match.groups()
        target = peeled if annotated else tags
        if not SHA.fullmatch(sha) or number in target:
            raise ValueError(f"{repo}: invalid or duplicate ref {ref}")
        target[number] = sha

    # Git emits both the annotated tag object's ID and its underlying object ID.
    if peeled.keys() - tags.keys():
        raise ValueError(f"{repo}: incomplete tag listing")
    tags.update(peeled)
    if tags.get(version) != pin["sha"]:
        raise ValueError(f"{repo}: pinned tag v{version} is missing or moved")
    # The verified pin participates in the maximum, so a downgrade is impossible.
    newest = max(tags, key=lambda value: tuple(map(int, value.split("."))))
    return dict(pin, version=newest, sha=tags[newest])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("catalog", type=Path)
    args = parser.parse_args()
    try:
        pins = json.loads(args.catalog.read_text(encoding="utf-8"))
        if not isinstance(pins, list) or not pins:
            raise ValueError("expected a nonempty provider list")
        if len({pin["source"] for pin in pins}) != len(pins):
            raise ValueError("duplicate provider source")
        # Publish no partial catalog if even one lookup failed.
        print(json.dumps([latest(pin) for pin in pins], indent=2))
    except (OSError, KeyError, TypeError, ValueError, subprocess.SubprocessError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
