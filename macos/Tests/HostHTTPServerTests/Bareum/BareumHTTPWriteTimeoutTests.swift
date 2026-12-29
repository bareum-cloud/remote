import Foundation
import XCTest
@testable import TailRemote

extension HostHTTPServerTests {
    func testStalledDownloadTimesOutWithoutDisconnect() async throws {
        let size = 64 * 1024 * 1024
        try await withDownloads(size: size, count: 1, timeout: 0.5) { clients, files in
            try await Task.sleep(for: .milliseconds(100))
            let offset = try files[0].handle.offset()
            XCTAssertGreaterThan(offset, 0)
            XCTAssertLessThan(offset, UInt64(size))
            // 상대가 연결을 유지한 채 읽지 않아도 서버가 먼저 파일을 닫아야 한다.
            try await assertDownloadsClosed(files)
            // 클라이언트 자체의 수신 제한에 걸리기 전에 소켓도 닫혀야 한다.
            let start = ContinuousClock.now
            XCTAssertThrowsError(try clients[0].response()) { XCTAssertTrue($0 is SocketFailure) }
            XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
        }
    }

    func testPacedDownloadOutlastsWriteTimeout() async throws {
        let pacer = HTTPTransferPacer()
        pacer.sessionStarted()
        defer { pacer.sessionEnded() }
        pacer.noteCongestion()
        // 첫 조각을 쓰기 전에 제한보다 오래 기다리도록 한다.
        XCTAssertGreaterThan(pacer.reserveDelayNs(bytes: 2 * 1024 * 1024), 300_000_000)
        let size = 2 * 1024 * 1024
        try await withDownloads(size: size, count: 1, timeout: 0.3, pacer: pacer) { clients, files in
            let start = ContinuousClock.now
            let response = try clients[0].response()
            XCTAssertGreaterThan(ContinuousClock.now - start, .milliseconds(300))
            XCTAssertEqual(response.status, 200)
            XCTAssertTrue(response.body == Data(count: size))
            try await assertDownloadsClosed(files)
        }
    }

    func testDisconnectNearDownloadTimeoutReleasesFiles() async throws {
        for delay in [190, 200, 210] {
            try await withDownloads(size: 64 * 1024 * 1024, count: 8, timeout: 0.2) { clients, files in
                try await Task.sleep(for: .milliseconds(delay))
                for client in clients { client.close(reset: true) }
                try await assertDownloadsClosed(files)
            }
        }
    }

    func testRepeatedDownloadDisconnectsReleaseAllFiles() async throws {
        let size = 64 * 1024 * 1024
        for round in 0..<50 {
            try await withDownloads(size: size, count: 12, timeout: 5) { clients, files in
                // 조각을 쓰는 도중과 수신 버퍼가 찬 뒤에 번갈아 끊는다.
                if round.isMultiple(of: 4) {
                    try await Task.sleep(for: .milliseconds(100))
                    for file in files {
                        let offset = try file.handle.offset()
                        XCTAssertGreaterThan(offset, 0)
                        XCTAssertLessThan(offset, UInt64(size))
                    }
                } else {
                    try await Task.sleep(for: .milliseconds(round % 5))
                }
                for (index, client) in clients.enumerated() { client.close(reset: index.isMultiple(of: 2)) }
                // 서버를 멈추기 전에 연결 종료만으로 정리되는지 확인한다.
                try await assertDownloadsClosed(files)
            }
        }
    }

    private func assertDownloadsClosed(_ files: [HTTPFileBody]) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if files.allSatisfy({ (try? $0.handle.offset()) == nil }) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("내려받기 파일을 2초 안에 닫지 않았습니다")
    }
}
