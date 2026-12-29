import Foundation
import Network

enum BareumHTTPWrite {
    static func send(
        _ data: Data, over connection: NWConnection, timer: DispatchSourceTimer, timeout: TimeInterval
    ) async throws {
        try await wait { complete in
            // 연결 타이머는 이번 쓰기만 잰다. 만료되면 연결 종료가 대기를 푼다.
            if timeout > 0 { timer.schedule(deadline: .now() + timeout) }
            connection.send(content: data, completion: .contentProcessed { error in
                timer.schedule(deadline: .distantFuture)
                complete(error)
            })
        }
    }

    static func wait(_ submit: (@escaping @Sendable (NWError?) -> Void) -> Void) async throws {
        try Task.checkCancellation()
        // 반복자는 취소되면 콜백을 기다리지 않고 끝난다. 뒤늦게 도착한 콜백도 안전하다.
        let completion = AsyncThrowingStream<Never, Error> { continuation in
            submit { error in continuation.finish(throwing: error) }
        }
        var iterator = completion.makeAsyncIterator()
        _ = try await iterator.next()
        try Task.checkCancellation()
    }
}
