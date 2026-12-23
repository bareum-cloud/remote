import Foundation
import XCTest
@testable import TailRemote

final class BareumIdentityTests: XCTestCase {
    func testSharedResourcesHaveDistinctIdentities() {
        XCTAssertEqual(TSAccess.localPort, 17591)
        XCTAssertEqual(TSAccess.remotePort, 7453)
        XCTAssertEqual(DirectNetworkConfig.defaultPort, 7454)
        XCTAssertEqual(DirectNetworkAdvertiser.serviceType, "_bareumremote._tcp.")
        XCTAssertEqual(InstalledAppBundle.expectedBundleIdentifier, "cloud.bareum.remote-host")
        XCTAssertEqual(BareumIdentity.settingsDirectory, "BareumRemoteHost")
        XCTAssertEqual(BareumIdentity.settingsEnvironmentKey, "BAREUM_REMOTE_SETTINGS_PATH")
        XCTAssertEqual(BareumIdentity.clipboardDirectory, "BareumRemoteHostClipboard")
        XCTAssertEqual(BareumIdentity.daemonLabel, "cloud.bareum.remote-host.daemon")
        XCTAssertEqual(BareumIdentity.socketPath, "/var/run/bareum-remote-host/input.sock")
        XCTAssertEqual(BareumIdentity.commandName, "bareum-remote")
        XCTAssertNotEqual(BareumIdentity.displayVendorID, 0x5456)
        XCTAssertNotEqual(BareumIdentity.displayProductID, 1)
        XCTAssertNotEqual(BareumIdentity.displaySerialNumber, 1)
    }

    func testBlankSystemDisplayNameUsesProductFallback() {
        XCTAssertEqual(BareumIdentity.resolvedDisplayName("", virtual: false), "Display")
        XCTAssertEqual(BareumIdentity.resolvedDisplayName(" ", virtual: true), "Bareum Remote Display")
        XCTAssertEqual(BareumIdentity.resolvedDisplayName("Fixture", virtual: true), "Fixture")
    }

    @MainActor
    func testEmptyUpdateURLDoesNotCreateNetworkSession() {
        let updater = AppUpdater(manifestURL: nil, makeSessionConfiguration: {
            XCTFail("An empty update URL must not start a request")
            return .ephemeral
        })
        updater.startAutomaticChecks()
        updater.checkForUpdates(manual: true) { XCTAssertNotNil($0) }
        updater.checkForUpdates(manual: false) { XCTAssertNil($0) }
        updater.retryInstall()
        XCTAssertNil(updater.availableRelease)
    }
}
