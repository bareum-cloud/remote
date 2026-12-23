@testable import TailRemote

func bareumServeFixture(_ json: String) -> String {
    json.replacingOccurrences(of: "7443", with: String(TSAccess.remotePort))
        .replacingOccurrences(of: "17581", with: String(TSAccess.localPort))
}
