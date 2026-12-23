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

    def make_app(self, name, *signing, result=0):
        app = self.root / name / installer.APP_NAME
        executable = app / installer.EXECUTABLE
        executable.parent.mkdir(parents=True)
        source = self.root / "main.c"
        source.write_text('#include <stdio.h>\nint main(int c,char**v){FILE*f=fopen("%s","a");'
                          'fprintf(f,"%%s\\n",c>1?v[1]:"");fclose(f);return %d;}\n' % (self.log, result))
        subprocess.run(["xcrun", "clang", str(source), "-o", str(executable)], check=True)
        with (app / "Contents/Info.plist").open("wb") as stream:
            plistlib.dump({"CFBundleIdentifier": package.BUNDLE_ID, "CFBundleExecutable": package.EXECUTABLE}, stream)
        subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", *signing, str(app)],
                       check=True, capture_output=True)
        return app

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

    def test_uninstall_withdraws_the_route_first(self):
        real = subprocess.run

        def run(arguments, **options):
            # 데몬 조회만 「등록 안 됨」으로 바꾼다. 나머지는 실제로 실행한다.
            if arguments[0] == "launchctl":
                return subprocess.CompletedProcess(arguments, 113)
            return real(arguments, **options)

        for name, result in (("fails", 1), ("works", 0)):
            app = self.make_app(name, "--options", "runtime", result=result)
            self.log.unlink(missing_ok=True)
            with patch.object(installer.subprocess, "run", run), contextlib.redirect_stdout(io.StringIO()):
                if result:
                    with self.assertRaisesRegex(ValueError, "Serve route"):
                        installer.uninstall(app, self.root / "command", self.root / "trash")
                else:
                    installer.uninstall(app, self.root / "command", self.root / "trash")
            self.assertEqual(self.log.read_text(), "unpublish\n")
            self.assertEqual(app.exists(), bool(result))


if __name__ == "__main__":
    unittest.main()
