import base64
import hashlib
import json
import struct
import zlib
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IMAGE_SUFFIXES = {".icns", ".ico", ".png", ".svg", ".webp", ".jpg", ".jpeg", ".gif", ".webmanifest"}
FRAME = (240, 255, 251, 255)
CHECK = (91, 235, 196, 255)


def icon_png(size, *, template=False):
    rows = []
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            if template:
                pixel = icon_pixel(38 + x * 180 // size, 42 + y * 180 // size)
                row.extend((0, 0, 0, 255 if pixel in (FRAME, CHECK) else 0))
            else:
                row.extend(icon_pixel(x * 256 // size, y * 256 // size))
        rows.append(row)

    def chunk(tag, payload):
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload))

    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"".join(rows)))
            + chunk(b"IEND", b""))


def icon_pixel(x, y):
    dx = max(0, 44 - x, x - 211)
    dy = max(0, 44 - y, y - 211)
    if dx * dx + dy * dy > 44 * 44:
        return (0, 0, 0, 0)
    frame = (55 <= x < 201 and 68 <= y < 174
             and (x < 65 or x >= 191 or y < 78 or y >= 164))
    stand = (123 <= x < 133 and 173 <= y < 191) or (100 <= x < 156 and 187 <= y < 197)
    if frame or stand:
        return FRAME
    check = (93 <= x < 126 and abs(y - (124 + x - 93)) <= 5
             or 123 <= x < 169 and abs(y - (154 - (x - 123))) <= 5)
    if check:
        return CHECK
    return (12, 49 + y // 8, 62 + y // 12, 255)


def artwork():
    png = icon_png(256)
    entry = b"ic08" + struct.pack(">I", len(png) + 8) + png
    icns = b"icns" + struct.pack(">I", len(entry) + 8) + entry
    data = base64.b64encode(png).decode("ascii")
    svg = ('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
           'viewBox="0 0 256 256">'
           f'<image width="256" height="256" xlink:href="data:image/png;base64,{data}"/></svg>\n')
    return {"TailRemote.icns": icns, "BareumStatus.png": icon_png(36, template=True),
            "Web/icon.svg": svg.encode("ascii"), "Web/icon-180.png": icon_png(180)}


def digest(data):
    return hashlib.sha256(data).digest()


class StartupArtwork(HTMLParser):
    def __init__(self, page):
        super().__init__()
        self.links = []
        self.connection_images = []
        self.in_brand = False
        self.feed(page)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "link":
            for rel in attrs.get("rel", "").lower().split():
                if rel == "manifest" or "icon" in rel or rel == "apple-touch-startup-image":
                    self.links.append((rel, attrs.get("href")))
        if tag == "div" and "connectionBrand" in attrs.get("class", "").split():
            self.in_brand = True
        if self.in_brand and tag == "img":
            self.connection_images.append(attrs.get("src"))

    def handle_endtag(self, tag):
        if tag == "div":
            self.in_brand = False


def verify_artwork(contents, product_name):
    originals = {}
    for directory in ("web", "macos/Packaging", "windows/Packaging", "docs/assets"):
        for path in (ROOT / directory).rglob("*"):
            if path.is_file() and path.suffix.lower() in IMAGE_SUFFIXES:
                originals[digest(path.read_bytes())] = path.relative_to(ROOT)
    for path in contents.rglob("*"):
        if path.is_file() and (original := originals.get(digest(path.read_bytes()))):
            raise ValueError(f"Original artwork in bundle: {path.relative_to(contents)} matches {original}")

    resources = contents / "Resources"
    for name, expected in artwork().items():
        if digest((resources / name).read_bytes()) != digest(expected):
            raise ValueError(f"Unexpected artwork: {name}")

    web = resources / "Web"
    manifest = json.loads((web / "viewer.webmanifest").read_text(encoding="utf-8"))
    if (manifest.get("name") != product_name or manifest.get("short_name") != product_name
            or [icon["src"] for icon in manifest["icons"]] != ["/icon.svg", "/icon-180.png"]
            or manifest.get("screenshots") or any(item.get("icons") for item in manifest.get("shortcuts", []))):
        raise ValueError("Unexpected artwork or name in the web manifest")
    page = StartupArtwork((web / "index.html").read_text(encoding="utf-8"))
    if (set(page.links) != {("manifest", "/viewer.webmanifest"), ("icon", "/icon.svg"),
                            ("apple-touch-icon", "/icon-180.png")}
            or page.connection_images != ["/icon.svg"]):
        raise ValueError("Unexpected artwork on the web startup screen")
