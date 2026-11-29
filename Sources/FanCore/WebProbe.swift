import Foundation

/// 一个能用浏览器打开的本地 Web 服务
public struct WebServiceInfo: Equatable, Sendable {
    public var url: URL
    public var statusCode: Int
    public var title: String?
    public var server: String?
    public var framework: String?
    /// 3xx 跳转的目标
    public var redirect: String?

    public init(url: URL, statusCode: Int, title: String?, server: String?, framework: String?, redirect: String?) {
        self.url = url
        self.statusCode = statusCode
        self.title = title
        self.server = server
        self.framework = framework
        self.redirect = redirect
    }

    public var isHTTPS: Bool { url.scheme == "https" }
}

/// 向本机端口发一个 GET / 判断是不是 Web 服务，并识别标题和框架。
///
/// 只读取响应头和最多 64 KB 页面内容；不跟随跳转、不带 Cookie 和凭据、不走系统代理。
public enum WebProbe {
    public static func shouldProbe(_ port: ListeningPort) -> Bool {
        port.proto == .tcp && !KnownPorts.nonHTTP.contains(port.port)
    }

    public static func probe(_ port: ListeningPort, arguments: [String] = []) async -> WebServiceInfo? {
        let schemes = port.port == 443 || port.port == 8443 ? ["https", "http"] : ["http", "https"]
        for (i, scheme) in schemes.enumerated() {
            switch await fetch(scheme: scheme, host: port.probeHost, port: port.port) {
            case .response(let r):
                // nginx 等在 HTTPS 端口收到明文请求时会回 400 并说明原因，此时换 HTTPS 再试
                if scheme == "http", r.status == 400, i == 0, r.body.localizedCaseInsensitiveContains("https") { continue }
                let display = URL(string: "\(scheme)://\(port.displayHost):\(port.port)/")!
                return WebServiceInfo(
                    url: display, statusCode: r.status, title: extractTitle(from: r.body),
                    server: r.headers["server"],
                    framework: detectFramework(headers: r.headers, body: r.body, processName: port.processName,
                                               arguments: arguments),
                    redirect: (300..<400).contains(r.status) ? r.headers["location"] : nil
                )
            case .protocolMismatch:
                continue
            case .noResponse:
                return nil
            }
        }
        return nil
    }

    // MARK: - 网络

    struct Response: Sendable {
        var status: Int
        var headers: [String: String]
        var body: String
    }

    enum FetchResult: Sendable {
        case response(Response)
        /// 连上了但不是这个协议（例如对 HTTPS 端口发明文），值得换协议重试
        case protocolMismatch
        /// 超时或拒绝连接，换协议也没用
        case noResponse
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 4
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 1
        return URLSession(configuration: config, delegate: ProbeDelegate(), delegateQueue: nil)
    }()

    private static let maxBody = 64 * 1024

    static func fetch(scheme: String, host: String, port: UInt16) async -> FetchResult {
        guard let url = URL(string: "\(scheme)://\(host):\(port)/") else { return .noResponse }
        var request = URLRequest(url: url)
        request.setValue("text/html,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("MacSteward-PortProbe", forHTTPHeaderField: "User-Agent")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { return .protocolMismatch }
            var body = [UInt8]()
            for try await b in bytes {
                body.append(b)
                if body.count >= maxBody { break }
            }
            bytes.task.cancel()
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let k = k as? String, let v = v as? String { headers[k.lowercased()] = v }
            }
            return .response(Response(status: http.statusCode, headers: headers,
                                      body: String(decoding: body, as: UTF8.self)))
        } catch let error as URLError {
            switch error.code {
            case .networkConnectionLost, .badServerResponse, .cannotParseResponse, .zeroByteResource,
                 .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
                 .clientCertificateRequired:
                return .protocolMismatch
            default:
                return .noResponse
            }
        } catch {
            return .noResponse
        }
    }

    // MARK: - 解析（纯函数）

    public static func extractTitle(from html: String) -> String? {
        guard let open = html.range(of: "<title", options: .caseInsensitive),
              let gt = html[open.upperBound...].firstIndex(of: ">"),
              let close = html[gt...].range(of: "</title>", options: .caseInsensitive) else { return nil }
        let raw = html[html.index(after: gt)..<close.lowerBound]
        let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let decoded = decodeEntities(collapsed)
        guard !decoded.isEmpty else { return nil }
        return decoded.count > 120 ? String(decoded.prefix(120)) + "…" : decoded
    }

    static func decodeEntities(_ s: String) -> String {
        var out = s
        for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"),
                               ("&#x27;", "'"), ("&nbsp;", " "), ("&middot;", "·"), ("&ndash;", "–"), ("&mdash;", "—")] {
            out = out.replacingOccurrences(of: entity, with: char)
        }
        return out
    }

    /// 依次根据响应头、页面特征、命令行识别框架；越靠前越可靠
    public static func detectFramework(headers: [String: String], body: String, processName: String,
                                       arguments: [String]) -> String? {
        let powered = headers["x-powered-by"]?.lowercased() ?? ""
        let server = headers["server"]?.lowercased() ?? ""
        let headerRules: [(String, String, String)] = [
            (powered, "next.js", "Next.js"), (powered, "nuxt", "Nuxt"), (powered, "express", "Express"),
            (powered, "php", "PHP"), (powered, "asp.net", "ASP.NET"),
            (server, "werkzeug", "Flask"), (server, "uvicorn", "Uvicorn"), (server, "gunicorn", "Gunicorn"),
            (server, "hypercorn", "Hypercorn"), (server, "wsgiserver", "Django"), (server, "tornado", "Tornado"),
            (server, "simplehttp", "Python http.server"), (server, "basehttp", "Python http.server"),
            (server, "kestrel", "ASP.NET Core"), (server, "puma", "Puma"), (server, "webrick", "WEBrick"),
            (server, "jetty", "Jetty"), (server, "caddy", "Caddy"), (server, "nginx", "nginx"),
            (server, "apache", "Apache"), (server, "openresty", "OpenResty"), (server, "deno", "Deno"),
            (server, "bun", "Bun"), (server, "envoy", "Envoy"), (server, "traefik", "Traefik"),
        ]
        for (value, needle, name) in headerRules where value.contains(needle) { return name }

        let lower = body.prefix(32 * 1024).lowercased()
        let bodyRules: [(String, String)] = [
            ("/@vite/client", "Vite"), ("__next_data__", "Next.js"), ("/_next/static", "Next.js"),
            ("__nuxt", "Nuxt"), ("/_nuxt/", "Nuxt"), ("__sveltekit", "SvelteKit"), ("data-sveltekit", "SvelteKit"),
            ("/_astro/", "Astro"), ("__remixcontext", "Remix"), ("ng-version=", "Angular"),
            ("webpack-dev-server", "webpack"), ("ollama is running", "Ollama"), ("jupyter", "Jupyter"),
            ("streamlit", "Streamlit"), ("gradio", "Gradio"), ("storybook", "Storybook"),
            ("docusaurus", "Docusaurus"), ("vitepress", "VitePress"), ("directory listing for", "Python http.server"),
            ("swagger-ui", "Swagger UI"), ("grafana", "Grafana"), ("comfyui", "ComfyUI"),
        ]
        for (needle, name) in bodyRules where lower.contains(needle) { return name }
        if let generator = metaGenerator(in: body) { return generator }

        // 命令行按路径和空格拆成片段再匹配，避免 "export" 误中 "expo" 这类子串
        let cmd = arguments.joined(separator: " ").lowercased()
        let tokens = Set(arguments.flatMap { $0.lowercased().split(whereSeparator: { $0 == "/" || $0 == " " }) }.map(String.init))
        let phraseRules: [(String, String)] = [
            ("next dev", "Next.js"), ("next start", "Next.js"), ("manage.py runserver", "Django"),
        ]
        for (needle, name) in phraseRules where cmd.contains(needle) { return name }
        let argRules: [(String, String)] = [
            ("vite", "Vite"), ("next-server", "Next.js"), ("nuxt", "Nuxt"), ("nuxi", "Nuxt"), ("astro", "Astro"),
            ("webpack", "webpack"), ("parcel", "Parcel"), ("storybook", "Storybook"), ("expo", "Expo"),
            ("jupyter", "Jupyter"), ("streamlit", "Streamlit"), ("uvicorn", "Uvicorn"), ("gunicorn", "Gunicorn"),
            ("flask", "Flask"), ("http.server", "Python http.server"), ("rails", "Rails"), ("hugo", "Hugo"),
            ("jekyll", "Jekyll"), ("live-server", "live-server"), ("http-server", "http-server"),
        ]
        for (needle, name) in argRules
        where tokens.contains(where: { $0 == needle || $0.hasPrefix(needle + "-") || $0.hasPrefix(needle + ".") }) {
            return name
        }

        switch processName.lowercased() {
        case "node": return "Node.js"
        case "bun": return "Bun"
        case "deno": return "Deno"
        case let n where n.hasPrefix("python"): return "Python"
        case "ruby": return "Ruby"
        case "java": return "Java"
        case "php": return "PHP"
        default: return nil
        }
    }

    static func metaGenerator(in html: String) -> String? {
        guard let r = html.range(of: #"<meta[^>]+name=["']generator["'][^>]*content=["']([^"']+)["']"#,
                                 options: [.regularExpression, .caseInsensitive]) else { return nil }
        let tag = html[r]
        guard let c = tag.range(of: #"content=["']"#, options: .regularExpression) else { return nil }
        let value = tag[c.upperBound...].prefix { $0 != "\"" && $0 != "'" }
        // "Hugo 0.120.0" 只保留名称
        return value.split(separator: " ").first.map(String.init)
    }
}

/// 不跟随跳转；本机服务大多是自签名证书，信任它只为读到页面标题，不发送任何凭据
private final class ProbeDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            return (.useCredential, URLCredential(trust: trust))
        }
        return (.performDefaultHandling, nil)
    }
}
