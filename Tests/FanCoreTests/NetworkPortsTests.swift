import Darwin
import Foundation
import Testing
@testable import FanCore

/// 在回环地址上开一个监听 socket，端口由系统分配
func makeListener(proto: Int32 = SOCK_STREAM, address: String = "127.0.0.1") throws -> (fd: Int32, port: UInt16) {
    let fd = socket(AF_INET, proto, 0)
    try #require(fd >= 0)
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    inet_pton(AF_INET, address, &addr.sin_addr)
    let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    try #require(bound == 0)
    if proto == SOCK_STREAM { try #require(listen(fd, 8) == 0) }
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
    }
    return (fd, UInt16(bigEndian: addr.sin_port))
}

private let netstatTCP = """
Active Internet connections (including servers)
Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)          rxbytes      txbytes  rhiwat  shiwat          process:pid    state  options           gencnt    flags   flags1 usecnt rtncnt fltrs
tcp46      0      0  *.45211                *.*                    LISTEN                 0            0  131072  131072        Extension:83539  00000 00000006 0000000000a6415b 00000001 00000800      2      0 000000
tcp4       0      0  192.168.0.142.61073    47.130.161.57.60032    ESTABLISHED        20650         9088  131072  131072           mihomo:11609  00182 00000008 0000000000a63f4e 00000080 04000900      2      0 000000
tcp4       0      0  *.10155                *.*                    LISTEN                 0            0  131072  131072 O+Connect Servic:1350   00180 00000006 0000000000a4c08d 00000001 00000800      1      0 000000
tcp6       0      0  ::1.58359              *.*                    LISTEN                 0            0  131072  131072              ssh:9490   00100 00000006 00000000007f9301 00000000 00000800      1      0 000000
tcp4       0      0  198.18.0.1.65218       *.*                    LISTEN                 0            0  131072  131072           mihomo:11609  00180 00000006 000000000023c35f 00000000 00000800      1      0 000000
tcp6       0      0  fe80::1%lo0.631        *.*                    LISTEN                 0            0  131072  131072          launchd:1      00180 00000006 0000000000000949 00000000 00000800      1      0 000000
"""

private let netstatUDP = """
Active Internet connections (including servers)
Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)          rxbytes      txbytes  rhiwat  shiwat          process:pid    state  options           gencnt    flags   flags1 usecnt rtncnt fltrs
udp4       0      0  *.*                    *.*                                           0            0  786896    9216          configd:360    00080 00000000 0000000000a6734e 00000000 00000800      1      0 000000
udp4       0      0  *.59220                *.*                                           0           35  786896    9216    mDNSResponder:487    00100 00010000 0000000000a672f9 10001001 04400800      1      0 000002
udp4       0      0  192.168.0.142.5000     10.0.0.1.53                                   0           35  786896    9216    Some App:99    00100 00010000 0000000000a672f9 10001001 04400800      1      0 000002
"""

@Suite struct NetstatParsingTests {
    @Test func parsesListeningTCPWithSpacedNamesAndIPv6() {
        let s = PortScanner.parseNetstat(netstatTCP, proto: .tcp)
        #expect(s.count == 5, "ESTABLISHED 连接不算监听")
        #expect(s.contains(RawSocket(proto: .tcp, pid: 83539, port: 45211, address: "*", name: "Extension")))
        #expect(s.contains(RawSocket(proto: .tcp, pid: 1350, port: 10155, address: "*", name: "O+Connect Servic")))
        #expect(s.contains(RawSocket(proto: .tcp, pid: 9490, port: 58359, address: "::1", name: "ssh")))
        #expect(s.contains(RawSocket(proto: .tcp, pid: 11609, port: 65218, address: "198.18.0.1", name: "mihomo")))
        #expect(s.contains(RawSocket(proto: .tcp, pid: 1, port: 631, address: "fe80::1", name: "launchd")))
    }

    @Test func parsesOnlyUnconnectedUDPWithPorts() {
        let s = PortScanner.parseNetstat(netstatUDP, proto: .udp)
        #expect(s == [RawSocket(proto: .udp, pid: 487, port: 59220, address: "*", name: "mDNSResponder")])
    }

    @Test func ignoresOutputWithoutProcessColumn() {
        let old = """
        Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)
        tcp4       0      0  *.80                   *.*                    LISTEN
        """
        #expect(PortScanner.parseNetstat(old, proto: .tcp).isEmpty)
    }
}

@Suite struct PortMergeTests {
    @Test func mergesDualStackIntoOneRowSortedByPort() {
        let raw = [
            RawSocket(proto: .tcp, pid: 669, port: 58388, address: "*"),
            RawSocket(proto: .tcp, pid: 669, port: 58388, address: "*"),
            RawSocket(proto: .tcp, pid: 42, port: 3000, address: "127.0.0.1"),
            RawSocket(proto: .tcp, pid: 42, port: 3000, address: "::1"),
            RawSocket(proto: .udp, pid: 42, port: 3000, address: "*", name: "short"),
        ]
        var resolved: [Int32] = []
        let ports = PortScanner.merge(raw, accessible: [42]) { pid in
            resolved.append(pid)
            return pid == 42 ? ("node", "/opt/homebrew/bin/node") : (nil, nil)
        }
        #expect(ports.map(\.id) == ["tcp:3000:42", "udp:3000:42", "tcp:58388:669"])
        #expect(ports[0].addresses == ["127.0.0.1", "::1"])
        #expect(ports[0].scope == .loopback)
        #expect(ports[0].isAccessible)
        #expect(ports[1].processName == "node", "优先用完整路径解析出的名称")
        #expect(ports[2].addresses == ["*"])
        #expect(ports[2].processName == "pid 669")
        #expect(!ports[2].isAccessible)
        #expect(Set(resolved) == [42, 669] && resolved.count == 2, "同一 pid 只解析一次")
    }

    @Test func scopeAndHosts() {
        #expect(BindScope.of("*") == .allInterfaces)
        #expect(BindScope.of("::") == .allInterfaces)
        #expect(BindScope.of("127.0.0.1") == .loopback)
        #expect(BindScope.of("::1") == .loopback)
        #expect(BindScope.of("192.168.1.2") == .specific)

        func port(_ addresses: [String]) -> ListeningPort {
            ListeningPort(proto: .tcp, port: 8080, pid: 1, addresses: addresses, processName: "x", path: nil, isAccessible: true)
        }
        #expect(port(["*"]).probeHost == "127.0.0.1")
        #expect(port(["*"]).displayHost == "localhost")
        #expect(port(["::1"]).probeHost == "[::1]")
        #expect(port(["127.0.0.1", "::1"]).probeHost == "127.0.0.1")
        #expect(port(["192.168.1.2"]).probeHost == "192.168.1.2")
        #expect(port(["192.168.1.2"]).displayHost == "192.168.1.2")
        #expect(port(["fe80::1"]).probeHost == "[fe80::1]")
        #expect(port(["*", "192.168.1.2"]).scope == .allInterfaces)
    }

    @Test func knownPorts() {
        #expect(KnownPorts.name(for: 5432) == "PostgreSQL")
        #expect(KnownPorts.name(for: 5353, proto: .udp) == "Bonjour (mDNS)")
        #expect(KnownPorts.name(for: 5353) == nil)
        #expect(KnownPorts.nonHTTP.contains(6379), "Redis 收到 HTTP 请求会记安全告警，不能探测")
    }
}

@Suite(.serialized) struct PortScannerSystemTests {
    @Test func findsOwnListeningSocketViaLibproc() throws {
        let (fd, port) = try makeListener()
        defer { close(fd) }
        let sockets = try #require(PortScanner.listeningSockets(pid: getpid(), includeUDP: false))
        #expect(sockets.contains(RawSocket(proto: .tcp, pid: getpid(), port: port, address: "127.0.0.1")))

        let all = PortScanner.scan(includeUDP: false, includeOtherUsers: false)
        let mine = try #require(all.first { $0.pid == getpid() && $0.port == port })
        #expect(mine.isAccessible)
        #expect(mine.scope == .loopback)
    }

    @Test func findsOwnUDPSocket() throws {
        let (fd, port) = try makeListener(proto: SOCK_DGRAM)
        defer { close(fd) }
        let sockets = try #require(PortScanner.listeningSockets(pid: getpid(), includeUDP: true))
        #expect(sockets.contains(RawSocket(proto: .udp, pid: getpid(), port: port, address: "127.0.0.1")))
    }

    @Test(arguments: ["0.0.0.0", "127.0.0.1"])
    func availabilityReflectsBinding(address: String) throws {
        let (fd, port) = try makeListener(address: address)
        #expect(PortScanner.availability(of: port, proto: .tcp) == .inUse, "IPv4 \(address) 上的占用必须被识别")
        close(fd)
        #expect(PortScanner.availability(of: port, proto: .tcp) == .free)
        let next = try #require(PortScanner.nextFreePort(after: port))
        #expect(next > port)
    }

    @Test func udpAvailability() throws {
        let (fd, port) = try makeListener(proto: SOCK_DGRAM)
        defer { close(fd) }
        #expect(PortScanner.availability(of: port, proto: .udp) == .inUse)
    }

    @Test func netstatSupplementSeesOtherUsersSockets() {
        // 系统里总有 root 进程在监听（例如 launchd 托管的服务）；没有 netstat 补充时这些都看不到
        let full = PortScanner.scan(includeUDP: true, includeOtherUsers: true)
        let own = PortScanner.scan(includeUDP: true, includeOtherUsers: false)
        #expect(full.count >= own.count)
        #expect(full.allSatisfy { $0.port != 0 && !$0.addresses.isEmpty })
    }
}
