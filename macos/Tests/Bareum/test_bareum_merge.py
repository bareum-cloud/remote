import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "Sources/TailRemote"


class MergeTests(unittest.TestCase):
    def test_startup(self):
        app = (ROOT / "App.swift").read_text()
        self.assertNotIn("LoginItemService.configureIfNeeded", app)
        self.assertNotIn("host.updateDirect(", app)
        self.assertIn("bareumAccess?.start", app)
        self.assertNotIn("kSecCSDoNotValidateResources", (ROOT / "TSAccess.swift").read_text())

    def test_disabled_updates(self):
        for name in ("Updater", "UpdaterInstall"):
            self.assertNotIn("updates.tailremote.com", (ROOT / (name + ".swift")).read_text())
        for method in ("startAutomaticChecks", "checkForUpdates", "prepareAvailableUpdate", "retryInstall"):
            body = (ROOT / "Updater.swift").read_text().split("func " + method + "(", 1)[1]
            self.assertIn("guard updatesConfigured", body.split("\n    }", 1)[0])

    def test_admission(self):
        host = (ROOT / "HostController.swift").read_text().split("func handle(", 1)[1]
        self.assertLess(host.index("try BareumAdmission.check()"), host.index("checkIfStale()"))
        self.assertIn("try BareumAdmission.check()", (ROOT / "TailHTTP.swift").read_text())
        self.assertIn("guard BareumGateState.allowsBonjour", (ROOT / "DirectNetworkBonjour.swift").read_text())

    def test_input_queue_does_not_wait_for_main(self):
        for name in ("PlatformInput", "PlatformStylus", "KeyCodeMap", "TextFocusProbe"):
            self.assertNotIn("main.sync", (ROOT / "Platform" / (name + ".swift")).read_text())


if __name__ == "__main__":
    unittest.main()
