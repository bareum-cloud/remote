import re
from html import escape
from pathlib import Path
from shutil import copy2
from urllib.parse import urlsplit

CONFIG = Path(__file__).resolve().parents[1] / "macos/Packaging/BareumSourceURL.txt"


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
    marker = '<link rel="stylesheet" href="/style.css"'
    text = replace_once(text, marker, '<link rel="stylesheet" href="/bareum-source.css">' + marker)
    marker = '<div class="connectionActions">'
    text = replace_once(text, marker, link + marker)
    marker = '<template id="displayMode">'
    text = replace_once(text, marker, '<template id="bareum-source-template">' + link + '</template>' + marker)
    page.write_text(text, encoding="utf-8")

    panels = web / "panels.js"
    text = panels.read_text(encoding="utf-8")
    text, count = re.subn(r"\bsyncDataSaverUi\s*=\s*streamPanel\.syncDataSaverUi;",
                         r"content.prepend($('bareum-source-template').content.cloneNode(true));\n\g<0>", text)
    if count != 1:
        raise ValueError("Expected one stream settings insertion point")
    panels.write_text(text, encoding="utf-8")
    copy2(Path(__file__).with_name("bareum-source.css"), web / "bareum-source.css")
