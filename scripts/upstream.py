"""Resolve the latest stable provider tags or select exact versions."""

import argparse
import json
import re
import subprocess
import tempfile
from pathlib import Path


VERSION = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
TAG = re.compile(r"refs/tags/v(" + VERSION + r")(\^\{\})?")
SHA = re.compile(r"[0-9a-f]{40}")
REPO = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9][A-Za-z0-9._-]*")
SOURCE = re.compile(r"[a-z0-9][a-z0-9-]*/[a-z0-9][a-z0-9-]*")


def releases(repo):
    if not REPO.fullmatch(repo):
        raise ValueError("expected GitHub owner/repository")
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
    return tags


def resolve(pin, requested=None):
    repo, version = pin["repo"], pin["version"]
    tags = releases(repo)
    if tags.get(version) != pin["sha"]:
        raise ValueError(f"{repo}: pinned tag v{version} is missing or moved")
    # Only an explicit request can select an older version.
    selected = requested or max(tags, key=lambda value: tuple(map(int, value.split("."))))
    if selected not in tags:
        raise ValueError(f"{repo}: no stable tag v{selected}")
    return dict(pin, version=selected, sha=tags[selected])


def assignment(spec):
    name, _, version = spec.partition("=")
    if not re.fullmatch(VERSION, version):
        raise ValueError("expected provider=X.Y.Z")
    return name, version


def locked_versions(text):
    """Read the provider and version lines in a generated dependency lock file."""
    blocks = re.findall(r'^provider "([^"]+)" \{\n(.*?)^\}', text, re.M | re.S)
    if not blocks or len(blocks) != len(re.findall(r"^provider\s", text, re.M)):
        raise ValueError("unrecognized or empty dependency lock file")
    pairs = []
    for address, block in blocks:
        host, _, source = address.partition("/")
        if host not in ("registry.terraform.io", "registry.opentofu.org") or not SOURCE.fullmatch(source):
            raise ValueError(f"unsupported provider address {address}")
        version = re.findall(r'^\s*version\s*=\s*"([^"]+)"\s*$', block, re.M)
        if len(version) != 1 or not re.fullmatch(VERSION, version[0]):
            raise ValueError(f"invalid or missing lock for {source}")
        pairs.append(f"{source}={version[0]}")
    return ",".join(pairs)


def catalog(pins, versions=None, add=None, repo=None):
    if not isinstance(pins, list) or not pins:
        raise ValueError("expected a nonempty provider list")
    aliases = {}
    for pin in pins:
        source = pin["source"]
        if (not SOURCE.fullmatch(source) or not REPO.fullmatch(pin["repo"])
                or not re.fullmatch(VERSION, pin["version"]) or not SHA.fullmatch(pin["sha"])):
            raise ValueError(f"invalid provider pin for {source}")
        name = source.split("/")[1]
        if name in aliases:
            raise ValueError(f"duplicate provider type {name}")
        aliases[source] = aliases[name] = source

    if add is not None:
        source, version = assignment(add)
        if not SOURCE.fullmatch(source):
            raise ValueError("expected namespace/provider=X.Y.Z")
        namespace, name = source.split("/")
        if name in aliases:
            raise ValueError(f"duplicate provider type {name}")
        if repo is None:
            if namespace != "hashicorp":
                raise ValueError("provide --repo owner/repository for third-party providers")
            repo = f"hashicorp/terraform-provider-{name}"
        tags = releases(repo)
        if version not in tags:
            raise ValueError(f"{repo}: no stable tag v{version}")
        return pins + [dict(source=source, repo=repo, version=version, sha=tags[version])]

    if versions is None:
        return [resolve(pin) for pin in pins]
    requested = {}
    for item in versions.split(","):
        name, version = assignment(item.strip())
        if name not in aliases or aliases[name] in requested:
            raise ValueError(f"unknown or duplicate provider {name!r}, check providers.json")
        requested[aliases[name]] = version
    return [resolve(pin, requested[pin["source"]]) if pin["source"] in requested else pin
            for pin in pins]


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("catalog", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--versions", metavar="NAME=X.Y.Z,...", help="change only listed versions")
    mode.add_argument("--lock-file", type=Path, help="use versions from a Terraform or OpenTofu lock file")
    mode.add_argument("--add", metavar="NAMESPACE/NAME=X.Y.Z", help="append one provider")
    parser.add_argument("--repo", help="GitHub owner/repository for --add")
    parser.add_argument("--write", action="store_true", help="replace the input catalog atomically")
    args = parser.parse_args()
    if args.repo is not None and args.add is None:
        parser.error("--repo requires --add")
    if args.write and args.add is None and args.versions is None:
        parser.error("--write requires --add or --versions")
    try:
        pins = json.loads(args.catalog.read_text(encoding="utf-8"))
        versions = args.versions
        if args.lock_file is not None:
            versions = locked_versions(args.lock_file.read_text(encoding="utf-8"))
        result = catalog(pins, versions, args.add, args.repo)
        data = json.dumps(result, indent=2) + "\n"
        if args.write:
            with tempfile.TemporaryDirectory(dir=args.catalog.parent) as temp:
                staged = Path(temp) / "providers.json"
                staged.write_text(data, encoding="utf-8")
                staged.chmod(args.catalog.stat().st_mode & 0o777)
                staged.replace(args.catalog)
        else:
            print(data, end="")
    except (OSError, KeyError, TypeError, ValueError, subprocess.SubprocessError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
