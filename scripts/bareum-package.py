#!/usr/bin/env python3
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import zlib
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
NAME = "Bareum Remote"
VERSION = "1.2.2"
BUNDLE_ID = "cloud.bareum.remote-host"
EXECUTABLE = "BareumRemoteHost"
DAEMON = BUNDLE_ID + ".daemon"


def build_icon(path):
    size = 256
    rows = []
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            dx = max(0, 44 - x, x - 211)
            dy = max(0, 44 - y, y - 211)
            if dx * dx + dy * dy > 44 * 44:
                color = (0, 0, 0, 0)
            else:
                frame = (55 <= x < 201 and 68 <= y < 174
                         and (x < 65 or x >= 191 or y < 78 or y >= 164))
                stand = (123 <= x < 133 and 173 <= y < 191) or (100 <= x < 156 and 187 <= y < 197)
                check = (93 <= x < 126 and abs(y - (124 + x - 93)) <= 5
                         or 123 <= x < 169 and abs(y - (154 - (x - 123))) <= 5)
                color = (240, 255, 251, 255) if frame or stand else (
                    (91, 235, 196, 255) if check else (12, 49 + y // 8, 62 + y // 12, 255))
            row.extend(color)
        rows.append(row)

    def png_chunk(tag, payload):
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload))

    png = (b"\x89PNG\r\n\x1a\n"
           + png_chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
           + png_chunk(b"IDAT", zlib.compress(b"".join(rows)))
           + png_chunk(b"IEND", b""))
    entry = b"ic08" + struct.pack(">I", len(png) + 8) + png
    path.write_bytes(b"icns" + struct.pack(">I", len(entry) + 8) + entry)


def rewrite_plist(path, values):
    with path.open("rb") as stream:
        info = plistlib.load(stream)
    info.update(values)
    with path.open("wb") as stream:
        plistlib.dump(info, stream)


def prepare_web(web, help_url):
    cdn = "https://dl.tailremote.com/i18n"
    original_help = "https://tailremote.com/SKILL.md"
    replaced_cdn = 0
    removed_banner = 0
    shutil.copytree(ROOT / "web/i18n", web / "i18n", dirs_exist_ok=True)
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
        "BareumUpstreamVersion": "2.4.0", "BareumUpstreamCommit": "f35f252",
        "NSLocalNetworkUsageDescription": f"{NAME} connects your browser to this Mac.",
        "UPDATE_BASE_URL": "", "BAREUM_HELP_URL": help_url,
    })
    macos = contents / "MacOS"
    (macos / "TailRemote").rename(macos / EXECUTABLE)
    daemons = contents / "Library/LaunchDaemons"
    daemon = daemons / (DAEMON + ".plist")
    (daemons / "com.reddawn.tailremote.daemon.plist").rename(daemon)
    entry = "Contents/MacOS/" + EXECUTABLE
    rewrite_plist(daemon, {"Label": DAEMON, "BundleProgram": entry, "ProgramArguments": [entry, "--daemon"]})
    resources = contents / "Resources"
    build_icon(resources / "TailRemote.icns")
    prepare_web(resources / "Web", help_url)
    for name in ("LICENSE", "NOTICE.bareum.md"):
        shutil.copy2(ROOT / name, resources / name)


if __name__ == "__main__":
    if sys.argv[1] == "--check-signature":
        try:
            if check_signature(Path(sys.argv[2])):
                print("Ad-hoc signature: Remote Unlock stays off in this build. Set BAREUM_SIGN_IDENTITY for a release.")
        except ValueError as error:
            sys.exit(str(error))
    else:
        main(Path(sys.argv[1]))
