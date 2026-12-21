"""Tests for publishing renamed builds and editing listings. Run: python3 -m unittest tools/test_novrin_store.py"""
import argparse
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).parent))
import novrin_store as ns  # noqa: E402


class StoreFixture(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        d = Path(self.tmp.name)
        self.apps, self.cat, self.site = d / "apps.json", d / "catalog.json", d / "site"
        (self.site / "icons").mkdir(parents=True)
        self.apps.write_text(json.dumps({"store": {"owner": "me", "name": "S", "siteUrl": "https://x/"}, "apps": [
            {"id": "chat", "name": "Aevora Chat", "repo": "aevora-chat", "category": "Tools", "tagline": "", "icon": None,
             "sources": [{"platform": "linux", "kind": "github", "repo": "aevora-chat", "asset": "^AevoraChat-.*\\.AppImage$"}]}]}))
        self.cat.write_text(json.dumps({"apps": []}))
        for name, val in (("APPS_FILE", self.apps), ("CATALOG_OUT", self.cat), ("SITE", self.site)):
            p = mock.patch.object(ns, name, val)
            p.start()
            self.addCleanup(p.stop)
        self.file = d / "NovrinChat-0.2.0-x86_64.AppImage"
        self.file.write_bytes(b"x" * 10)
        # No real GitHub: every gh call succeeds and the release doesn't exist yet.
        for target in ("run", "subprocess.run"):
            p = mock.patch(f"novrin_store.{target}", return_value=mock.Mock(returncode=1))
            p.start()
            self.addCleanup(p.stop)

    def tearDown(self):
        self.tmp.cleanup()

    def publish(self):
        return ns.publish(argparse.Namespace(file=str(self.file), app="chat", via="github", platform=None, version="0.2.0",
                                             notes=None, repo=None, deploy=False, force=False))

    def catalog_showing(self, file_name):
        return {"apps": [{"id": "chat", "releases": {"linux": {"fileName": file_name}}}]}


class StoreTest(StoreFixture):
    def test_renamed_file_updates_the_accepted_name(self):
        with mock.patch.object(ns, "build", return_value=self.catalog_showing(self.file.name)):
            self.publish()
        src = json.loads(self.apps.read_text())["apps"][0]["sources"][0]
        self.assertRegex(self.file.name, src["asset"])

    def test_upload_the_listing_does_not_show_is_refused(self):
        with mock.patch.object(ns, "build", return_value=self.catalog_showing("AevoraChat-0.1.1-x86_64.AppImage")):
            with self.assertRaisesRegex(ns.StoreError, "still shows AevoraChat-0.1.1"):
                self.publish()

    def test_edit_app_renames_but_keeps_the_id(self):
        with mock.patch.object(ns, "build"):
            ns.edit_app(argparse.Namespace(app="chat", name="Novrin Chat", tagline=None, description=None, category=None,
                                           accent=None, icon=None, repo="novrin-chat", deploy=False))
        app = json.loads(self.apps.read_text())["apps"][0]
        self.assertEqual((app["id"], app["name"], app["repo"]), ("chat", "Novrin Chat", "novrin-chat"))
        self.assertEqual(app["sources"][0]["repo"], "novrin-chat")


def rel(tag, *names):
    return {"tag_name": tag, "draft": False, "published_at": "2026-12-13T00:00:00Z", "html_url": f"https://x/{tag}",
            "body": "", "assets": [{"id": i, "name": n, "browser_download_url": f"https://x/{tag}/{n}", "size": 1,
                                    "updated_at": "t"} for i, n in enumerate(names)]}


class FollowRepoTest(unittest.TestCase):
    """A saved repo is followed: its newest release goes live without pasting a link."""
    SRC = {"platform": "linux", "kind": "github", "repo": "novrin-chat", "asset": "^AevoraChat-.*\\.AppImage$"}

    def newest(self, releases, shared=False):
        r = ns.resolve_github_source(dict(self.SRC), "me", None, {}, {"me/novrin-chat": releases}, shared)
        return r and r["fileName"]

    def test_renamed_file_in_newest_release_is_followed(self):
        releases = [rel("v0.2.0", "NovrinChat-0.2.0-x86_64.AppImage", "SHA256SUMS"), rel("v0.1.1", "AevoraChat-0.1.1-x86_64.AppImage")]
        self.assertEqual(self.newest(releases), "NovrinChat-0.2.0-x86_64.AppImage")

    def test_shared_repo_goes_by_file_name_only(self):
        releases = [rel("v0.2.0", "OtherApp-0.2.0-x86_64.AppImage"), rel("v0.1.1", "AevoraChat-0.1.1-x86_64.AppImage")]
        self.assertEqual(self.newest(releases, shared=True), "AevoraChat-0.1.1-x86_64.AppImage")

    def test_several_unmatched_files_keep_the_previous_version(self):
        releases = [rel("v0.2.0", "A-0.2.0.AppImage", "B-0.2.0.AppImage"), rel("v0.1.1", "AevoraChat-0.1.1-x86_64.AppImage")]
        self.assertEqual(self.newest(releases), "AevoraChat-0.1.1-x86_64.AppImage")

    def test_a_plain_repo_link_is_accepted(self):
        self.assertEqual(ns.RELEASE_URL.match("https://github.com/me/novrin-chat").groups()[:3], ("me", "novrin-chat", None))


class SharedReleaseTest(unittest.TestCase):
    """One release holding files for several apps: each app gets only its own files."""
    APPS = [{"id": "aevora-kids", "name": "Novrin Kids"}, {"id": "aevora-parent", "name": "Novrin Parent"},
            {"id": "novrin-store", "name": "Novrin Store"}]

    def test_brand_shared_by_every_app_does_not_count(self):
        parent, kids = self.APPS[1], self.APPS[0]
        self.assertEqual(ns.distinctive_words(parent, self.APPS), ["parent"])
        self.assertEqual(ns.distinctive_words(kids, self.APPS), ["kids"])
        # Kids' zip must not count as a Parent file just because both say "Novrin".
        words = ns.distinctive_words(parent, self.APPS)
        self.assertFalse(any(w in "novrinkids-windows-v0.2.2.zip" for w in words))


class PlatformTest(unittest.TestCase):
    """Mac builds (as electron-builder names them) are listed as macOS, not Windows or nothing."""

    def test_mac_files(self):
        for name in ("NovrinStore-1.0.8-mac-universal.dmg", "NovrinStore-1.0.8-mac-universal.zip", "NovrinVPN-macOS-1.0.zip",
                     "Tool-1.0-darwin-arm64.zip", "App-osx.zip", "Installer.pkg", "Tool-1.0-universal.zip"):
            self.assertEqual(ns.platform_of(name), "macos", name)

    def test_other_files_are_unchanged(self):
        for name, plat in (("NovrinKids-windows-v0.2.2.zip", "windows"), ("emacs-win64.zip", "windows"),
                           ("NovrinStore-1.0.8-mac-arm64.dmg.blockmap", None), ("source.zip", None),
                           ("NovrinStore-1.0.7-linux-x86_64.AppImage", "linux")):
            self.assertEqual(ns.platform_of(name), plat, name)

    def test_a_zip_naming_both_mac_and_windows_is_skipped_with_a_warning(self):
        for name in ("tool-win64-mac.zip", "App-1.0-windows-macos.zip"):
            with mock.patch("sys.stderr", new_callable=io.StringIO) as err:
                self.assertIsNone(ns.platform_of(name), name)
            self.assertIn(f"skipped {name}", err.getvalue())

    def test_a_mac_release_is_followed_by_its_asset_pattern(self):
        src = {"platform": "macos", "kind": "github", "repo": "novrin-store",
               "asset": ns.asset_pattern("NovrinStore-1.0.8-mac-universal.dmg")}
        r = rel("desktop-v1.0.9", "NovrinStore-1.0.9-mac-arm64.dmg", "NovrinStore-1.0.9-mac-universal.zip",
                "NovrinStore-1.0.9-mac-universal.dmg", "NovrinStore-1.0.9-win-x64.exe")
        self.assertEqual(ns.pick_asset(r, src, shared=False)["name"], "NovrinStore-1.0.9-mac-universal.dmg")


class LinkMacReleaseTest(StoreFixture):
    """Linking a release with several builds of one Mac app keeps one Mac file instead of failing the whole link."""

    def link(self, *names):
        r = rel("v1.0.9", *names)
        with mock.patch.object(ns, "gh_api", return_value=r), mock.patch.object(ns, "github_token", return_value=None), \
                mock.patch.object(ns, "build"), mock.patch("sys.stdout", new_callable=io.StringIO) as out:
            ns.link_release(argparse.Namespace(url="https://github.com/me/aevora-chat/releases/tag/v1.0.9", app="chat",
                                               version=None, notes=None, deploy=False, force=True))
        return {s["platform"]: s for s in json.loads(self.apps.read_text())["apps"][0]["sources"]}, out.getvalue()

    def test_universal_is_preferred_then_dmg(self):
        srcs, out = self.link("AevoraChat-1.0.9-mac-arm64.zip", "AevoraChat-1.0.9-mac-universal.zip",
                              "AevoraChat-1.0.9-mac-universal.dmg", "AevoraChat-1.0.9-x86_64.AppImage")
        self.assertIn("linked macos: aevora-chat release v1.0.9 / AevoraChat-1.0.9-mac-universal.dmg", out)
        self.assertIn("linux", srcs)

    def test_without_universal_arm64_is_preferred(self):
        _, out = self.link("AevoraChat-1.0.9-mac-x64.dmg", "AevoraChat-1.0.9-mac-arm64.dmg")
        self.assertIn("/ AevoraChat-1.0.9-mac-arm64.dmg", out)

    def test_two_different_mac_apps_are_still_refused(self):
        with self.assertRaisesRegex(ns.StoreError, "several macos files"):
            self.link("Alpha-1.0.9-mac-universal.dmg", "Beta-1.0.9-mac-universal.dmg")


if __name__ == "__main__":
    unittest.main()
