#!/usr/bin/env python3
import argparse
import ctypes
import fcntl
import os
import plistlib
import subprocess
import tempfile
from pathlib import Path

from importlib import import_module

PACKAGE = import_module("bareum-package")
APP_NAME = PACKAGE.NAME + ".app"
EXECUTABLE = Path("Contents/MacOS") / PACKAGE.EXECUTABLE
COMMAND = "bareum-remote"
RENAME_SWAP = 0x00000002
RENAME_EXCL = 0x00000004


def rename(src, dst, mode):
    rename_ex = ctypes.CDLL(None, use_errno=True).renamex_np
    rename_ex.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    rename_ex.restype = ctypes.c_int
    if rename_ex(os.fsencode(src), os.fsencode(dst), mode) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(dst))


def occupied(path):
    return path.exists() or path.is_symlink()


def require_host(app):
    if app.is_symlink() or not app.is_dir():
        raise ValueError(f"Not a Bareum Remote host bundle: {app}")
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if (info.get("CFBundleIdentifier"), info.get("CFBundleExecutable")) != (PACKAGE.BUNDLE_ID, PACKAGE.EXECUTABLE):
        raise ValueError(f"A different app occupies {app}")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    return info


def owns_link(link, target):
    return link.is_symlink() and link.resolve(strict=False) == target


# 앱이 없으면 로그인 항목과 게시를 대신 풀 수 없다. 무엇이 남고 어디에서 지우는지 알린다.
NOT_INSTALLED = f"""{PACKAGE.NAME} is not installed in the selected directory. Nothing was changed.
Only the app itself can undo its own Launch at Login registration. If the app was moved, put it back and run this again.
If it was deleted, remove {PACKAGE.NAME} in System Settings > General > Login Items.
Then check `tailscale serve status`. Only if port 7453 still points to 127.0.0.1:17591, run `tailscale serve --https=7453 off`."""


def require_uninstall_user():
    if os.getuid() == 0 or os.geteuid() == 0:
        raise ValueError("Cannot uninstall as root. Run as the user who registered Launch at Login.")


def require_uninstall_commands(app, info):
    # 서명된 지원 표시가 없는 꾸러미만 예전 도움말에서 명령을 확인한다.
    if "BareumUninstallCommands" in info:
        if info["BareumUninstallCommands"] is True:
            return
        raise ValueError("This bundle does not support safe uninstall. Install the current version first.")
    try:
        help_result = subprocess.run([str(app / EXECUTABLE), "--help"], capture_output=True,
                                     text=True, timeout=10)
    except (OSError, UnicodeError, subprocess.TimeoutExpired) as error:
        raise ValueError("Could not read the app's help to verify uninstall commands.") from error
    if help_result.returncode != 0:
        raise ValueError("The app's help command failed. Could not verify uninstall commands.")
    rows = (line.split() for line in help_result.stdout.splitlines())
    commands = {row[1] for row in rows if len(row) >= 2 and row[0] == COMMAND}
    for command in ("unpublish", "login-off"):
        if command not in commands:
            raise ValueError(f"This app does not support {command}. Install the current version first.")


def turn_off_login(app):
    if subprocess.run([str(app / EXECUTABLE), "login-off"]).returncode != 0:
        raise ValueError("Launch at Login was not confirmed as off. The app was left in place.")


def withdraw_route(app):
    # 창의 「테일넷 접속 허용」을 끌 때와 같은 함수가 우리 게시만 지우고 다시 읽어 확인한다.
    if subprocess.run([str(app / EXECUTABLE), "unpublish"]).returncode != 0:
        raise ValueError("The Serve route was not confirmed as removed. The app was left in place.")


def install(source, app, link, application_dirs=None):
    require_host(source)
    PACKAGE.check_signature(source)
    if application_dirs is None:
        application_dirs = (Path("/Applications"), Path.home() / "Applications")
    for directory in application_dirs:
        other = directory.resolve() / APP_NAME
        if other != app and occupied(other):
            require_host(other)
    target = app / EXECUTABLE
    if occupied(link) and not owns_link(link, target):
        raise ValueError(f"A different command occupies {link}")
    replacing = occupied(app)
    if replacing:
        require_host(app)
    stage = Path(tempfile.mkdtemp(prefix=".bareum-install-", dir=app.parent))
    staged_app = stage / APP_NAME
    subprocess.run(["ditto", str(source), str(staged_app)], check=True)
    require_host(staged_app)
    rename(staged_app, app, RENAME_SWAP if replacing else RENAME_EXCL)
    try:
        if not owns_link(link, target):
            link.symlink_to(target)
    except OSError:
        if replacing:
            rename(staged_app, app, RENAME_SWAP)
        else:
            rename(app, staged_app, RENAME_EXCL)
        raise
    if replacing:
        print(f"Previous app: {staged_app}")
    else:
        stage.rmdir()
    print(f"Installed {app} ({link})")


def uninstall(app, link, trash):
    require_uninstall_user()
    if not occupied(app):
        raise ValueError(NOT_INSTALLED)
    require_uninstall_commands(app, require_host(app))
    check = subprocess.run(["launchctl", "print", f"system/{PACKAGE.DAEMON}"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if check.returncode == 0:
        raise ValueError("Turn off Remote Unlock in Bareum Remote before uninstalling.")
    withdraw_route(app)
    turn_off_login(app)
    trash.mkdir(parents=True, exist_ok=True)
    recovery = Path(tempfile.mkdtemp(prefix="Bareum-Remote-", dir=trash))
    moved = recovery / APP_NAME
    rename(app, moved, RENAME_EXCL)
    # 이동한 뒤에는 링크가 가리키던 파일이 없어도 소유 여부를 확인할 수 있다.
    try:
        if owns_link(link, app / EXECUTABLE):
            link.unlink()
    except OSError:
        rename(moved, app, RENAME_EXCL)
        raise
    print(f"Moved app to {moved}. Settings were preserved.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("install", "uninstall"))
    parser.add_argument("bundle", nargs="?", type=Path)
    parser.add_argument("--applications-dir", type=Path, default=Path.home() / "Applications")
    parser.add_argument("--bin-dir", type=Path, default=Path.home() / ".local/bin")
    parser.add_argument("--trash-dir", type=Path, default=Path.home() / ".Trash")
    args = parser.parse_args()
    if (args.action == "install") != (args.bundle is not None):
        parser.error("Install requires a packaged app. Uninstall takes no bundle path.")
    apps = args.applications_dir.expanduser().resolve()
    bins = args.bin_dir.expanduser().resolve()
    app = apps / APP_NAME
    link = bins / COMMAND
    if args.action == "install":
        apps.mkdir(parents=True, exist_ok=True)
        bins.mkdir(parents=True, exist_ok=True)
    try:
        if args.action == "uninstall":
            require_uninstall_user()
        if not apps.is_dir():
            raise ValueError(NOT_INSTALLED)
        fd = os.open(apps / ".bareum-remote.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "r+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if args.action == "install":
                install(args.bundle.expanduser().absolute(), app, link)
            else:
                uninstall(app, link, args.trash_dir.expanduser().resolve())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, str(error) + "\n")


if __name__ == "__main__":
    main()
