import Darwin
import Foundation
import Network
import os
import XCTest
@testable import TailRemote

final class BareumHTTPDownloadTests: XCTestCase {
    func testCancelledWriteUnblocksBeforeNetworkCallback() async throws {
        let submitted = expectation(description: "쓰기 완료 콜백을 받았습니다")
        let cancelled = expectation(description: "콜백이 오기 전에 쓰기 작업이 취소됐습니다")
        let pending = OSAllocatedUnfairLock<(@Sendable (NWError?) -> Void)?>(initialState: nil)
        let writer = Task {
            do {
                try await BareumHTTPWrite.wait { callback in
                    pending.withLock { $0 = callback }
                    submitted.fulfill()
                }
                XCTFail("취소한 쓰기가 성공했습니다")
            } catch is CancellationError {
                cancelled.fulfill()
            } catch {
                XCTFail("예상 밖의 오류입니다. \(error)")
            }
        }
        await fulfillment(of: [submitted], timeout: 2)
        writer.cancel()
        await fulfillment(of: [cancelled], timeout: 1)

        // 늦게 도착한 콜백이 같은 작업을 다시 끝내지 않는지 확인한다.
        let callback = try XCTUnwrap(pending.withLock { $0 })
        callback(.posix(.ECONNRESET))
        await writer.value
    }
}

extension HostHTTPServerTests {
    func testDownloadCompletesAfterFifteenSecondWriteStall() async throws {
        let size = 64 * 1024 * 1024
        try await withDownload(size: size) { client, file in
            // 수신 버퍼가 찰 때까지 기다리고 읽지 않은 채 실제로 15초를 보낸다.
            try await Task.sleep(for: .seconds(1))
            let offset = try file.handle.offset()
            XCTAssertGreaterThan(offset, 0)
            XCTAssertLessThan(offset, UInt64(size))
            try await Task.sleep(for: .seconds(15))
            XCTAssertEqual(try file.handle.offset(), offset)

            let response = try client.response()
            XCTAssertEqual(response.status, 200)
            XCTAssertEqual(response.body.count, size)
            XCTAssertTrue(response.body == Data(count: size))
        }
    }

    func testResetDuringDownloadPacingClosesFileWithinOneSecond() async throws {
        let pacer = HTTPTransferPacer()
        pacer.sessionStarted()
        defer { pacer.sessionEnded() }
        pacer.noteCongestion()
        XCTAssertGreaterThan(pacer.reserveDelayNs(bytes: 32 * 1024 * 1024), 1_000_000_000)
        try await withDownload(size: 128 * 1024, pacer: pacer) { client, file in
            let clock = ContinuousClock()
            let readingDeadline = clock.now + .seconds(1)
            while try file.handle.offset() == 0 && clock.now < readingDeadline {
                try await clock.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(try file.handle.offset(), 65536)

            let closeDeadline = clock.now + .seconds(1)
            client.close(reset: true)
            while clock.now < closeDeadline {
                if (try? file.handle.offset()) == nil { return }
                try await clock.sleep(for: .milliseconds(5))
            }
            XCTFail("연결을 끊은 뒤 1초 안에 내려받기 파일을 닫지 않았습니다")
        }
    }

    private func withDownload(
        size: Int, pacer: HTTPTransferPacer = HTTPTransferPacer(),
        check: (TCPClient, HTTPFileBody) async throws -> Void
    ) async throws {
        try await withDownloads(size: size, count: 1, pacer: pacer) { clients, files in
            try await check(clients[0], files[0])
        }
    }

    func withDownloads(
        size: Int, count: Int, timeout: TimeInterval = 300, pacer: HTTPTransferPacer = HTTPTransferPacer(),
        check: ([TCPClient], [HTTPFileBody]) async throws -> Void
    ) async throws {
        let url = root.appendingPathComponent("test-download.bin")
        try Data().write(to: url)
        let output = try FileHandle(forWritingTo: url)
        try output.truncate(atOffset: UInt64(size))
        try output.close()

        let files = try (0..<count).map { _ in try HTTPFileBody(url: url) }
        let server = TailHTTPServer(host: "127.0.0.1", port: 0, timeout: timeout, pacer: pacer)
        let task = Task {
            try await server.run { request in
                guard let index = Int(request.path.dropFirst()), files.indices.contains(index) else {
                    return .error("잘못된 경로입니다", status: 404)
                }
                return HostResponse(status: 200, headers: [:], file: files[index])
            }
        }
        do {
            try await server.waitUntilListening()
            let listeningPort = await server.listeningPort
            let port = try XCTUnwrap(listeningPort)
            let clients = try files.indices.map { index in
                let client = try TCPClient(port: port)
                try client.write("GET /\(index) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n")
                return client
            }
            for client in clients { XCTAssertTrue(client.readable(milliseconds: 1000)) }
            try await check(clients, files)
        } catch {
            await server.stop()
            _ = await task.result
            throw error
        }
        await server.stop()
        try await task.value
    }
}
