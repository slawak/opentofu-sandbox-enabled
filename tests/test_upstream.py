import subprocess
import unittest
from unittest.mock import patch

from scripts.upstream import latest


PIN = dict(source="hashicorp/random", repo="hashicorp/terraform-provider-random",
           version="3.9.1", sha="a" * 40)


def tag(version, digit="a"):
    return f"{digit * 40}\trefs/tags/v{version}\n"


@patch("scripts.upstream.subprocess.check_output")
class UpstreamTests(unittest.TestCase):
    def test_numeric_order_and_annotated_tag(self, git):
        git.return_value = (tag("3.10.0^{}", "c") + tag("3.10.0", "b") + tag("3.9.1")
                            + tag("4.0.0-rc.1") + tag("4.0.0+build") + tag("09.0.0"))
        self.assertEqual(latest(PIN), dict(PIN, version="3.10.0", sha="c" * 40))

    def test_no_downgrade_and_lightweight_tag(self, git):
        git.return_value = tag("3.9.1", "b") + tag("3.9.1^{}") + tag("3.8.4")
        self.assertEqual(latest(PIN), PIN)
        git.return_value += tag("4.0.0", "d")
        self.assertEqual(latest(PIN), dict(PIN, version="4.0.0", sha="d" * 40))

    def test_missing_moved_or_malformed(self, git):
        for listing in ("", tag("3.8.0"), tag("3.9.1", "b") + tag("4.0.0"),
                        tag("3.9.1") + tag("4.0.0^{}"), tag("3.9.1") + tag("4.0.0", "x")):
            with self.subTest(listing=listing), self.assertRaises(ValueError):
                git.return_value = listing
                latest(PIN)

    def test_bad_repo_and_network_failure(self, git):
        with self.assertRaises(ValueError):
            latest(dict(PIN, repo="../example"))
        git.assert_not_called()
        git.side_effect = subprocess.CalledProcessError(1, ["git"])
        with self.assertRaises(subprocess.CalledProcessError):
            latest(PIN)


if __name__ == "__main__":
    unittest.main()
