import contextlib
import importlib
import io
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "scripts"))
installer = importlib.import_module("bareum-installation")
package = installer.PACKAGE


class BareumScripts(unittest.TestCase):
    """실제로 서명한 작은 앱을 쓴다. 설치 폴더와 휴지통은 임시 폴더다."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="bareum-scripts-")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.log = self.root / "log"

    def make_app(self, name, *signing, fails="", usage="unpublish login-off"):
        app = self.root / name / installer.APP_NAME
        executable = app / installer.EXECUTABLE
        executable.parent.mkdir(parents=True)
        source = self.root / "main.c"
        source.write_text('#include <stdio.h>\n#include <string.h>\nint main(int c,char**v){const char*a=c>1?v[1]:"";'
                          'if(!strcmp(a,"--help")){puts("%s");return 0;}'
                          'FILE*f=fopen("%s","a");fprintf(f,"%%s\\n",a);fclose(f);return !strcmp(a,"%s");}\n'
                          % (usage, self.log, fails or "none"))
        subprocess.run(["xcrun", "clang", str(source), "-o", str(executable)], check=True)
        with (app / "Contents/Info.plist").open("wb") as stream:
            plistlib.dump({"CFBundleIdentifier": package.BUNDLE_ID, "CFBundleExecutable": package.EXECUTABLE}, stream)
        subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", *signing, str(app)],
                       check=True, capture_output=True)
        return app

    def uninstall(self, app):
        real = subprocess.run

        def run(arguments, **options):
            # 데몬 조회만 「등록 안 됨」으로 바꾼다. 나머지는 실제로 실행한다.
            if arguments[0] == "launchctl":
                return subprocess.CompletedProcess(arguments, 113)
            return real(arguments, **options)

        self.log.unlink(missing_ok=True)
        with patch.object(installer.subprocess, "run", run), contextlib.redirect_stdout(io.StringIO()):
            installer.uninstall(app, self.root / "command", self.root / "trash")

    def test_signature_check_requires_runtime_and_no_entitlements(self):
        self.assertTrue(package.check_signature(self.make_app("good", "--options", "runtime")))
        with self.assertRaisesRegex(ValueError, "Hardened runtime"):
            package.check_signature(self.make_app("plain"))
        entitlements = self.root / "entitlements.plist"
        entitlements.write_bytes(plistlib.dumps({"com.apple.security.cs.disable-library-validation": True}))
        with self.assertRaisesRegex(ValueError, "entitlements"):
            package.check_signature(self.make_app("weak", "--options", "runtime", "--entitlements", str(entitlements)))

    def test_unhardened_app_is_not_installed(self):
        target = self.root / "Applications" / installer.APP_NAME
        target.parent.mkdir()
        with self.assertRaisesRegex(ValueError, "Hardened runtime"):
            installer.install(self.make_app("plain"), target, self.root / "command", ())
        self.assertFalse(target.exists())
        with contextlib.redirect_stdout(io.StringIO()):
            installer.install(self.make_app("good", "--options", "runtime"), target, self.root / "command", ())
        self.assertTrue(target.is_dir())

    def test_uninstall_withdraws_the_route_and_login_item_before_moving(self):
        app = self.make_app("route", "--options", "runtime", fails="unpublish")
        with self.assertRaisesRegex(ValueError, "Serve route"):
            self.uninstall(app)
        self.assertEqual(self.log.read_text(), "unpublish\n")
        self.assertTrue(app.exists())

        app = self.make_app("login", "--options", "runtime", fails="login-off")
        with self.assertRaisesRegex(ValueError, "Launch at Login"):
            self.uninstall(app)
        self.assertEqual(self.log.read_text(), "unpublish\nlogin-off\n")
        self.assertTrue(app.exists())

        app = self.make_app("works", "--options", "runtime")
        self.uninstall(app)
        self.assertEqual(self.log.read_text(), "unpublish\nlogin-off\n")
        self.assertFalse(app.exists())

    def test_app_without_the_command_is_not_started(self):
        # 모르는 인자를 받은 앱은 창을 연다. 도움말에 없는 명령은 부르지 않는다.
        app = self.make_app("old", "--options", "runtime", usage="unpublish")
        with self.assertRaisesRegex(ValueError, "does not support login-off"):
            self.uninstall(app)
        self.assertFalse(self.log.exists())
        self.assertTrue(app.exists())

    def test_uninstall_explains_what_is_left_when_the_app_is_missing(self):
        folder = self.root / "empty"
        folder.mkdir()
        for apps in (folder, self.root / "absent"):
            arguments = ["bareum-installation.py", "uninstall", "--applications-dir", str(apps),
                         "--bin-dir", str(self.root / "bin"), "--trash-dir", str(self.root / "trash")]
            message = io.StringIO()
            with patch.object(sys, "argv", arguments), contextlib.redirect_stderr(message):
                with self.assertRaises(SystemExit) as stopped:
                    installer.main()
            self.assertEqual(stopped.exception.code, 1)
            for text in ("not installed", "Login Items", "tailscale serve status", "7453"):
                self.assertIn(text, message.getvalue())
        self.assertFalse((self.root / "trash").exists())


if __name__ == "__main__":
    unittest.main()
