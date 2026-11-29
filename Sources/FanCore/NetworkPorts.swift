import Darwin
import Foundation

public enum TransportProtocol: String, CaseIterable, Codable, Sendable, Comparable {
    case tcp, udp

    public var title: String { rawValue.uppercased() }

    public static func < (a: TransportProtocol, b: TransportProtocol) -> Bool { a.rawValue < b.rawValue }
}

/// 监听地址决定了谁能访问这个端口
public enum BindScope: Int, Comparable, Sendable {
    case loopback = 0, specific = 1, allInterfaces = 2

    public static func < (a: BindScope, b: BindScope) -> Bool { a.rawValue < b.rawValue }

    public static func of(_ address: String) -> BindScope {
        switch address {
        case "*", "0.0.0.0", "::", "[::]": return .allInterfaces
        case "::1", "localhost": return .loopback
        default:
            return address.hasPrefix("127.") || address.hasPrefix("::ffff:127.") ? .loopback : .specific
        }
    }

    public var title: String {
        switch self {
        case .loopback: return String(localized: "仅本机")
        case .specific: return String(localized: "指定网卡")
        case .allInterfaces: return String(localized: "所有网卡")
        }
    }

    public var detail: String {
        switch self {
        case .loopback: return String(localized: "只有本机能访问")
        case .specific: return String(localized: "通过指定地址可以访问")
        case .allInterfaces: return String(localized: "同一网络下的其他设备也能访问")
        }
    }
}

/// 一个被监听的端口。同一进程在 IPv4/IPv6 上监听同一端口时合并为一条。
public struct ListeningPort: Identifiable, Hashable, Sendable {
    public var proto: TransportProtocol
    public var port: UInt16
    public var pid: Int32
    /// 监听地址，"*" 表示所有地址
    public var addresses: [String]
    public var processName: String
    public var path: String?
    /// 能否读到这个进程的完整信息（当前用户的进程才能读到、才能结束）
    public var isAccessible: Bool

    public var id: String { "\(proto.rawValue):\(port):\(pid)" }
    public var scope: BindScope { addresses.map(BindScope.of).max() ?? .loopback }

    public init(proto: TransportProtocol, port: UInt16, pid: Int32, addresses: [String], processName: String,
                path: String?, isAccessible: Bool) {
        self.proto = proto
        self.port = port
        self.pid = pid
        self.addresses = addresses
        self.processName = processName
        self.path = path
        self.isAccessible = isAccessible
    }

    /// 探测时连接的主机：绑定到具体网卡的连那个地址，其余连回环地址
    public var probeHost: String {
        if let specific = addresses.first(where: { BindScope.of($0) == .specific }) {
            return specific.contains(":") ? "[\(specific)]" : specific
        }
        let v6Only = !addresses.isEmpty && addresses.allSatisfy { $0 == "::1" }
        return v6Only ? "[::1]" : "127.0.0.1"
    }

    /// 给用户看、在浏览器里打开的主机名
    public var displayHost: String {
        scope == .specific ? probeHost : "localhost"
    }

    public var addressText: String {
        addresses.map { $0 == "*" ? String(localized: "全部地址") : $0 }.joined(separator: ", ")
    }
}

/// 未合并的单个 socket
public struct RawSocket: Hashable, Sendable {
    public var proto: TransportProtocol
    public var pid: Int32
    public var port: UInt16
    public var address: String
    /// netstat 给出的进程名（可能被截断）
    public var name: String?

    public init(proto: TransportProtocol, pid: Int32, port: UInt16, address: String, name: String? = nil) {
        self.proto = proto
        self.pid = pid
        self.port = port
        self.address = address
        self.name = name
    }
}

public enum PortAvailability: Equatable, Sendable {
    case free
    case inUse
    /// 无法判断（例如没有权限绑定）
    case unknown
}

/// 列出本机正在监听的端口。
///
/// 当前用户的进程用 libproc 直接读 socket，信息完整；系统和其他用户的进程 libproc 读不到，
/// 用 `netstat -anv` 补齐（它不需要管理员权限就能列出所有 socket 及其 pid）。
public enum PortScanner {
    public static func scan(includeUDP: Bool = true, includeOtherUsers: Bool = true) -> [ListeningPort] {
        var (sockets, accessible) = libprocSockets(includeUDP: includeUDP)
        if includeOtherUsers {
            var protos: [TransportProtocol] = [.tcp]
            if includeUDP { protos.append(.udp) }
            for p in protos {
                guard let text = runNetstat(proto: p) else { continue }
                sockets += parseNetstat(text, proto: p).filter { !accessible.contains($0.pid) }
            }
        }
        return merge(sockets, accessible: accessible) { pid in
            let path = executablePath(pid: pid)
            return (path.map { ($0 as NSString).lastPathComponent }, path)
        }
    }

    /// 合并同一进程同一端口的多个 socket，按端口排序。纯函数。
    public static func merge(_ sockets: [RawSocket], accessible: Set<Int32>,
                             resolve: (Int32) -> (name: String?, path: String?)) -> [ListeningPort] {
        var byKey: [String: ListeningPort] = [:]
        var resolved: [Int32: (name: String?, path: String?)] = [:]
        for s in sockets {
            let key = "\(s.proto.rawValue):\(s.port):\(s.pid)"
            if var existing = byKey[key] {
                if !existing.addresses.contains(s.address) { existing.addresses.append(s.address) }
                byKey[key] = existing
                continue
            }
            let info = resolved[s.pid] ?? resolve(s.pid)
            resolved[s.pid] = info
            byKey[key] = ListeningPort(
                proto: s.proto, port: s.port, pid: s.pid, addresses: [s.address],
                processName: info.name ?? s.name ?? "pid \(s.pid)", path: info.path,
                isAccessible: accessible.contains(s.pid)
            )
        }
        return byKey.values.map { p in
            var p = p
            // 同时监听 IPv4 和 IPv6 的全部地址时只保留一个 "*"
            if p.addresses.contains(where: { BindScope.of($0) == .allInterfaces }) {
                p.addresses = ["*"] + p.addresses.filter { BindScope.of($0) != .allInterfaces }
            }
            p.addresses.sort { a, b in a == "*" || (b != "*" && a < b) }
            return p
        }
        .sorted { ($0.port, $0.proto, $0.pid) < ($1.port, $1.proto, $1.pid) }
    }

    // MARK: - libproc

    static func libprocSockets(includeUDP: Bool) -> (sockets: [RawSocket], accessible: Set<Int32>) {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return ([], []) }
        var pids = [Int32](repeating: 0, count: Int(capacity) + 64)
        let n = pids.withUnsafeMutableBufferPointer {
            proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<Int32>.size))
        }
        guard n > 0 else { return ([], []) }

        var sockets: [RawSocket] = []
        var accessible = Set<Int32>()
        for pid in pids.prefix(Int(n)) where pid > 0 {
            guard let found = listeningSockets(pid: pid, includeUDP: includeUDP) else { continue }
            accessible.insert(pid)
            sockets += found
        }
        return (sockets, accessible)
    }

    /// 读不到（无权限或进程已退出）时返回 nil
    static func listeningSockets(pid: Int32, includeUDP: Bool) -> [RawSocket]? {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return nil }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let got = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard got > 0 else { return nil }

        var result: [RawSocket] = []
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size else { continue }
            let si = info.psi
            if si.soi_kind == Int32(SOCKINFO_TCP) {
                let tcp = si.soi_proto.pri_tcp
                guard tcp.tcpsi_state == TSI_S_LISTEN, let s = rawSocket(from: tcp.tcpsi_ini, proto: .tcp, pid: pid)
                else { continue }
                result.append(s)
            } else if includeUDP, si.soi_kind == Int32(SOCKINFO_IN), si.soi_protocol == IPPROTO_UDP {
                let ini = si.soi_proto.pri_in
                // 已 connect 的 UDP socket 是客户端，不算在监听
                guard ini.insi_fport == 0, let s = rawSocket(from: ini, proto: .udp, pid: pid) else { continue }
                result.append(s)
            }
        }
        return result
    }

    private static func rawSocket(from ini: in_sockinfo, proto: TransportProtocol, pid: Int32) -> RawSocket? {
        let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: ini.insi_lport))
        guard port != 0 else { return nil }
        var address: String
        var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if ini.insi_vflag & UInt8(INI_IPV6) != 0 {
            var a = ini.insi_laddr.ina_6
            inet_ntop(AF_INET6, &a, &buf, socklen_t(buf.count))
            address = decode(buf)
            // 同时接受 IPv4 的双栈 socket
            if address == "::" { address = "*" }
        } else {
            var a = ini.insi_laddr.ina_46.i46a_addr4
            inet_ntop(AF_INET, &a, &buf, socklen_t(buf.count))
            address = decode(buf)
            if address == "0.0.0.0" { address = "*" }
        }
        return RawSocket(proto: proto, pid: pid, port: port, address: address)
    }

    private static func decode(_ buf: [CChar]) -> String {
        String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    public static func executablePath(pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        let path = decode(buf)
        return path.isEmpty ? nil : path
    }

    // MARK: - netstat

    private static func runNetstat(proto: TransportProtocol) -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        task.arguments = ["-anv", "-p", proto.rawValue]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        // 先读完再等待退出，避免输出塞满管道导致 netstat 阻塞
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// 解析 `netstat -anv -p tcp|udp` 的输出，只保留 TCP 的 LISTEN 和未连接的 UDP。纯函数。
    ///
    /// 列依次是：协议、收发队列、本地地址、远端地址、（TCP 才有的）状态、4 列统计，然后是 `进程名:pid`。
    /// 进程名可能含空格且被截断到 16 个字符，所以从统计列之后一直取到第一个以 `:数字` 结尾的片段。
    public static func parseNetstat(_ text: String, proto: TransportProtocol) -> [RawSocket] {
        var result: [RawSocket] = []
        var hasProcessColumn = false
        for line in text.split(separator: "\n") {
            if line.contains("process:pid") { hasProcessColumn = true; continue }
            let t = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard hasProcessColumn, let first = t.first, first.hasPrefix(proto.rawValue), t.count > 10 else { continue }
            let processStart: Int
            switch proto {
            case .tcp:
                guard t[5] == "LISTEN" else { continue }
                processStart = 10
            case .udp:
                guard t[4] == "*.*" else { continue }
                processStart = 9
            }
            guard let (address, port) = splitAddress(t[3]), port != 0,
                  let end = t[processStart...].firstIndex(where: { $0.range(of: #":\d+$"#, options: .regularExpression) != nil })
            else { continue }
            let field = t[processStart...end].joined(separator: " ")
            guard let colon = field.lastIndex(of: ":"), let pid = Int32(field[field.index(after: colon)...]) else { continue }
            let normalized = address == "*" || address == "::" || address == "0.0.0.0" ? "*" : address
            result.append(RawSocket(proto: proto, pid: pid, port: port, address: normalized,
                                    name: String(field[..<colon]).trimmingCharacters(in: .whitespaces)))
        }
        return result
    }

    /// netstat 的地址格式是 `地址.端口`，IPv6 地址本身含冒号但端口前总是最后一个点
    static func splitAddress(_ s: String) -> (String, UInt16)? {
        guard let dot = s.lastIndex(of: "."), let port = UInt16(s[s.index(after: dot)...]) else { return nil }
        var address = String(s[..<dot])
        if let percent = address.firstIndex(of: "%") { address = String(address[..<percent]) }
        return (address, port)
    }

    // MARK: - 端口查询

    /// 尝试绑定端口判断是否空闲，不设置 SO_REUSEADDR。
    /// macOS 上 IPv6 双栈绑定不会和已占用的 IPv4 端口冲突，所以 IPv4/IPv6 的通配地址和回环地址都要各试一次。
    public static func availability(of port: UInt16, proto: TransportProtocol) -> PortAvailability {
        let type = proto == .tcp ? SOCK_STREAM : SOCK_DGRAM
        let results = [
            tryBind(family: AF_INET, type: type, port: port, loopback: false),
            tryBind(family: AF_INET, type: type, port: port, loopback: true),
            tryBind(family: AF_INET6, type: type, port: port, loopback: false),
            tryBind(family: AF_INET6, type: type, port: port, loopback: true),
        ]
        if results.contains(.inUse) { return .inUse }
        // 本机没有 IPv6 时 IPv6 的绑定会失败，只要 IPv4 都能绑定就算空闲
        return results[0] == .free && results[1] == .free ? .free : .unknown
    }

    private static func tryBind(family: Int32, type: Int32, port: UInt16, loopback: Bool) -> PortAvailability {
        let fd = Darwin.socket(family, type, 0)
        guard fd >= 0 else { return .unknown }
        defer { close(fd) }
        let rc: Int32
        if family == AF_INET6 {
            var on: Int32 = 1
            setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &on, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in6()
            addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr.sin6_family = sa_family_t(AF_INET6)
            addr.sin6_port = port.bigEndian
            addr.sin6_addr = loopback ? in6addr_loopback : in6addr_any
            rc = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
        } else {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr.s_addr = (loopback ? INADDR_LOOPBACK : INADDR_ANY).bigEndian
            rc = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
        }
        if rc == 0 { return .free }
        return errno == EADDRINUSE ? .inUse : .unknown
    }

    /// 从 start 往后找第一个 TCP 空闲的端口
    public static func nextFreePort(after start: UInt16, limit: Int = 50) -> UInt16? {
        var p = Int(start) + 1
        while p <= 65_535, p <= Int(start) + limit {
            if availability(of: UInt16(p), proto: .tcp) == .free { return UInt16(p) }
            p += 1
        }
        return nil
    }
}

/// 常见端口的用途，帮助识别不是 Web 的服务
public enum KnownPorts {
    public static func name(for port: UInt16, proto: TransportProtocol = .tcp) -> String? {
        if proto == .udp {
            switch port {
            case 53: return "DNS"
            case 67, 68: return "DHCP"
            case 123: return "NTP"
            case 137, 138: return "NetBIOS"
            case 1900: return "SSDP / UPnP"
            case 5353: return "Bonjour (mDNS)"
            case 41641: return "Tailscale"
            case 51820: return "WireGuard"
            default: return nil
            }
        }
        return tcpNames[port]
    }

    private static let tcpNames: [UInt16: String] = [
        21: "FTP", 22: "SSH", 25: "SMTP", 53: "DNS", 80: "HTTP", 88: "Kerberos", 110: "POP3", 143: "IMAP",
        443: "HTTPS", 445: "SMB", 548: "AFP", 587: "SMTP", 631: "CUPS", 993: "IMAPS", 1080: "SOCKS",
        1433: "SQL Server", 1521: "Oracle", 1883: "MQTT", 2181: "ZooKeeper", 2375: "Docker API", 2376: "Docker API",
        3000: "Node.js / React", 3306: "MySQL", 3389: "RDP", 4200: "Angular", 4317: "OpenTelemetry", 5000: "AirPlay / Flask",
        5037: "ADB", 5173: "Vite", 5432: "PostgreSQL", 5672: "RabbitMQ", 5900: "VNC", 5984: "CouchDB", 6006: "Storybook",
        6379: "Redis", 6443: "Kubernetes API", 6789: "Ceph", 7000: "AirPlay", 7890: "Clash", 7897: "Clash Verge",
        8000: "HTTP", 8080: "HTTP", 8081: "Metro", 8086: "InfluxDB", 8443: "HTTPS", 8888: "Jupyter",
        9000: "PHP-FPM / MinIO", 9090: "Prometheus / Clash API", 9092: "Kafka", 9200: "Elasticsearch", 9229: "Node.js inspector",
        9300: "Elasticsearch", 11211: "Memcached", 11434: "Ollama", 15672: "RabbitMQ UI", 19000: "Expo",
        27017: "MongoDB", 1234: "LM Studio", 4222: "NATS", 6333: "Qdrant", 7700: "Meilisearch", 8123: "ClickHouse",
        2379: "etcd", 26257: "CockroachDB",
    ]

    /// 明确不是 HTTP 的端口不发探测请求：数据库等服务收到 HTTP 请求会记安全告警日志
    public static let nonHTTP: Set<UInt16> = [
        21, 22, 25, 53, 88, 110, 143, 445, 548, 587, 993, 1080, 1433, 1521, 1883, 2181, 3306, 3389, 4222,
        5037, 5432, 5672, 5900, 6379, 7890, 7897, 9092, 9300, 11211, 26257, 27017,
    ]
}
