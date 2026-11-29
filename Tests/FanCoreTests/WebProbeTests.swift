import Darwin
import Foundation
import Testing
@testable import FanCore

@Suite struct WebParsingTests {
    @Test func extractsTitle() {
        #expect(WebProbe.extractTitle(from: "<html><head><title>Vite + React</title></head>") == "Vite + React")
        #expect(WebProbe.extractTitle(from: "<TITLE lang=\"en\">\n  Jupyter\n  Server  </TITLE>") == "Jupyter Server")
        #expect(WebProbe.extractTitle(from: "<title>A &amp; B &lt;dev&gt;</title>") == "A & B <dev>")
        #expect(WebProbe.extractTitle(from: "<title></title>") == nil)
        #expect(WebProbe.extractTitle(from: "{\"ok\":true}") == nil)
        let long = String(repeating: "x", count: 300)
        #expect(WebProbe.extractTitle(from: "<title>\(long)</title>")?.count == 121)
    }

    @Test func detectsFrameworkFromHeadersFirst() {
        #expect(WebProbe.detectFramework(headers: ["x-powered-by": "Next.js"], body: "/@vite/client", processName: "node",
                                         arguments: []) == "Next.js")
        #expect(WebProbe.detectFramework(headers: ["server": "Werkzeug/3.0.1 Python/3.12"], body: "", processName: "python3",
                                         arguments: []) == "Flask")
        #expect(WebProbe.detectFramework(headers: ["server": "WSGIServer/0.2 CPython/3.12"], body: "", processName: "python3",
                                         arguments: []) == "Django")
    }

    @Test func detectsFrameworkFromBodyAndGenerator() {
        #expect(WebProbe.detectFramework(headers: [:], body: "<script type=\"module\" src=\"/@vite/client\"></script>",
                                         processName: "node", arguments: []) == "Vite")
        #expect(WebProbe.detectFramework(headers: [:], body: "Ollama is running", processName: "ollama", arguments: []) == "Ollama")
        #expect(WebProbe.detectFramework(headers: [:], body: "<meta name=\"generator\" content=\"Hugo 0.120.0\">",
                                         processName: "hugo", arguments: []) == "Hugo")
    }

    @Test func detectsFrameworkFromArgumentsByToken() {
        #expect(WebProbe.detectFramework(headers: [:], body: "", processName: "node",
                                         arguments: ["node", "/p/node_modules/.bin/vite", "--port", "5173"]) == "Vite")
        #expect(WebProbe.detectFramework(headers: [:], body: "", processName: "python3",
                                         arguments: ["python3", "manage.py", "runserver"]) == "Django")
        // "export" 不能被当成 Expo，"server" 也不能被当成 serve
        #expect(WebProbe.detectFramework(headers: [:], body: "", processName: "node",
                                         arguments: ["node", "export-server.js"]) == "Node.js")
        #expect(WebProbe.detectFramework(headers: [:], body: "", processName: "mystery", arguments: []) == nil)
    }
}

/// 只处理一个连接的极简 TCP 服务器：读到请求后回写固定内容
private final class OneShotServer: @unchecked Sendable {
    let fd: Int32
    let port: UInt16
    private(set) var request = ""

    init(response: String) throws {
        (fd, port) = try makeListener()
        let fd = fd
        let thread = Thread { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = read(client, &buf, buf.count)
            if n > 0 { self?.request = String(decoding: buf.prefix(n), as: UTF8.self) }
            _ = response.withCString { write(client, $0, strlen($0)) }
            close(client)
        }
        thread.start()
    }

    deinit { close(fd) }

    var listening: ListeningPort {
        ListeningPort(proto: .tcp, port: port, pid: getpid(), addresses: ["127.0.0.1"], processName: "node",
                      path: nil, isAccessible: true)
    }
}

@Suite(.serialized) struct WebProbeNetworkTests {
    @Test(.timeLimit(.minutes(1))) func probesLocalHTTPServer() async throws {
        let html = "<html><head><title>My Dev App</title><script src=\"/@vite/client\"></script></head></html>"
        let server = try OneShotServer(response: "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)")
        let info = try #require(await WebProbe.probe(server.listening))
        #expect(info.statusCode == 200)
        #expect(info.title == "My Dev App")
        #expect(info.framework == "Vite")
        #expect(info.url.absoluteString == "http://localhost:\(server.port)/")
        #expect(server.request.hasPrefix("GET / HTTP/1.1"))
        #expect(!server.request.lowercased().contains("cookie"))
    }

    @Test(.timeLimit(.minutes(1))) func reportsRedirectWithoutFollowing() async throws {
        let server = try OneShotServer(response: "HTTP/1.1 302 Found\r\nLocation: /login\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        let info = try #require(await WebProbe.probe(server.listening))
        #expect(info.statusCode == 302)
        #expect(info.redirect == "/login")
    }

    @Test(.timeLimit(.minutes(1))) func nonHTTPServiceIsNotWeb() async throws {
        let server = try OneShotServer(response: "SSH-2.0-OpenSSH_9.6\r\n")
        #expect(await WebProbe.probe(server.listening) == nil)
    }

    @Test func skipsKnownNonHTTPPorts() {
        let redis = ListeningPort(proto: .tcp, port: 6379, pid: 1, addresses: ["127.0.0.1"], processName: "redis-server",
                                  path: nil, isAccessible: true)
        #expect(!WebProbe.shouldProbe(redis))
        var udp = redis
        udp.port = 8080
        udp.proto = .udp
        #expect(!WebProbe.shouldProbe(udp))
    }
}
