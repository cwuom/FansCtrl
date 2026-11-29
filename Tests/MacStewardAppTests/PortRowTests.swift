import FanCore
import Foundation
import Testing
@testable import MacStewardApp

@Suite struct PortRowTests {
    private func row(port: UInt16 = 5432, kind: ProcessKind = .database, web: WebServiceInfo? = nil,
                     startedAgo: TimeInterval? = nil) -> PortRow {
        let p = ListeningPort(proto: .tcp, port: port, pid: 42, addresses: ["127.0.0.1"], processName: "proc",
                              path: nil, isAccessible: true)
        let detail = startedAgo.map {
            ProcessDetail(startTime: Date().timeIntervalSince1970 - $0, arguments: nil, workingDirectory: "/Users/me/app")
        }
        return PortRow(port: p, kind: kind, bundlePath: nil, web: web, detail: detail)
    }

    @Test func serviceFallsBackToKnownPortName() {
        #expect(row().service == "PostgreSQL")
        #expect(row(port: 40001).service == "")
        let web = WebServiceInfo(url: URL(string: "http://localhost:5173/")!, statusCode: 200, title: nil, server: nil,
                                 framework: "Vite", redirect: nil)
        #expect(row(port: 5173, kind: .devServer, web: web).service == "Vite")
    }

    @Test func onlyLongRunningDevelopmentServicesAreStale() {
        #expect(row(kind: .devServer, startedAgo: 2 * 86_400).isStale)
        #expect(!row(kind: .devServer, startedAgo: 3600).isStale)
        #expect(!row(kind: .database, startedAgo: 30 * 86_400).isStale, "数据库常驻是正常的，不提示")
        #expect(!row(kind: .devServer).isStale, "不知道启动时间时不提示")
    }

    @Test func searchCoversPortDirectoryAndKind() {
        let r = row(kind: .devServer, startedAgo: 10)
        #expect(r.searchText.contains("5432"))
        #expect(r.searchText.contains("/Users/me/app"))
        #expect(r.searchText.contains(ProcessKind.devServer.title))
    }
}
