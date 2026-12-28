import Foundation // Bareum
import XCTest // Bareum
@testable import TailRemote // Bareum
// Bareum
final class BareumDirectListenerTests: XCTestCase { // Bareum
    func testFailedDirectListenerClosesConnectionAndReleasesUpload() async throws { // Bareum
        let uploadStarted = XCTestExpectation(description: "LAN upload started") // Bareum
        let uploadReleased = XCTestExpectation(description: "LAN upload lease released") // Bareum
        let unusedDirectory = URL(fileURLWithPath: "/", isDirectory: true) // Bareum
        let server = HostHTTPServer( // Bareum
            webRoot: unusedDirectory, // Bareum
            handler: { _ in .error("Unexpected request", status: 500) }, // Bareum
            createUpload: { name, _, _, _, _, _ in // Bareum
                uploadStarted.fulfill() // Bareum
                return (unusedDirectory.appendingPathComponent(name), nil, name, { uploadReleased.fulfill() }) // Bareum
            }, // Bareum
            downloadLookup: { _ in nil } // Bareum
        ) // Bareum
        addTeardownBlock { await server.stop() } // Bareum
        server.bareum.upstreamBehaviorForTesting = true // Bareum
        let fixture = UUID().uuidString // Bareum
        try await server.configureDirect(.init(enabled: true, port: 0, token: fixture)) // Bareum
        let activeListener = await server.directListener // Bareum
        let listener = try XCTUnwrap(activeListener) // Bareum
        let port = try XCTUnwrap(server.bareumLANListener.port) // Bareum
        let client = try TCPClient(port: port) // Bareum
        defer { client.close() } // Bareum
        let authority = "127.0.0.1:\(port)" // Bareum
        let cookieName = server.bareum.lanCookieName // Bareum
        let headers = [ // Bareum
            "POST /api/files/upload HTTP/1.1", // Bareum
            "Host: \(authority)", // Bareum
            "Origin: http://\(authority)", // Bareum
            "Cookie: \(cookieName)=\(fixture)", // Bareum
            "X-Filename: partial.bin", // Bareum
            "Content-Length: 2", // Bareum
            "", // Bareum
            "a" // Bareum
        ] // Bareum
        try client.write(headers.joined(separator: "\r\n")) // Bareum
        let started = await XCTWaiter.fulfillment(of: [uploadStarted], timeout: 2) // Bareum
        guard started == .completed else { // Bareum
            return XCTFail("The partial upload never reached the LAN server") // Bareum
        } // Bareum
// Bareum
        await listener.failListenerForTesting() // Bareum
// Bareum
        let released = await XCTWaiter.fulfillment(of: [uploadReleased], timeout: 2) // Bareum
        XCTAssertEqual(released, .completed, "The failed listener must release the unfinished upload") // Bareum
        XCTAssertNil(server.bareumLANListener.port) // Bareum
        guard client.readable(milliseconds: 1000) else { // Bareum
            return XCTFail("The failed listener left the client socket open") // Bareum
        } // Bareum
        XCTAssertThrowsError(try client.response()) { error in // Bareum
            let failure = (error as? SocketFailure)?.description // Bareum
            let reset = "recv: \(String(cString: strerror(ECONNRESET)))" // Bareum
            XCTAssertTrue(failure?.hasPrefix("connection closed: ") == true || failure == reset) // Bareum
        } // Bareum
    } // Bareum
} // Bareum
