import Foundation
import Testing
@testable import FinderKit

@Suite struct MessagePortTests {
    @MainActor
    @Test func requestsArriveThroughThePort() async throws {
        let name = "com.macsteward.tests.\(UUID().uuidString)"
        var received: [FinderRequest] = []
        let server = try #require(FinderMessagePort.Server(name: name) { received.append($0) })
        defer { server.invalidate() }
        let request = FinderRequest(action: .tool(.copyPath), items: ["/tmp/中文.txt"], container: "/tmp", kind: .items)
        #expect(FinderMessagePort.send(request, name: name))
        // 回调在主运行循环上执行，让出一下
        for _ in 0..<20 where received.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(received == [request])
    }

    @Test func sendFailsWhenNoAppIsListening() {
        let request = FinderRequest(action: .paste, items: [], container: "/tmp", kind: .container)
        #expect(!FinderMessagePort.send(request, name: "com.macsteward.tests.nobody-\(UUID().uuidString)"))
    }
}
