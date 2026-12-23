import Security
import XCTest
@testable import TailRemote

final class BareumCodeSignatureTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw PlatformError("\(tool) \(process.terminationStatus)") }
    }

    // 실제로 서명한 프로그램을 띄우고 데몬이 보는 것과 같은 실행 중 서명을 읽는다.
    private func problem(signing options: [String]) throws -> BareumCodeSignature.Problem? {
        let source = dir.appendingPathComponent("peer.c")
        let program = dir.appendingPathComponent(UUID().uuidString)
        try Data("#include <unistd.h>\nint main(void){write(1,\"x\",1);for(;;)pause();}\n".utf8).write(to: source)
        try run("/usr/bin/xcrun", ["clang", source.path, "-o", program.path])
        try run("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none"] + options + [program.path])
        let process = Process()
        let output = Pipe()
        process.executableURL = program
        process.standardOutput = output
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        XCTAssertEqual(output.fileHandleForReading.readData(ofLength: 1).count, 1)
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: process.processIdentifier] as CFDictionary
        XCTAssertEqual(SecCodeCopyGuestWithAttributes(nil, attributes, [], &code), errSecSuccess)
        return BareumCodeSignature.problem(of: try XCTUnwrap(code))
    }

    func testRunningPeerWithoutHardenedRuntimeIsRefused() throws {
        XCTAssertEqual(try problem(signing: []), .noRuntime)
        // 인증서가 없는 서명은 런타임이 있어도 거절한다. 그 앞의 런타임 확인은 통과했다는 뜻이기도 하다.
        XCTAssertEqual(try problem(signing: ["--options", "runtime"]), .adHoc)
    }

    func testEntitlementsThatUndoTheRuntimeAreRefused() throws {
        for name in ["com.apple.security.cs.allow-dyld-environment-variables", "com.apple.security.cs.disable-library-validation",
                     "com.apple.security.get-task-allow"] {
            let file = dir.appendingPathComponent("entitlements.plist")
            try PropertyListSerialization.data(fromPropertyList: [name: true], format: .xml, options: 0).write(to: file)
            XCTAssertEqual(try problem(signing: ["--options", "runtime", "--entitlements", file.path]), .entitlements, name)
        }
    }

    func testDecisionTable() {
        let runtime: UInt32 = 0x10000
        XCTAssertNil(BareumCodeSignature.problem(flags: runtime, status: runtime, entitlements: [:]))
        XCTAssertEqual(BareumCodeSignature.problem(flags: 0, status: runtime, entitlements: [:]), .noRuntime)
        XCTAssertEqual(BareumCodeSignature.problem(flags: runtime, status: 0, entitlements: [:]), .noRuntime)
        XCTAssertEqual(BareumCodeSignature.problem(flags: runtime, status: runtime | 0x1000_0000, entitlements: [:]), .debugged)
        XCTAssertEqual(BareumCodeSignature.problem(flags: runtime, status: runtime, entitlements: ["x": true]), .entitlements)
        XCTAssertEqual(BareumCodeSignature.problem(flags: runtime | 0x2, status: runtime, entitlements: [:]), .adHoc)
    }

    func testDevelopmentBuildCannotRegisterOrServeTheDaemon() throws {
        for problem in [BareumCodeSignature.Problem.adHoc, .noRuntime, .entitlements, .unreadable, .debugged] {
            XCTAssertThrowsError(try BareumCodeSignature.registering(problem: problem) { XCTFail("등록을 불렀다") }) {
                XCTAssertEqual($0 as? BareumCodeSignature.Problem, problem)
            }
            XCTAssertFalse(BareumCodeSignature.daemonAcceptsPeers(problem: problem))
            XCTAssertTrue(problem.message(korean: true).contains("인증서와 강화 런타임"))
        }
        var registered = 0
        try BareumCodeSignature.registering(problem: nil) { registered += 1 }
        XCTAssertEqual(registered, 1)
        XCTAssertTrue(BareumCodeSignature.daemonAcceptsPeers(problem: nil))
    }

    // 창에서 켰을 때 왜 안 되는지가 주인이 읽는 글에 그대로 나온다.
    @MainActor
    func testRefusedRegistrationIsExplainedToTheOwner() async {
        let model = HubViewModel(host: HostController(), onSyncTailnet: { $0() }, onOpenPeer: { _ in }, onPeersUpdated: { _ in }, readRecent: { [:] })
        let shown = expectation(description: "안내")
        var summary = ""
        model.serviceHooks.lockScreenStatus = { .notRegistered }
        model.serviceHooks.launchAtLoginStatus = { .notRegistered }
        model.serviceHooks.setLockScreen = { _ in try BareumCodeSignature.registering(problem: .adHoc) { XCTFail() } }
        model.serviceHooks.presentError = { _, _, text, _, _, _ in summary = text; shown.fulfill() }
        model.setLockScreenAccess(true)
        await fulfillment(of: [shown], timeout: 2)
        XCTAssertEqual(summary, BareumCodeSignature.Problem.adHoc.message(korean: AppLanguage.shared.resolvedCode == "ko"))
    }
}
