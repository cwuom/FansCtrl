import AppKit
import FanCore
import Observation

/// 单个监听进程的命令行与工作目录，按启动时间缓存，pid 被复用时自动失效
struct ProcessDetail: Equatable, Sendable {
    var startTime: TimeInterval
    var arguments: [String]?
    var workingDirectory: String?
}

enum WebProbeState: Equatable, Sendable {
    case probing
    case web(WebServiceInfo)
    case notWeb
}

/// 系统资源与进程监控。只在有界面可见时采样：面板只需轻量的资源数据，
/// 「资源」页可见时才做进程级采样与分析，「端口与服务」页可见时才扫描端口和探测 Web 服务。
@MainActor
@Observable
final class ResourceMonitor {
    enum Detail: Sendable { case light, full, network }

    private(set) var resources: ResourceSnapshot?
    private(set) var health: [HealthIssue] = []
    private(set) var groups: [ProcessGroup] = []
    private(set) var groupByPID: [Int32: ProcessGroup] = [:]
    private(set) var ports: [ListeningPort] = []
    private(set) var portsUpdatedAt: Date?
    private(set) var webStates: [String: WebProbeState] = [:]
    private(set) var details: [Int32: ProcessDetail] = [:]
    var message: String?

    /// 自动向本机端口发送 GET / 识别 Web 服务
    var autoProbe: Bool = UserDefaults.standard.object(forKey: "autoProbeWebServices") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoProbe, forKey: "autoProbeWebServices")
            if autoProbe { probeNewPorts() }
        }
    }

    private var lightObservers = 0
    private var fullObservers = 0
    private var networkObservers = 0
    private var loop: Task<Void, Never>?
    private var analyzer = ProcessAnalyzer()
    private var listeningPIDs: Set<Int32> = []
    private var tick = 0
    private var portScanRequested = false
    private static let interval: Duration = .seconds(3)
    /// 完整端口扫描要启动 netstat，隔一轮做一次
    private static let portScanEvery = 2
    private static let maxConcurrentProbes = 6

    var recommendations: [ProcessGroup] { groups.filter(\.isRecommended) }

    func begin(_ detail: Detail) {
        switch detail {
        case .light: lightObservers += 1
        case .full: fullObservers += 1
        case .network:
            networkObservers += 1
            portScanRequested = true
        }
        if loop != nil, detail != .light {
            // 已在采样时立即补一轮，避免切换页面后要等一个周期才有数据
            Task { await sampleOnce() }
        }
        startLoopIfNeeded()
    }

    func end(_ detail: Detail) {
        switch detail {
        case .light: lightObservers = max(lightObservers - 1, 0)
        case .full: fullObservers = max(fullObservers - 1, 0)
        case .network: networkObservers = max(networkObservers - 1, 0)
        }
        if lightObservers + fullObservers + networkObservers == 0 {
            loop?.cancel()
            loop = nil
        }
    }

    private func startLoopIfNeeded() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sampleOnce()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    private enum PortScan: Sendable {
        case none
        /// 只扫描当前用户进程的 TCP 监听（libproc，几毫秒），用于给进程分类
        case ownTCP
        /// 含 UDP 和其他用户的进程，需要启动 netstat
        case complete
    }

    func sampleOnce() async {
        let network = networkObservers > 0
        let full = fullObservers > 0 || network
        tick += 1
        let scan: PortScan
        if network, portScanRequested || tick % Self.portScanEvery == 0 {
            scan = .complete
            portScanRequested = false
        } else {
            scan = full && !network ? .ownTCP : .none
        }
        let apps = full ? Self.appContexts() : []
        let known = details
        let result = await Task.detached(priority: .utility) {
            let samples = full ? ProcessSampler.sample() : []
            var ports: [ListeningPort]?
            switch scan {
            case .none: ports = nil
            case .ownTCP: ports = PortScanner.scan(includeUDP: false, includeOtherUsers: false)
            case .complete: ports = PortScanner.scan()
            }
            let details = ports.map { Self.collectDetails(for: $0, samples: samples, known: known) }
            return (SystemResources.sample(), samples, ports, details)
        }.value
        resources = result.0
        health = HealthAdvisor.evaluate(result.0)
        guard full else { return }

        if let scanned = result.2 {
            listeningPIDs = Set(scanned.filter { $0.isAccessible }.map(\.pid))
            if scan == .complete {
                ports = scanned
                portsUpdatedAt = Date()
            }
        }
        if let d = result.3 { details = d }
        groups = analyzer.update(
            samples: result.1, apps: apps,
            frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            selfPID: getpid(), totalMemory: result.0.memory?.total ?? ProcessInfo.processInfo.physicalMemory,
            now: ProcessInfo.processInfo.systemUptime, listeningPIDs: listeningPIDs
        )
        var index: [Int32: ProcessGroup] = [:]
        for g in groups { for pid in g.pids { index[pid] = g } }
        groupByPID = index
        if scan == .complete {
            pruneWebStates()
            probeNewPorts()
        }
    }

    /// 只为监听端口的进程读命令行和工作目录，已缓存且未被复用的 pid 直接沿用
    private nonisolated static func collectDetails(for ports: [ListeningPort], samples: [ProcessSample],
                                                   known: [Int32: ProcessDetail]) -> [Int32: ProcessDetail] {
        let starts = Dictionary(samples.map { ($0.pid, $0.startTime) }, uniquingKeysWith: { a, _ in a })
        var out: [Int32: ProcessDetail] = [:]
        for pid in Set(ports.filter(\.isAccessible).map(\.pid)) {
            guard let start = starts[pid] else { continue }
            if let cached = known[pid], cached.startTime == start {
                out[pid] = cached
            } else {
                out[pid] = ProcessDetail(startTime: start, arguments: ProcessInspector.arguments(pid: pid),
                                         workingDirectory: ProcessInspector.workingDirectory(pid: pid))
            }
        }
        return out
    }

    // MARK: - Web 服务识别

    /// 同一 pid 重启后端口可能换成别的服务，缓存键带上启动时间
    func webKey(_ port: ListeningPort) -> String {
        "\(port.id)@\(details[port.pid]?.startTime ?? 0)"
    }

    func webState(for port: ListeningPort) -> WebProbeState? { webStates[webKey(port)] }

    func webInfo(for port: ListeningPort) -> WebServiceInfo? {
        if case .web(let info) = webStates[webKey(port)] { return info }
        return nil
    }

    private func pruneWebStates() {
        let live = Set(ports.map(webKey))
        webStates = webStates.filter { live.contains($0.key) }
    }

    private func probeNewPorts() {
        guard autoProbe else { return }
        let targets = ports.filter { WebProbe.shouldProbe($0) && webStates[webKey($0)] == nil }
        guard !targets.isEmpty else { return }
        let jobs = targets.map { (key: webKey($0), port: $0, args: details[$0.pid]?.arguments ?? []) }
        for job in jobs { webStates[job.key] = .probing }
        Task { [weak self] in
            // 分批探测，避免一次对几十个端口同时发请求
            var start = 0
            while start < jobs.count {
                let batch = jobs[start..<min(start + Self.maxConcurrentProbes, jobs.count)]
                await withTaskGroup(of: (String, WebServiceInfo?).self) { group in
                    for job in batch {
                        group.addTask { (job.key, await WebProbe.probe(job.port, arguments: job.args)) }
                    }
                    for await (key, info) in group {
                        guard let self, self.webStates[key] == .probing else { continue }
                        self.webStates[key] = info.map(WebProbeState.web) ?? .notWeb
                    }
                }
                start += Self.maxConcurrentProbes
            }
        }
    }

    /// 手动刷新：立即重新扫描端口，并重新探测之前没识别出 Web 服务的端口
    func refreshNetwork() {
        webStates = webStates.filter { if case .web = $0.value { return true } else { return false } }
        portScanRequested = true
        Task { await sampleOnce() }
    }

    // MARK: - 端口进程操作

    /// 当前用户启动的进程才能结束；系统关键进程和自身除外。
    /// 位于 /usr/bin 等系统目录、但由用户启动的命令（例如 ssh 端口转发）允许结束。
    func canEnd(_ port: ListeningPort) -> Bool {
        guard port.isAccessible, port.pid != getpid() else { return false }
        guard let g = groupByPID[port.pid] else { return true }
        switch g.protection {
        case nil: return true
        case .system: return g.category != .system
        case .critical, .selfApp: return false
        }
    }

    /// 结束监听端口的单个进程。执行前核对 pid 的属主和启动时间，防止 pid 被复用后误杀。
    @discardableResult
    func endProcess(of port: ListeningPort, force: Bool) -> Bool {
        guard canEnd(port), let s = ProcessSampler.sample(pid: port.pid), s.uid == getuid() else { return false }
        if let expected = details[port.pid]?.startTime, expected != s.startTime { return false }
        if !force, let app = NSRunningApplication(processIdentifier: port.pid), app.activationPolicy == .regular {
            return app.terminate()
        }
        let ok = kill(port.pid, force ? SIGKILL : SIGTERM) == 0
        if ok { refreshNetwork() }
        return ok
    }

    /// 收集运行中 App 的信息。窗口数统计所有普通层级、尺寸像样的窗口：
    /// 只数屏幕上可见的窗口会把其他桌面空间/最小化的窗口漏掉，造成“无窗口”误判。
    private static func appContexts() -> [AppContext] {
        let windows = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var counts: [pid_t: Int] = [:]
        for w in windows {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? [String: Double],
                  (b["Width"] ?? 0) >= 100, (b["Height"] ?? 0) >= 100 else { continue }
            counts[pid, default: 0] += 1
        }
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard !app.isTerminated else { return nil }
            let pid = app.processIdentifier
            return AppContext(pid: pid, name: app.localizedName ?? String(localized: "未知应用"), bundleID: app.bundleIdentifier,
                              bundlePath: app.bundleURL?.path, isRegular: app.activationPolicy == .regular,
                              windowCount: counts[pid] ?? 0, isAccessory: app.activationPolicy == .accessory,
                              categoryType: app.bundleURL.flatMap(categoryType(of:)))
        }
    }

    private static var categoryCache: [String: String?] = [:]

    /// 读取 App 自己声明的分类（LSApplicationCategoryType），按路径缓存，Info.plist 只读一次
    private static func categoryType(of url: URL) -> String? {
        if let cached = categoryCache[url.path] { return cached }
        let type = Bundle(url: url)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        categoryCache[url.path] = type
        return type
    }

    // MARK: - 操作

    enum EndMode { case graceful, force }

    /// 结束一组进程。执行前重新核对每个 pid 仍属于同一分组，防止 pid 被系统复用后误杀其他进程。
    @discardableResult
    func end(_ group: ProcessGroup, mode: EndMode) -> Bool {
        guard group.protection == nil, let plan = group.plan else { return false }
        switch (plan, mode) {
        case (.quitApp(let pid), _):
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
                  app.bundleURL?.path == group.bundlePath else { return false }
            return mode == .force ? app.forceTerminate() : app.terminate()
        case (.terminate(let pids), _):
            var any = false
            for pid in pids where Self.stillBelongs(pid: pid, to: group) {
                if kill(pid, mode == .force ? SIGKILL : SIGTERM) == 0 { any = true }
            }
            return any
        }
    }

    private static func stillBelongs(pid: Int32, to group: ProcessGroup) -> Bool {
        guard let s = ProcessSampler.sample(pid: pid), s.uid == getuid() else { return false }
        let key = ProcessAnalyzer.bundleRoot(of: s.path) ?? "pid:\(pid)"
        return key == group.id
    }

    /// 关闭所有访达窗口（不退出访达）。首次使用时系统会询问是否允许控制“访达”。
    func closeFinderWindows() -> Result<Void, Error> {
        var error: NSDictionary?
        NSAppleScript(source: #"tell application "Finder" to close every window"#)?.executeAndReturnError(&error)
        if let error {
            let msg = error[NSAppleScript.errorMessage] as? String ?? String(localized: "未知错误")
            if (error[NSAppleScript.errorNumber] as? Int) == -1743 {
                return .failure(CleanupError.automationDenied)
            }
            return .failure(CleanupError.failed(msg))
        }
        return .success(())
    }

    enum CleanupError: Error, CustomStringConvertible {
        case automationDenied
        case failed(String)

        var description: String {
            switch self {
            case .automationDenied: return String(localized: "没有控制“访达”的权限：请在「系统设置 → 隐私与安全性 → 自动化」中允许 MacSteward 控制访达")
            case .failed(let m): return String(localized: "关闭访达窗口失败：\(m)")
            }
        }
    }
}
