#!/usr/bin/env python3
import argparse
import collections
import ipaddress
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import unicodedata
from importlib import import_module
from pathlib import Path
from unittest.mock import patch

from bareum_artwork import verify_artwork
from bareum_source_offer import read_source_url

PACKAGE = import_module("bareum-package")
INSTALLATION = import_module("bareum-installation")
ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = "28e6ea6"
CLI_UPSTREAM = "f35f252"
SOURCE = "macos/Sources/"
DOCS = ROOT / "docs/bareum"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True)


def original_changes():
    rows = []
    for row in git("diff", "--numstat", "--diff-filter=M", UPSTREAM, "--", "macos", "web", "windows").splitlines():
        added, removed, path = row.split("\t")
        if path.startswith((SOURCE, "macos/Tests/", "web/", "windows/")):
            rows.append(f"{path}\t{added}\t{removed}")
    return "\n".join(rows) + "\n"


def check_marks():
    expected = "\n".join("\t".join(row.split("\t")[:3]) for row in
                         (DOCS / "원본-고친-줄.tsv").read_text().splitlines()[1:]) + "\n"
    assert original_changes() == expected, "TailRemote 변경 줄 수 표가 실제 변경과 다릅니다."
    diff = git("diff", "--no-ext-diff", "--unified=0", "--diff-filter=M", UPSTREAM,
               "--", "macos/Sources", "macos/Tests", "web", "windows")
    path = ""
    for line in diff.splitlines():
        if line.startswith("+++ b/"):
            path = line[6:]
        elif line.startswith("+"):
            assert line.endswith("// Bareum"), f"변경 표시가 없습니다. {path}"


def source_inventory():
    patterns = {
        "shared": re.compile(
            r'com\.reddawn\.tailremote[\w.-]*|/var/run/tailremote(?:/input\.sock)?|'
            r'(?<!\d)(?:7443|7444|17581)(?!\d)|TAILREMOTE_SETTINGS_PATH|'
            r'TailRemote/settings\.json|(?<!BareumRemoteHost)TailRemoteClipboard|'
            r'_tailremote\._tcp\.|\btr_direct\b|/Applications/TailRemote\.app|"tailremote"'
        ),
        "app-name": re.compile(r'("TailRemote")'),
        "url": re.compile(r'https?://([a-zA-Z0-9.-]+)(?=[:/"\s]|$)'),
    }
    seen = collections.Counter()
    for scope in ("macos/Sources", "web"):
        for path in sorted((ROOT / scope).rglob("*")):
            if not path.is_file() or path.suffix not in {".swift", ".m", ".h", ".js", ".html", ".json", ".svg", ".webmanifest"}:
                continue
            rel = path.relative_to(ROOT).as_posix()
            text = path.read_text()
            assert "useUpstreamBehavior" not in text, f"시험 전용 호출이 남았습니다. {rel}"
            if rel.startswith(SOURCE):
                assert not re.search(r'\btailremote\s+(?:start|stop|status|url|update|display|direct|wake|--help)\b',
                                     text), f"TailRemote 명령 안내가 남았습니다. {rel}"
            for group, pattern in patterns.items():
                if group == "app-name" and not rel.startswith(SOURCE + "TailRemote/Bareum/"):
                    continue
                for value in pattern.findall(text):
                    seen[(group, rel, value)] += 1
    return seen


def check_sources():
    seen = source_inventory()
    expected = collections.Counter()
    for row in (DOCS / "원본-이름-허용.tsv").read_text().splitlines()[1:]:
        group, path, value, count, _reason = row.split("\t")
        expected[(group, path, value)] = int(count)
    assert seen == expected, f"허용 목록 차이가 있습니다. 추가 {seen - expected}, 누락 {collections.Counter(expected) - seen}"



def check_cli_contract():
    upstream = git("show", f"{CLI_UPSTREAM}:macos/Sources/TailRemote/CLI.swift")
    root = ROOT / "macos/Sources/TailRemote"
    commands = (root / "Bareum/BareumCLICommand.swift").read_text().split("    enum Display:")[0]
    accepted = set(re.findall(r'"([^"]+)"', upstream.split("static func shouldHandle", 1)[1].split("default:", 1)[0]))
    actual = set()
    for row in re.findall(r"(?m)^    case (.+)$", commands):
        for entry in row.split(", "):
            name = entry.split(" = ")[-1].strip('"')
            actual.add(name)
    assert actual == accepted | {"unpublish", "login-off"}, actual ^ accepted

    presentation = (root / "Bareum/BareumPresentation.swift").read_text()
    expected_help = upstream.split('puts("""', 1)[1].split('Troubleshooting & agent guide:', 1)[0]
    actual_help = presentation.split('let usage = """', 1)[1].split('"""', 1)[0]
    expected_help = expected_help.replace("TailRemote", "Bareum Remote").replace("tailremote", "bareum-remote")
    actual_help = actual_help.replace(r"\(productName)", "Bareum Remote").replace(r"\(commandName)", "bareum-remote")
    assert [row.split() for row in actual_help.strip().splitlines()] == [
        row.split() for row in expected_help.strip().splitlines()
    ], "도움말의 명령, 인자 또는 차례가 TailRemote 2.4.0과 다릅니다."

    cli = (root / "CLI.swift").read_text()
    pattern = r'"(Device|Version|Host|Status|URL|Direct|Displays|Sessions|LastError|DisplayErr|Peers):'
    def status_labels(source):
        renderer = source.split("func emitStatus(", 1)[1].split("func parseJSON", 1)[0]
        return list(dict.fromkeys(re.findall(pattern, renderer)))
    assert status_labels(upstream) == status_labels(cli), (status_labels(upstream), status_labels(cli))


def check_uninstall_command_support():
    app = Path("fixture.app")
    both = "bareum-remote unpublish\nbareum-remote login-off"
    for version, marker, usage, result, expected in [
        ("1.2.0", None, "bareum-remote unpublish", 0, False),
        ("1.2.0", None, both, 0, True),
        ("1.2.1", True, "", 0, True),
        ("1.2.1", None, "", 0, False),
        ("9.0.0", False, both, 0, False),
        ("9.0.0", None, both, 1, False),
        ("9.0.0", None, both + "-other", 0, False),
    ]:
        info = {"CFBundleShortVersionString": version}
        if marker is not None:
            info["BareumUninstallCommands"] = marker
        with patch.object(INSTALLATION.subprocess, "run", return_value=subprocess.CompletedProcess(
                [], result, stdout=usage)) as run:
            try:
                INSTALLATION.require_uninstall_commands(app, info)
            except ValueError:
                assert not expected, info
            else:
                assert expected, info
            if marker is None:
                assert run.call_count == 1
                assert run.call_args.args[0] == [str(app / INSTALLATION.EXECUTABLE), "--help"]
            else:
                run.assert_not_called()


def check_virtual_display():
    native = (ROOT / "macos/Sources/VirtualDisplay/TVVirtualMonitor.m").read_text()
    identity = (ROOT / "macos/Sources/TailRemote/Bareum/BareumIdentity.swift").read_text()
    display = (ROOT / "macos/Sources/TailRemote/Platform/PlatformDisplays.swift").read_text()
    for field, argument, constant in (
        ("vendorID", "vendorID", "displayVendorID"),
        ("productID", "productID", "displayProductID"),
        ("serialNum", "serialNumber", "displaySerialNumber"),
    ):
        assignments = re.findall(rf"descriptor\.{field}\s*=\s*([^;]+);", native)
        assert [value.strip() for value in assignments] == [argument], f"가상 화면 {field}가 고정됐습니다."
        assert re.search(rf"\b{argument}:\s*{constant}\b", identity), f"가상 화면 {field} 인자가 빠졌습니다."
    assert "BareumIdentity.makeVirtualMonitor()" in display


def check_private_literals():
    diff = git("diff", "--unified=0", UPSTREAM, "--")
    # GitHub 실행기의 계정(runner)은 사람 이름이 아니라 소스의 낱말과 겹친다
    account = "" if os.environ.get("GITHUB_ACTIONS") == "true" else os.environ.get("USER", "")
    doc_networks = tuple(map(ipaddress.ip_network, ["127.0.0.0/8", "0.0.0.0/32", "192.0.2.0/24",
                                                    "198.51.100.0/24", "203.0.113.0/24"]))
    for block in re.split(r"(?m)^diff --git ", diff)[1:]:
        path = block.splitlines()[0].split(" b/", 1)[-1]
        removed = "\n".join(line[1:] for line in block.splitlines()
                            if line.startswith("-") and not line.startswith("---"))
        added = "\n".join(line[1:] for line in block.splitlines()
                          if line.startswith("+") and not line.startswith("+++"))
        assert not re.search(r"/Users/[A-Za-z0-9._-]+/", added), f"개인 홈 경로가 들어갔습니다. {path}"
        if len(account) >= 5:
            assert not re.search(rf"\b{re.escape(account)}\b", added, re.IGNORECASE), f"개인 계정 이름이 들어갔습니다. {path}"
        assert not (set(re.findall(r"[\w.-]+\.ts\.net\b", added, re.I)) -
                    set(re.findall(r"[\w.-]+\.ts\.net\b", removed, re.I))), f"테일넷 호스트가 들어갔습니다. {path}"
        for address in set(re.findall(r"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])", added)):
            if address in removed:
                continue
            try:
                ip = ipaddress.ip_address(address)
            except ValueError:
                continue
            prefix = address + "/"
            if path == "scripts/test-bareum-host.py" and prefix in added:
                continue
            assert any(ip in network for network in doc_networks), f"예시 밖 IP가 들어갔습니다. {path}"


def normalized(value):
    return unicodedata.normalize("NFC", value).casefold()


def git_blob(revision, path):
    result = subprocess.run(
        ["git", "show", f"{revision}:{path}"], cwd=ROOT, capture_output=True, check=False,
    )
    if result.returncode != 0:
        raise AssertionError("변경 파일을 Git에서 읽을 수 없습니다.")
    return result.stdout.decode("utf-8", errors="ignore")


def check_internal_names():
    configured = os.environ.get("BAREUM_INTERNAL_NAMES_FILE")
    if not configured:
        print("!!!!!!!! 내부 이름 검사 건너뜀: 외부 목록이 지정되지 않았습니다. !!!!!!!!", file=sys.stderr)
        return
    try:
        list_path = Path(configured).expanduser().resolve(strict=True)
        if list_path.is_relative_to(ROOT):
            raise ValueError
        terms = tuple(normalized(line.strip()) for line in list_path.read_text().splitlines() if line.strip())
        if not terms:
            raise ValueError
    except (OSError, UnicodeError, ValueError):
        raise AssertionError("내부 이름 목록을 읽을 수 없습니다. 저장소 밖에 있는 파일이 필요합니다.") from None

    def check(value, location):
        if any(term in normalized(value) for term in terms):
            raise AssertionError(f"내부 이름이 발견됐습니다. 검사 위치: {location}")

    def paths(*args):
        return filter(None, git(args[0], "-z", *args[1:]).split("\0"))

    for revision in git("rev-list", f"{UPSTREAM}..HEAD").splitlines():
        label = revision[:12]
        check(git("show", "-s", "--format=%B", revision), f"커밋 글 {label}")
        for path in paths("diff-tree", "--no-commit-id", "--name-only", "--no-renames", "-r", revision):
            check(path, f"커밋 경로 {label}")
        for path in paths("diff-tree", "--no-commit-id", "--name-only", "--no-renames",
                          "--diff-filter=AMT", "-r", revision):
            check(git_blob(revision, path), f"커밋 파일 {label}")

    for path in paths("diff", "--cached", "--name-only", "--no-renames", UPSTREAM):
        check(path, "인덱스 경로")
    for path in paths("diff", "--cached", "--name-only", "--no-renames", "--diff-filter=AMT", UPSTREAM):
        check(git_blob("", path), "인덱스 파일")

    worktree_paths = set(paths("diff", "--name-only", "--no-renames", UPSTREAM))
    worktree_paths.update(paths("ls-files", "--others", "--exclude-standard"))
    for path in worktree_paths:
        check(path, "작업 경로")
        candidate = ROOT / path
        if candidate.is_symlink():
            check(os.readlink(candidate), "작업 파일")
        elif candidate.is_file():
            check(candidate.read_bytes().decode("utf-8", errors="ignore"), "작업 파일")
    print("check_internal_names OK")

def check_bundle(app, *, run_cli=True):
    contents = app / "Contents"
    with (contents / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    assert [info[k] for k in ("CFBundleIdentifier", "CFBundleExecutable",
                              "CFBundleDisplayName", "CFBundleShortVersionString",
                              "UPDATE_BASE_URL", "BAREUM_SOURCE_URL")] == [
        "cloud.bareum.remote-host", "BareumRemoteHost", "Bareum Remote", "1.3.2", "", read_source_url()]
    assert (info["BareumUpstreamVersion"], info["BareumUpstreamCommit"]) == ("2.5.1", UPSTREAM)
    daemons = list((contents / "Library/LaunchDaemons").glob("*.plist"))
    assert [path.name for path in daemons] == ["cloud.bareum.remote-host.daemon.plist"]
    with daemons[0].open("rb") as stream:
        daemon = plistlib.load(stream)
    assert daemon["Label"] == daemons[0].stem
    assert daemon["BundleProgram"] == "Contents/MacOS/BareumRemoteHost"
    assert daemon["ProgramArguments"] == [daemon["BundleProgram"], "--daemon"]
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    PACKAGE.check_signature(app)

    resources = contents / "Resources"
    web = resources / "Web"
    scripts = list(web.rglob("*.js"))
    for path in scripts:
        subprocess.run(["node", "--input-type=module", "--check"], input=path.read_bytes(), check=True)
    js = "\n".join(path.read_text() for path in scripts)
    assert js.count('"/i18n"') + js.count("'/i18n'") == 1
    assert (web / "i18n/ko.json").is_file()
    html = (web / "index.html").read_text()
    assert "apple-itunes-app" not in html and "<title>Bareum Remote</title>" in html
    assert html.count('class="bareum-source-offer"') == 2
    assert 'href="/bareum-source.css"' in html and (web / "bareum-source.css").is_file()
    assert "bareum-source-template" in js
    assert info["CFBundleIconFile"] == "TailRemote.icns"
    verify_artwork(contents, info["CFBundleDisplayName"])
    for name in ("LICENSE", "NOTICE.bareum.md", "THIRD_PARTY_LICENSES.md"):
        assert (resources / name).read_bytes() == (ROOT / name).read_bytes(), name
    for path in contents.rglob("*"):
        if path.is_file():
            assert b"tailremote.com" not in path.read_bytes().lower(), path.name

    if not run_cli:
        return
    exec_path = contents / "MacOS" / info["CFBundleExecutable"]
    # 꾸러미 시험에서는 자식 프로세스와 접속을 막는다.
    profile = '(version 1)(allow default)(deny network*)' + (
        f'(deny process-exec (require-not (literal {json.dumps(str(exec_path), ensure_ascii=False)})))'
    )
    with tempfile.TemporaryDirectory(prefix="bareum-cli-") as fixture:
        for args, status in [(("--help",), 0), (("help",), 0), (("-h",), 0),
                             (("display",), 1), (("direct",), 1)]:
            result = subprocess.run(
                ["/usr/bin/sandbox-exec", "-p", profile, exec_path, *args], capture_output=True, text=True,
                env={"PATH": "/usr/bin:/bin", "BAREUM_REMOTE_SETTINGS_PATH": str(Path(fixture) / "settings.json")},
                timeout=10,
            )
            assert result.returncode == status, f"명령 종료값이 다릅니다. {args}"
            output = result.stdout + result.stderr
            assert "bareum-remote" in output, f"사용 안내에 새 명령이 없습니다. {args}"
            assert not re.search(r"\btailremote\s+--help", output)
            if status == 0:
                assert all(f"bareum-remote {name}" not in output
                           for name in ("unpublish", "login-on", "login-off", "code"))
                assert info["BareumUninstallCommands"] is True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--bundle", type=Path)
    parser.add_argument("--no-app-exec", action="store_true", help="inspect the bundle without running its executable")
    args = parser.parse_args()
    for check in (check_cli_contract, check_uninstall_command_support, check_marks, check_sources,
                  check_virtual_display, check_private_literals):
        check()
        print(check.__name__ + " OK")
    check_internal_names()
    if args.bundle:
        check_bundle(args.bundle.resolve(strict=True), run_cli=not args.no_app_exec)
        print("check_bundle OK")


if __name__ == "__main__":
    main()
