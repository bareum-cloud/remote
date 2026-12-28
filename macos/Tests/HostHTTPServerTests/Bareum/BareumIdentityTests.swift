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

    // 원본과 같은 포트는 함께 열린다. 고를 때와 파일에서 읽을 때 모두 막는다.
    @MainActor
    func testOriginalPortsAreRefusedAndNotReadFromTheFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        for port in [7443, 7444, 17581, 7453, 17591, 80] {
            XCTAssertFalse(DirectNetworkConfig.isValidPort(port), "\(port)")
            for token in [#","token":"A3K9M7""#, ""] {
                try Data(#"{"directNetwork":{"enabled":true,"port":\#(port)\#(token)}}"#.utf8).write(to: url)
                let loaded = SettingsStore.loadDirectNetwork(from: url)
                XCTAssertTrue(loaded.enabled)
                XCTAssertEqual(loaded.port, BareumIdentity.lanPort)
            }
            let host = HostController()
            host.directConfig = DirectNetworkConfig()
            let message = await withCheckedContinuation { cont in
                host.updateDirect(port: UInt16(port)) { result in
                    if case .failure(let error) = result { cont.resume(returning: error.localizedDescription) } else { cont.resume(returning: "") }
                }
            }
            XCTAssertTrue(message.contains("7444"))
            XCTAssertEqual(host.directConfig.port, BareumIdentity.lanPort)
        }
        XCTAssertTrue(DirectNetworkConfig.isValidPort(Int(BareumIdentity.lanPort)))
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
        updater.checkIfStale()
        updater.prepareAvailableUpdate(install: true)
        updater.retryInstall()
        XCTAssertFalse(updater.installAvailableForRemote())
        updater.fetchManifest { result in
            if case .success = result { XCTFail() }
        }
        XCTAssertFalse(AppUpdater.shared.updatesConfigured)
        XCTAssertNil(updater.availableRelease)
    }
}
