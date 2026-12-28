#!/usr/bin/env python3
import os
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlsplit

from bareum_artwork import artwork, verify_artwork
from bareum_source_offer import add_web_source_offer, read_source_url

ROOT = Path(__file__).resolve().parents[1]
NAME = "Bareum Remote"
VERSION = "1.3.0"
BUNDLE_ID = "cloud.bareum.remote-host"
EXECUTABLE = "BareumRemoteHost"
DAEMON = BUNDLE_ID + ".daemon"


def rewrite_plist(path, values):
    with path.open("rb") as stream:
        info = plistlib.load(stream)
    info.update(values)
    with path.open("wb") as stream:
        plistlib.dump(info, stream)


def prepare_web(web, help_url, source_url):
    cdn = "https://dl.tailremote.com/i18n"
    original_help = "https://tailremote.com/SKILL.md"
    replaced_cdn = 0
    removed_banner = 0
    for path in web.rglob("*"):
        if path.suffix not in {".js", ".html", ".json", ".webmanifest", ".svg"}:
            continue
        text = path.read_text()
        replaced_cdn += text.count(cdn)
        text = text.replace(cdn, "/i18n").replace(original_help, help_url or NAME)
        text = text.replace("TailRemote", NAME)
        if path.name == "index.html":
            text, count = re.subn(r'<meta\b[^>]*\bname=["\']apple-itunes-app["\'][^>]*>\s*', "", text)
            removed_banner += count
        if "tailremote.com" in text.lower():
            raise ValueError(f"Original domain in {path.name}")
        path.write_text(text)
    if replaced_cdn != 1 or removed_banner != 1:
        raise ValueError("Expected one translation URL and one App Store banner")
    add_web_source_offer(web, source_url)
    # 원본 빌드는 번역 파일을 CDN에서 받는다. Bareum은 앱 안에 둔다.
    subprocess.run([sys.executable, ROOT / "scripts/minify-web.py", "--keep-i18n", web],
                   check=True, stdout=sys.stderr)


def check_signature(app):
    """강화 런타임이 없거나 권한이 붙은 앱을 거절하고, 인증서 없이 서명했는지를 돌려준다."""
    shown = subprocess.run(["codesign", "-d", "--verbose=2", str(app)], capture_output=True, text=True, check=True).stderr
    flags = re.search(r"^CodeDirectory .*\bflags=0x[0-9a-f]+\(([^)]*)\)", shown, re.MULTILINE)
    names = set(flags[1].split(",")) if flags else set()
    if "runtime" not in names:
        raise ValueError(f"Hardened runtime is missing: {app}")
    entitlements = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(app)],
                                  capture_output=True, check=True).stdout
    if entitlements.strip() and plistlib.loads(entitlements):
        raise ValueError(f"Unexpected entitlements: {app}")
    return "adhoc" in names


def main(app):
    source_url = read_source_url()
    help_url = os.environ.get("BAREUM_HELP_URL", "")
    if help_url:
        url = urlsplit(help_url)
        if (url.scheme != "https" or not url.hostname or url.username or url.password
                or "tailremote.com" in help_url.lower() or any(c in help_url for c in "'\"`\\<>\r\n")
                or "${" in help_url):
            raise ValueError("BAREUM_HELP_URL must be an HTTPS URL without credentials or source delimiters")

    contents = app / "Contents"
    rewrite_plist(contents / "Info.plist", {
        "CFBundleName": NAME, "CFBundleDisplayName": NAME,
        "CFBundleIdentifier": BUNDLE_ID, "CFBundleExecutable": EXECUTABLE,
        "CFBundleShortVersionString": VERSION, "CFBundleVersion": VERSION,
        "BareumUninstallCommands": True,
        "BareumUpstreamVersion": "2.5.1", "BareumUpstreamCommit": "28e6ea6",
        "NSLocalNetworkUsageDescription": f"{NAME} connects your browser to this Mac.",
        "UPDATE_BASE_URL": "", "BAREUM_HELP_URL": help_url, "BAREUM_SOURCE_URL": source_url,
    })
    macos = contents / "MacOS"
    (macos / "TailRemote").rename(macos / EXECUTABLE)
    daemons = contents / "Library/LaunchDaemons"
    daemon = daemons / (DAEMON + ".plist")
    (daemons / "com.reddawn.tailremote.daemon.plist").rename(daemon)
    entry = "Contents/MacOS/" + EXECUTABLE
    rewrite_plist(daemon, {"Label": DAEMON, "BundleProgram": entry, "ProgramArguments": [entry, "--daemon"]})
    resources = contents / "Resources"
    prepare_web(resources / "Web", help_url, source_url)
    for name, data in artwork().items():
        (resources / name).write_bytes(data)
    for name in ("LICENSE", "NOTICE.bareum.md", "THIRD_PARTY_LICENSES.md"):
        shutil.copy2(ROOT / name, resources / name)
    verify_artwork(contents, NAME)


if __name__ == "__main__":
    if sys.argv[1] == "--check-source-url":
        try:
            read_source_url()
        except (OSError, ValueError) as error:
            sys.exit(str(error))
    elif sys.argv[1] == "--check-signature":
        try:
            if check_signature(Path(sys.argv[2])):
                print("Ad-hoc signature: Remote Unlock stays off in this build. Set BAREUM_SIGN_IDENTITY for a release.")
        except ValueError as error:
            sys.exit(str(error))
    else:
        main(Path(sys.argv[1]))
