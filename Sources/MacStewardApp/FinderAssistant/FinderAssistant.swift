import AppKit
import ApplicationServices
import FinderKit
import FinderSync
import FinderTools
import Observation

/// 右键助手的中枢：保存设置、和访达扩展通信、分发动作。App 启动时就开始工作，与主窗口是否打开无关。
@MainActor
@Observable
final class FinderAssistant {
    static let shared = FinderAssistant()

    var config: FinderConfig {
        didSet { if config != oldValue { scheduleSave() } }
    }
    private(set) var runtime = RuntimeState()
    /// 剪切中的项目，在目标文件夹右键“移到这里”时移动
    private(set) var cutItems: [URL] = []
    /// 剪切时每个项目的文件身份（同一卷上的文件编号），粘贴前核对，原位置被换成别的文件时不移动
    @ObservationIgnored private(set) var cutIdentities: [URL: FileIdentity] = [:]
    /// nil 表示还没检测
    private(set) var extensionEnabled: Bool?
    /// 一键开启的进度和结果
    private(set) var activation: Activation = .idle
    /// 最近一次收到扩展启动信号的时间：能收到就说明访达确实加载了扩展
    @ObservationIgnored private var lastHello: Date?

    enum Activation: Equatable {
        case idle
        case working
        /// 扩展启用了但访达一直没加载，需要重新启动访达
        case needsFinderRestart
        case failed(String)
    }
    private(set) var accessibilityTrusted = AXIsProcessTrusted()
    private(set) var fullDiskAccess = FinderAssistant.hasFullDiskAccess()
    @ObservationIgnored private var permissionWatch: Task<Void, Never>?

    @ObservationIgnored private(set) lazy var runner = FinderActionRunner(assistant: self)
    @ObservationIgnored let hotMenu = HotMenuMonitor()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var requestPort: FinderMessagePort.Server?
    @ObservationIgnored private var handledRequests = Set<String>()

    private init() {
        config = Self.loadConfig()
    }

    // MARK: - 存储位置

    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MacSteward", isDirectory: true)
    }

    static var configURL: URL { supportDirectory.appendingPathComponent("FinderMenu.json") }
    /// 用户添加的新建文件模板、文件夹图标图片都复制到这里，原文件移动或删除不受影响
    static var templatesDirectory: URL { supportDirectory.appendingPathComponent("Templates", isDirectory: true) }
    static var iconsDirectory: URL { supportDirectory.appendingPathComponent("FolderIcons", isDirectory: true) }

    static func loadConfig() -> FinderConfig {
        guard let data = try? Data(contentsOf: configURL) else { return FinderConfig() }
        if let c = try? JSONDecoder().decode(FinderConfig.self, from: data) { return c }
        // 读不懂的配置（比如被手动改坏）先另存一份，避免下次保存时把它覆盖掉
        let backup = configURL.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.copyItem(at: configURL, to: backup)
        return FinderConfig()
    }

    // MARK: - 启动

    func start() {
        guard !started else { return }
        started = true
        // 动作请求走 Mach 端口：只有带权限的访达扩展能连上，其他沙盒 App 无法冒充
        requestPort = FinderMessagePort.Server { request in
            MainActor.assumeIsolated { FinderAssistant.shared.receive(request) }
        }
        if requestPort == nil {
            FinderHUD.show(.failure, String(localized: "右键助手无法启动：请求端口被占用，可能有另一个 MacSteward 在运行"))
        }
        DistributedNotificationCenter.default().addObserver(forName: FinderIPC.hello, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                FinderAssistant.shared.lastHello = Date()
                FinderAssistant.shared.broadcast()
            }
        }
        refreshRuntime()
        registerExtension()
        applyHotMenu()
        broadcast()
        Task { await refreshExtensionStatus() }
    }

    private func receive(_ request: FinderRequest) {
        // 扩展里可能还留着旧菜单，或者有别的进程发来请求：按此刻的设置再核对一次
        guard config.allows(request.action) else { return }
        // 扩展发送失败会重试，同一个请求只执行一次
        guard handledRequests.insert(request.id).inserted else { return }
        if handledRequests.count > 200 { handledRequests.removeAll() }
        Task { await runner.perform(request) }
    }

    // MARK: - 设置

    private func scheduleSave() {
        saveTask?.cancel()
        applyHotMenu()
        saveTask = Task {
            // 连续修改（比如拖动排序、输入名称）合并成一次写盘和广播
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            save()
            refreshRuntime()
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: Self.supportDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(config).write(to: Self.configURL, options: .atomic)
        } catch {
            FinderHUD.show(.failure, String(localized: "无法保存右键助手设置：\(error.localizedDescription)"))
        }
    }

    func resetToDefaults() { config = FinderConfig() }

    /// 总开关关闭时备用呼出也停用，不再拦截任何右键或中键
    func applyHotMenu() {
        hotMenu.apply(config.enabled ? config.hotMenu : HotMenuSettings())
    }

    /// 把最新设置和实时状态发给访达扩展
    func broadcast() {
        let payload = FinderPayload(config: config, strings: MenuStrings.localized(), runtime: runtime)
        guard let json = FinderIPC.encode(payload) else { return }
        DistributedNotificationCenter.default().postNotificationName(FinderIPC.payload, object: json, userInfo: nil,
                                                                     deliverImmediately: true)
    }

    // MARK: - 实时状态

    func refreshRuntime() {
        var r = runtime
        r.cutCount = cutItems.count
        r.showsHiddenFiles = Self.finderShowsHiddenFiles()
        r.openerPaths = [:]
        for o in config.openers {
            if let path = appPath(for: o) { r.openerPaths[o.id] = path }
        }
        r.availableTemplates = BuiltinTemplate.all.compactMap { t in
            guard let id = t.requiredBundleID else { return nil }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil ? nil : t.id
        }
        let changed = r != runtime
        runtime = r
        if changed || saveTask != nil { broadcast() }
        accessibilityTrusted = AXIsProcessTrusted()
    }

    func appPath(for opener: OpenerItem) -> String? {
        if let p = opener.appPath { return FileManager.default.fileExists(atPath: p) ? p : nil }
        guard let b = opener.builtin else { return nil }
        for id in b.bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url.path }
        }
        return nil
    }

    static func finderShowsHiddenFiles() -> Bool? {
        let v = CFPreferencesCopyAppValue("AppleShowAllFiles" as CFString, "com.apple.finder" as CFString)
        if let b = v as? Bool { return b }
        if let s = v as? String { return ["1", "yes", "true"].contains(s.lowercased()) }
        return v == nil ? false : nil
    }

    func setCut(_ items: [URL]) {
        cutItems = items
        cutIdentities = Dictionary(items.compactMap { u in FileIdentity(u).map { (u, $0) } }, uniquingKeysWith: { a, _ in a })
        refreshRuntime()
    }

    // MARK: - 访达扩展

    static var extensionURL: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/MacStewardFinder.appex")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 从非 /Applications 位置运行（比如开发构建）时系统不会自动发现扩展，主动注册一次。
    /// 覆盖安装新版本后，访达会继续用已经在跑的旧扩展；扩展文件变了就停用再启用一次，让访达加载新版
    private func registerExtension() {
        guard let url = Self.extensionURL else { return }
        let binary = url.appendingPathComponent("Contents/MacOS/MacStewardFinder")
        let stamp = (try? FileManager.default.attributesOfItem(atPath: binary.path)[.modificationDate] as? Date)
            .map { String($0.timeIntervalSince1970) } ?? ""
        let key = "finderExtensionStamp"
        let changed = UserDefaults.standard.string(forKey: key) != stamp
        Task.detached {
            _ = try? await ProcessRunner.run("/usr/bin/pluginkit", ["-a", url.path], timeout: 15)
            guard changed else { return }
            guard await MainActor.run(body: { FIFinderSyncController.isExtensionEnabled }) else {
                // 扩展没启用时无需重载，之后用户打开开关会走完整的开启流程
                UserDefaults.standard.set(stamp, forKey: key)
                return
            }
            let id = FinderIPC.extensionBundleID
            _ = try? await ProcessRunner.run("/usr/bin/pluginkit", ["-e", "ignore", "-i", id], timeout: 15)
            try? await Task.sleep(for: .milliseconds(800))
            let r = try? await ProcessRunner.run("/usr/bin/pluginkit", ["-e", "use", "-i", id], timeout: 15)
            // 重新启用成功才记下版本标记；失败的话下次启动还会再试
            if r?.succeeded == true { UserDefaults.standard.set(stamp, forKey: key) }
        }
    }

    func refreshExtensionStatus() async {
        guard Self.extensionURL != nil else {
            extensionEnabled = false
            return
        }
        extensionEnabled = FIFinderSyncController.isExtensionEnabled
    }

    /// 用 pluginkit 直接启用/停用扩展，效果等同于在“系统设置 > 登录项与扩展”里勾选
    func setExtensionEnabled(_ on: Bool) async {
        if on {
            await activate()
            return
        }
        _ = try? await ProcessRunner.run("/usr/bin/pluginkit", ["-e", "ignore", "-i", FinderIPC.extensionBundleID], timeout: 15)
        await refreshExtensionStatus()
    }

    /// 一键开启：注册并启用扩展，然后确认访达真的加载了它（扩展启动时会发 hello）。
    /// 已经是启用状态时也停用再启用一次，强制访达换掉可能卡住或过期的扩展进程
    func activate() async {
        guard activation != .working else { return }
        config.enabled = true
        guard let url = Self.extensionURL else {
            activation = .failed(String(localized: "当前运行的是开发构建，没有包含访达扩展"))
            return
        }
        activation = .working
        let id = FinderIPC.extensionBundleID
        _ = try? await ProcessRunner.run("/usr/bin/pluginkit", ["-a", url.path], timeout: 15)
        for attempt in 0..<2 {
            let start = Date()
            if FIFinderSyncController.isExtensionEnabled || attempt > 0 {
                _ = try? await ProcessRunner.run("/usr/bin/pluginkit", ["-e", "ignore", "-i", id], timeout: 15)
                try? await Task.sleep(for: .milliseconds(600))
            }
            let r = try? await ProcessRunner.run("/usr/bin/pluginkit", ["-e", "use", "-i", id], timeout: 15)
            // 访达启用扩展后会立刻拉起它，最多等 4 秒
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(200))
                if let hello = lastHello, hello >= start { break }
            }
            await refreshExtensionStatus()
            if let hello = lastHello, hello >= start, extensionEnabled == true {
                activation = .idle
                broadcast()
                FinderHUD.show(.success, String(localized: "右键助手已开启"), symbol: "contextualmenu.and.cursorarrow")
                return
            }
            if extensionEnabled != true, attempt == 1 {
                activation = .failed(r?.errorSummary.isEmpty == false ? r!.errorSummary
                                     : String(localized: "系统没有启用扩展，请在“系统设置 > 通用 > 登录项与扩展”里打开"))
                return
            }
        }
        // 扩展已启用但访达迟迟不加载：通常是访达缓存了旧状态，重新启动访达即可
        activation = .needsFinderRestart
    }

    /// 重新启动访达（窗口会自动恢复），用于扩展启用后访达一直不加载的情况
    func restartFinder() async {
        activation = .working
        let start = Date()
        _ = try? await ProcessRunner.run("/usr/bin/killall", ["Finder"], timeout: 10)
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(250))
            if let hello = lastHello, hello >= start { break }
        }
        if let hello = lastHello, hello >= start {
            activation = .idle
            broadcast()
            FinderHUD.show(.success, String(localized: "右键助手已开启"), symbol: "contextualmenu.and.cursorarrow")
        } else {
            activation = .failed(String(localized: "访达仍然没有加载扩展。请在“系统设置 > 通用 > 登录项与扩展 > 访达”里确认 MacSteward 已勾选"))
        }
    }

    func openExtensionSettings() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    /// 申请辅助功能权限。
    ///
    /// App 是 ad-hoc 签名，系统按代码哈希记录授权；每个新版本的哈希都不同，旧版本留下的授权
    /// 在列表里显示为已打开，对新版本却无效。所以先清掉本 App 的旧记录，再让系统重新询问。
    func requestAccessibility() {
        guard !AXIsProcessTrusted() else {
            refreshAccessibility()
            return
        }
        Task {
            _ = try? await ProcessRunner.run("/usr/bin/tccutil", ["reset", "Accessibility", FinderIPC.appBundleID], timeout: 10)
            // kAXTrustedCheckOptionPrompt 是 C 全局变量，Swift 6 视为不安全的共享状态，直接用它的字符串值
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            SystemSettingsLink.open("Privacy_Accessibility")
            watchPermissions()
        }
    }

    /// 完全磁盘访问不能弹窗申请，只能让用户把 App 加进列表：打开设置页，同时在访达里选中本 App 方便拖进去
    func requestFullDiskAccess() {
        Task {
            // 同样先清掉旧版本留下的无效记录，免得列表里显示已打开却不生效
            _ = try? await ProcessRunner.run("/usr/bin/tccutil", ["reset", "SystemPolicyAllFiles", FinderIPC.appBundleID], timeout: 10)
            SystemSettingsLink.open("Privacy_AllFiles")
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            watchPermissions()
        }
    }

    /// 用户在系统设置里打开开关后立即反映到界面，不用切回 App 才更新
    private func watchPermissions() {
        permissionWatch?.cancel()
        permissionWatch = Task {
            for _ in 0..<120 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                let ax = AXIsProcessTrusted(), fda = Self.hasFullDiskAccess()
                if ax != accessibilityTrusted { refreshAccessibility() }
                if fda != fullDiskAccess { fullDiskAccess = fda }
            }
        }
    }

    /// 读得到系统 TCC 数据库就说明有完全磁盘访问权限（没有权限时 open 直接失败）
    nonisolated static func hasFullDiskAccess() -> Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    func refreshAccessibility() {
        accessibilityTrusted = AXIsProcessTrusted()
        fullDiskAccess = Self.hasFullDiskAccess()
        applyHotMenu()
    }
}

