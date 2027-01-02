#!/usr/bin/env python3
import html.parser
import importlib
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

from bareum_artwork import verify_artwork
from bareum_source_offer import ROOT_NOTICES, add_web_source_offer, check_windows_zip, read_source_url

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
        url = "https://example.org/source?x=1&y=2"
        PACKAGE.prepare_web(web, "", url)
        for path, data in PACKAGE.artwork().items():
            (contents / "Resources" / path).write_bytes(data)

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
        self.assertLess(page.index('href="/style.css"'), page.index('href="/bareum-source.css"'))
        self.assertIn(".bareum-source-offer", (web / "bareum-source.css").read_text())
        for translation in web.glob("i18n/*.json"):
            self.assertNotIn("tailremote.com", translation.read_text().lower())
        self.assertIn(PACKAGE.NAME, (web / "i18n/ko.json").read_text())
        panels = web / "panels.js"
        self.assertIn("bareum-source-template", (panels if panels.exists() else web / "app.js").read_text())
        for path in web.rglob("*.js"):
            subprocess.run(["node", "--input-type=module", "--check"], input=path.read_bytes(), check=True)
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

    def windows_zip(self, *, offer=True, notices=ROOT_NOTICES):
        bundle = Path(tempfile.mkdtemp(dir=self.root)) / "TailRemote"
        shutil.copytree(PACKAGE.ROOT / "web", bundle / "Web")
        if offer:
            add_web_source_offer(bundle / "Web", read_source_url())
        subprocess.run([sys.executable, PACKAGE.ROOT / "scripts/minify-web.py", bundle / "Web"],
                       check=True, stdout=subprocess.DEVNULL)
        for name in notices:
            shutil.copy2(PACKAGE.ROOT / name, bundle / name)
        path = bundle.parent / "windows.zip"
        with zipfile.ZipFile(path, "w") as archive:
            for file in bundle.rglob("*"):
                if file.is_file():
                    archive.write(file, file.relative_to(bundle.parent))
        return path

    def test_windows_package_needs_notices_and_source_links(self):
        check_windows_zip(self.windows_zip())
        with self.assertRaisesRegex(ValueError, "does not offer its source"):
            check_windows_zip(self.windows_zip(offer=False))
        for missing in ROOT_NOTICES:
            with self.subTest(missing=missing), self.assertRaisesRegex(ValueError, missing):
                check_windows_zip(self.windows_zip(notices=[name for name in ROOT_NOTICES if name != missing]))


if __name__ == "__main__":
    unittest.main()
