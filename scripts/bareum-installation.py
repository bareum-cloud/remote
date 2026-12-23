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


def owns_link(link, target):
    return link.is_symlink() and link.resolve(strict=False) == target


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
    require_host(app)
    check = subprocess.run(["launchctl", "print", f"system/{PACKAGE.DAEMON}"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if check.returncode == 0:
        raise ValueError("Turn off Remote Unlock in Bareum Remote before uninstalling.")
    withdraw_route(app)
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
        if not apps.is_dir():
            raise ValueError("Bareum Remote is not installed in the selected directory.")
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
