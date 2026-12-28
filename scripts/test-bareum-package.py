#!/usr/bin/env python3
import html.parser
import importlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from bareum_artwork import verify_artwork
from bareum_source_offer import read_source_url

PACKAGE = importlib.import_module("bareum-package")


class SourceLinks(html.parser.HTMLParser):
    def __init__(self, page):
        super().__init__()
        self.section = None
        self.links = []
        self.feed(page)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if attrs.get("id") in ("connection", "bareum-source-template"):
            self.section = attrs["id"]
        if tag == "a" and attrs.get("class") == "bareum-source-offer":
            self.links.append((self.section, attrs))


class BundleTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="bareum-package-test-")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)

    def test_source_url_requires_one_https_url(self):
        path = self.root / "source.txt"
        for text in ("", " \n", "http://example.org/source\n", "https://user@example.org/", "https://example.org:bad/",
                     "https://example.org/\nhttps://example.net/"):
            with self.subTest(text=text):
                path.write_text(text, encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "nonempty HTTPS"):
                    read_source_url(path)
        path.write_text("https://example.org/source?x=1&y=2\n", encoding="utf-8")
        self.assertEqual(read_source_url(path), "https://example.org/source?x=1&y=2")

    def test_packaging_minified_web_and_rejecting_original_artwork(self):
        contents = self.root / "Contents"
        web = contents / "Resources/Web"
        shutil.copytree(PACKAGE.ROOT / "web", web)
        subprocess.run([sys.executable, PACKAGE.ROOT / "scripts/minify-web.py", web], check=True,
                       capture_output=True)
        PACKAGE.prepare_web(web, "")
        for path, data in PACKAGE.artwork().items():
            (contents / "Resources" / path).write_bytes(data)

        url = "https://example.org/source?x=1&y=2"
        PACKAGE.add_web_source_offer(web, url)
        page = (web / "index.html").read_text(encoding="utf-8")
        links = SourceLinks(page).links
        self.assertEqual([section for section, _ in links], ["connection", "bareum-source-template"])
        for _, link in links:
            self.assertEqual(link["href"], url)
            self.assertEqual(link["target"], "_blank")
            self.assertEqual(set(link["rel"].split()), {"noopener", "noreferrer"})
            self.assertEqual(link["referrerpolicy"], "no-referrer")
        self.assertEqual(page.count("Source code · AGPL-3.0"), 2)
        self.assertEqual(page.count("소스 코드 · AGPL-3.0"), 2)
        self.assertIn('href="/bareum-source.css"', page)
        panels = (web / "panels.js").read_text(encoding="utf-8")
        self.assertIn("content.prepend($('bareum-source-template').content.cloneNode(true))", panels)
        verify_artwork(contents, PACKAGE.NAME)

        duplicate = web / "renamed-resource.bin"
        for original in ("web/icon.svg", "web/icon-180.png", "macos/Packaging/TailRemote.icns", "web/viewer.webmanifest"):
            shutil.copyfile(PACKAGE.ROOT / original, duplicate)
            with self.assertRaisesRegex(ValueError, "Original artwork in bundle"):
                verify_artwork(contents, PACKAGE.NAME)
        duplicate.write_bytes(b"fixture")
        (web / "index.html").write_text(page.replace("</head>",
            '<link rel="apple-touch-startup-image" href="/other.png"></head>'), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "web startup screen"):
            verify_artwork(contents, PACKAGE.NAME)


if __name__ == "__main__":
    unittest.main()
