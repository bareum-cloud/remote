import sys
from html import escape
from pathlib import Path
from shutil import copy2
from urllib.parse import urlsplit
from zipfile import ZipFile

CONFIG = Path(__file__).resolve().parents[1] / "macos/Packaging/BareumSourceURL.txt"
ROOT_NOTICES = ("LICENSE", "NOTICE.bareum.md", "THIRD_PARTY_LICENSES.md")


def read_source_url(path=CONFIG):
    value = path.read_text(encoding="utf-8").strip()
    try:
        url = urlsplit(value)
        valid = (value.startswith("https://") and url.hostname and url.port != 0
                 and url.username is None and url.password is None
                 and not any(char.isspace() or ord(char) < 32 or char in "\\<>\"" for char in value))
    except ValueError:
        valid = False
    if not valid:
        raise ValueError("BareumSourceURL.txt must contain one nonempty HTTPS source URL without credentials")
    return value


def replace_once(text, marker, replacement):
    if text.count(marker) != 1:
        raise ValueError(f"Expected one source offer insertion point: {marker}")
    return text.replace(marker, replacement, 1)


def add_web_source_offer(web, url):
    link = (f'<a class="bareum-source-offer" href="{escape(url, quote=True)}" target="_blank" '
            'rel="noopener noreferrer" referrerpolicy="no-referrer">'
            '<span lang="en">Source code · AGPL-3.0</span>'
            '<span lang="ko">소스 코드 · AGPL-3.0</span></a>')
    page = web / "index.html"
    text = page.read_text(encoding="utf-8")
    marker = '<link rel="stylesheet" href="/style.css" />'
    text = replace_once(text, marker, marker + '<link rel="stylesheet" href="/bareum-source.css">')
    marker = '<div class="connectionActions">'
    text = replace_once(text, marker, link + marker)
    marker = '<template id="displayMode">'
    text = replace_once(text, marker, '<template id="bareum-source-template">' + link + '</template>' + marker)
    page.write_text(text, encoding="utf-8")

    panels = web / "panels.js"
    text = panels.read_text(encoding="utf-8")
    marker = "    syncDataSaverUi = streamPanel.syncDataSaverUi;"
    text = replace_once(text, marker,
                        "    content.prepend($('bareum-source-template').content.cloneNode(true));\n" + marker)
    panels.write_text(text, encoding="utf-8")
    copy2(Path(__file__).with_name("bareum-source.css"), web / "bareum-source.css")


def check_windows_zip(path):
    with ZipFile(path) as archive:
        files = {Path(name).name: archive.read(name) for name in archive.namelist() if not name.endswith("/")}
    root = CONFIG.parents[2]
    for name in ROOT_NOTICES:
        if files.get(name, b"").replace(b"\r\n", b"\n") != (root / name).read_bytes().replace(b"\r\n", b"\n"):
            raise ValueError(f"Missing or different notice: {name}")
    page = files["index.html"].decode("utf-8")
    link = f'href="{escape(read_source_url(), quote=True)}"'
    scripts = b"".join(data for name, data in files.items() if name.endswith(".js"))
    if page.count(link) != 2 or b"bareum-source-template" not in scripts or "bareum-source.css" not in files:
        raise ValueError("The web page does not offer its source")


if __name__ == "__main__":
    action, target = sys.argv[1], Path(sys.argv[2])
    if action == "--web":
        add_web_source_offer(target, read_source_url())
    elif action == "--check-windows-zip":
        check_windows_zip(target)
    else:
        sys.exit(f"Unknown action: {action}")
