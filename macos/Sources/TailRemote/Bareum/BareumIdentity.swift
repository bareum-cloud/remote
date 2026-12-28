import Foundation
import VirtualDisplay

enum BareumIdentity {
    static let productName = "Bareum Remote"
    static let originalProductName = "TailRemote"
    static let bundleName = productName + ".app"
    static let bundleIdentifier = "cloud.bareum.remote-host"
    static let executableName = "BareumRemoteHost"
    static let commandName = "bareum-remote"
    static let settingsDirectory = "BareumRemoteHost"
    static let settingsEnvironmentKey = "BAREUM_REMOTE_SETTINGS_PATH"
    static let clipboardDirectory = "BareumRemoteHostClipboard"
    static let localPort: UInt16 = 17591
    static let remotePort = 7453
    static let lanPort: UInt16 = 7454
    static let originalLocalPort = 17581
    static let originalRemotePort = 7443
    static let originalLANPort = 7444
    static let originalPorts = [originalLocalPort, originalRemotePort, originalLANPort]
    static let daemonLabel = bundleIdentifier + ".daemon"
    static let socketDirectory = "/var/run/bareum-remote-host"
    static let socketPath = socketDirectory + "/input.sock"
    static let bonjourType = "_bareumremote._tcp."
    static let deviceService = "bareum-remote"
    static let tailnetCookieName = "__Host-bareum-remote"
    static let lanCookieName = "bareum-remote-lan"

    static let displayName = productName + " Display"
    static let displayVendorID: UInt32 = 0x4252
    static let displayProductID: UInt32 = 0x120
    static let displaySerialNumber: UInt32 = 0x42520001

    static let updateManifestURL = httpsURL(for: "UPDATE_BASE_URL")?.appendingPathComponent("latest.json")
    static let helpURL = httpsURL(for: "BAREUM_HELP_URL")
    static let sourceURL = httpsURL(for: "BAREUM_SOURCE_URL") // Bareum
    static let updatesDisabledMessage = "Updates are disabled in this build."

    static var settingsPath: String { settingsDirectory + "/settings.json" }
    static var directPortError: String {
        "Direct port must be between 1024 and 65535 (excluding \(([remotePort, Int(localPort)] + originalPorts).map(String.init).joined(separator: ", ")))."
    }

    static func localizedProductText(_ text: String) -> String {
        text.replacingOccurrences(of: originalProductName, with: productName)
            .replacingOccurrences(of: String(originalRemotePort), with: String(remotePort))
            .replacingOccurrences(of: String(originalLocalPort), with: String(localPort))
    }

    static func resolvedDisplayName(_ systemName: String?, virtual: Bool) -> String {
        if let systemName, !systemName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return systemName
        }
        return virtual ? displayName : "Display"
    }

    static func makeVirtualMonitor() -> TVVirtualMonitor? {
        TVVirtualMonitor(name: displayName, vendorID: displayVendorID,
                         productID: displayProductID, serialNumber: displaySerialNumber)
    }

    static func matchesApp(at url: URL) -> Bool {
        InstalledAppBundle.validate(appBundleURL: url, expectedExecutableName: executableName) != nil
    }

    private static func httpsURL(for key: String) -> URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              let url = URL(string: raw), url.scheme == "https", url.host != nil else { return nil }
        return url
    }
}
