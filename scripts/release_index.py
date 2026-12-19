"""Generate releases.json from the paginated, slurped GitHub Releases API."""

import json
import re
import sys


BASE = "https://github.com/slawak/opentofu-sandbox-enabled/releases"
ASSETS = {
    "amd64": "providers-linux-amd64.tar.gz",
    "arm64": "providers-linux-arm64.tar.gz",
    "checksums": "SHA256SUMS",
    "manifest": "providers.json",
}
TAG = re.compile(r"(?:(?:hpc|upstream|archive)-[0-9a-f]{16}|custom-[0-9a-f]{16}-[0-9]+)")
PROVIDER = re.compile(
    r"- \[([a-z0-9-]+/[a-z0-9-]+) v([0-9]+\.[0-9]+\.[0-9]+)\]"
    r"\(https://github\.com/[a-zA-Z0-9-]+/[a-zA-Z0-9._-]+/tree/[0-9a-f]{40}\)"
)


def entry(release):
    tag = release["tag_name"]
    published = release.get("published_at")
    if (release.get("draft") or not published or not TAG.fullmatch(tag)
            or release.get("author", {}).get("login") != "github-actions[bot]"):
        return None
    assets = {a["name"] for a in release["assets"] if a["state"] == "uploaded" and a["size"] > 0}
    if not assets.issuperset(ASSETS.values()):
        return None

    providers = {}
    for line in (release.get("body") or "").splitlines():
        if line.startswith("- ["):
            match = PROVIDER.fullmatch(line)
            if not match or match[1] in providers:
                return None
            providers[match[1]] = match[2]
    if not providers:
        return None

    return {
        "tag": tag, "channel": tag.split("-")[0], "published": published,
        "providers": providers, "url": f"{BASE}/tag/{tag}",
        **{key: f"{BASE}/download/{tag}/{name}" for key, name in ASSETS.items()},
    }


def index(pages):
    # GitHub returns UTC timestamps and can repeat a tag at a page boundary.
    by_tag = {}
    for page in pages:
        for release in page:
            item = entry(release)
            if item:
                by_tag[item["tag"]] = item
    items = sorted(by_tag.values(), key=lambda item: item["published"], reverse=True)
    latest = next((item["tag"] for item in items if item["channel"] == "hpc"), None)
    return {"latest": latest, "releases": items}


if __name__ == "__main__":
    print(json.dumps(index(json.load(sys.stdin)), indent=2))
