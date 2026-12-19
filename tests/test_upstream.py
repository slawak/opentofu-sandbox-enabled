import subprocess
import unittest
from unittest.mock import patch

from scripts.upstream import catalog, locked_versions, resolve


PIN = dict(source="hashicorp/random", repo="hashicorp/terraform-provider-random",
           version="3.9.1", sha="a" * 40)
OTHER = dict(source="hashicorp/local", repo="hashicorp/terraform-provider-local",
             version="2.5.2", sha="e" * 40)


def tag(version, digit="a"):
    return f"{digit * 40}\trefs/tags/v{version}\n"


class LockTests(unittest.TestCase):
    def test_reads_only_the_selected_version(self):
        lock = '''provider "registry.terraform.io/hashicorp/azurerm" {
  version     = "4.50.0"
  constraints = ">= 4.0"
}
provider "registry.opentofu.org/hashicorp/random" {
  version = "3.7.2"
}
'''
        self.assertEqual(locked_versions(lock), "hashicorp/azurerm=4.50.0,hashicorp/random=3.7.2")
        for bad in ["", lock.replace("4.50.0", "latest"), lock.replace("registry.terraform.io", "private"),
                    lock.replace("  version ", "  unknown "), lock + 'provider "unclosed" {']:
            with self.assertRaises(ValueError):
                locked_versions(bad)


@patch("scripts.upstream.subprocess.check_output")
class UpstreamTests(unittest.TestCase):
    def test_numeric_order_and_annotated_tag(self, git):
        git.return_value = (tag("3.10.0^{}", "c") + tag("3.10.0", "b") + tag("3.9.1")
                            + tag("4.0.0-rc.1") + tag("4.0.0+build") + tag("09.0.0"))
        self.assertEqual(resolve(PIN), dict(PIN, version="3.10.0", sha="c" * 40))

    def test_no_downgrade_and_lightweight_tag(self, git):
        git.return_value = tag("3.9.1", "b") + tag("3.9.1^{}") + tag("3.8.4")
        self.assertEqual(resolve(PIN), PIN)
        git.return_value += tag("4.0.0", "d")
        self.assertEqual(resolve(PIN), dict(PIN, version="4.0.0", sha="d" * 40))

    def test_missing_moved_or_malformed(self, git):
        for listing in ("", tag("3.8.0"), tag("3.9.1", "b") + tag("4.0.0"),
                        tag("3.9.1") + tag("4.0.0^{}"), tag("3.9.1") + tag("4.0.0", "x")):
            with self.subTest(listing=listing), self.assertRaises(ValueError):
                git.return_value = listing
                resolve(PIN)

    def test_bad_repo_and_network_failure(self, git):
        with self.assertRaises(ValueError):
            resolve(dict(PIN, repo="../example"))
        git.assert_not_called()
        git.side_effect = subprocess.CalledProcessError(1, ["git"])
        with self.assertRaises(subprocess.CalledProcessError):
            resolve(PIN)

    def test_exact_or_multiple_versions(self, git):
        git.return_value = tag("3.9.1") + tag("3.7.2", "b") + tag("3.7.2^{}", "d")
        old = dict(PIN, version="3.7.2", sha="d" * 40)
        self.assertEqual(catalog([PIN, OTHER], "random=3.7.2"), [old, OTHER])
        git.assert_called_once()
        git.return_value += tag("2.5.2", "e") + tag("2.7.0", "f")
        self.assertEqual(catalog([PIN, OTHER], "local=2.7.0, hashicorp/random=3.7.2"),
                         [old, dict(OTHER, version="2.7.0", sha="f" * 40)])
        with self.assertRaisesRegex(ValueError, "no stable tag"):
            catalog([PIN], "random=3.8.0")

    def test_bad_requests_do_not_contact_git(self, git):
        for value in ("", "random=3.9.1,hashicorp/random=3.7.2", "random=3.9.1,",
                      "other=1.0.0", "random=3.*", "--help", "random=../main",
                      "random=1.2.3;exit", "random=3.7.2-rc", "random=1.02.3"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                catalog([PIN], versions=value)
        for source, repo in (("x/random", "x/y"), ("foo/time", None),
                             ("time", "x/y"), ("foo/time", "https://github.com/x/y")):
            with self.subTest(source=source, repo=repo), self.assertRaises(ValueError):
                catalog([PIN], add=source + "=0.13.1", repo=repo)
        git.assert_not_called()

    def test_add_inferred_or_explicit_repository(self, git):
        git.return_value = tag("0.13.1", "f")
        time = dict(source="hashicorp/time", repo="hashicorp/terraform-provider-time",
                    version="0.13.1", sha="f" * 40)
        self.assertEqual(catalog([PIN], add="hashicorp/time=0.13.1"), [PIN, time])
        self.assertEqual(catalog([PIN], add="org/clock=0.13.1", repo="org/clock-provider"),
                         [PIN, dict(time, source="org/clock", repo="org/clock-provider")])


if __name__ == "__main__":
    unittest.main()
