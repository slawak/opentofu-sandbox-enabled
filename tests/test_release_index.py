import unittest

from scripts.release_index import ASSETS, index


def release(tag, day=1, **overrides):
    return {
        "tag_name": tag,
        "published_at": f"2026-12-{day:02d}T12:30:45Z",
        "author": {"login": "github-actions[bot]"},
        "draft": False,
        "assets": [{"name": name, "state": "uploaded", "size": 1} for name in ASSETS.values()],
        "body": "Provider versions\r\n\r\n"
                f"- [hashicorp/random v3.7.2](https://github.com/hashicorp/terraform-provider-random/tree/{'a'*40})\r\n"
                f"- [extra/clock v1.2.3](https://github.com/Extra/provider.clock/tree/{'b'*40})\r\n",
        **overrides,
    }


class ReleaseIndexTests(unittest.TestCase):
    def test_multiple_pages_preserve_history_and_prefer_pinned(self):
        old = release("pinned-1234567890abcdef")
        pinned = release("pinned-aaaabbbbccccdddd", 2)
        custom = release("custom-1122334455667788-54321", 3)
        upstream = release("upstream-1234567890abcdef", 4)
        result = index([[pinned, upstream], [custom, pinned, old]])
        self.assertEqual(result["latest"], pinned["tag_name"])
        self.assertEqual([item["channel"] for item in result["releases"]],
                         ["upstream", "custom", "pinned", "pinned"])
        self.assertEqual(result["releases"][0]["providers"],
                         {"hashicorp/random": "3.7.2", "extra/clock": "1.2.3"})
        self.assertIsNone(index([[custom]])["latest"])

    def test_ignore_unpublished_incomplete_and_unrelated_releases(self):
        tag = "pinned-1234567890abcdef"
        missing = release(tag)
        missing["assets"].pop()
        empty = release(tag)
        empty["assets"][0]["size"] = 0
        uploading = release(tag)
        uploading["assets"][0]["state"] = "starter"
        rejected = [missing, empty, uploading, release(tag, draft=True), release(tag, published_at=None),
                    release(tag, author={"login": "example"}), release(tag, body=None),
                    release(tag + "/../escape"), release("v1.0.0"), release(tag, body="- [invalid]")]
        for pages in ([], [[]], [rejected]):
            self.assertEqual(index(pages), {"latest": None, "releases": []})

    def test_links_use_only_trusted_origin(self):
        tag = "pinned-1234567890abcdef"
        record = release(tag, html_url="https://invalid.example")
        record["assets"][0]["browser_download_url"] = "https://invalid.example/bin"
        result = index([[record]])["releases"][0]
        base = "https://github.com/slawak/opentofu-sandbox-enabled/releases"
        self.assertEqual(result["url"], f"{base}/tag/{tag}")
        for key, name in ASSETS.items():
            self.assertEqual(result[key], f"{base}/download/{tag}/{name}")

    def test_newer_archive_preserves_default(self):
        pinned = release("pinned-1234567890abcdef")
        archive = release("archive-b6cdbc446621c320", 2)
        result = index([[pinned, archive]])
        self.assertEqual(result["latest"], pinned["tag_name"])
        self.assertEqual(result["releases"][0]["tag"], archive["tag_name"])
        self.assertEqual(result["releases"][0]["downloads"], {})

    def test_exact_standalone_downloads(self):
        tag = "pinned-1234567890abcdef"
        record = release(tag)
        base = f"https://github.com/slawak/opentofu-sandbox-enabled/releases/download/{tag}"
        files = {"amd64": "terraform-provider-random_3.7.2_linux_amd64.tar.gz",
                 "arm64": "terraform-provider-random_3.7.2_linux_arm64.tar.gz"}
        for name in [*files.values(), "terraform-provider-clock_1.2.3_linux_amd64.tar.gz",
                     "terraform-provider-clock_1.2.4_linux_arm64.tar.gz"]:
            record["assets"].append({"name": name, "state": "uploaded", "size": 1})
        item = index([[record]])["releases"][0]
        self.assertEqual(item["downloads"], {
            "hashicorp/random": {arch: f"{base}/{name}" for arch, name in files.items()}
        })
        arm64 = next(asset for asset in record["assets"] if asset["name"] == files["arm64"])
        for key, value in [("size", 0), ("state", "starter")]:
            with self.subTest(key=key):
                original, arm64[key] = arm64[key], value
                self.assertEqual(index([[record]])["releases"][0]["downloads"], {})
                arm64[key] = original
