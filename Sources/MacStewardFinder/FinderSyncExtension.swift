import AppKit
import FinderKit
import FinderSync

/// 访达扩展主类，类名写在扩展的 Info.plist 里（NSExtensionPrincipalClass）。
///
/// 扩展运行在沙盒里，不能随意读写文件或启动进程，所以只负责显示菜单；
/// 点击后把动作和选中项通过分布式通知交给 MacSteward 主程序执行。
@objc(MacStewardFinderSync)
final class MacStewardFinderSync: FIFinderSync {
    override init() {
        super.init()
        // 访达会在 XPC 后台线程上创建主类、读取工具栏信息，不能假定在主线程
        DispatchQueue.main.async { ExtensionCore.shared.start() }
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        nonisolated(unsafe) var menu: NSMenu?
        nonisolated(unsafe) let target = self
        onMain { menu = ExtensionCore.shared.menu(for: menuKind, target: target) }
        return menu
    }

    @objc func performMenuAction(_ sender: NSMenuItem) {
        let tag = sender.tag
        onMain { ExtensionCore.shared.perform(tag: tag) }
    }

    override var toolbarItemName: String { "MacSteward" }

    override var toolbarItemToolTip: String { String(localized: "MacSteward 右键助手") }

    override var toolbarItemImage: NSImage {
        NSImage(systemSymbolName: "contextualmenu.and.cursorarrow", accessibilityDescription: "MacSteward")
            ?? NSImage(named: NSImage.actionTemplateName) ?? NSImage()
    }
}

/// 在主线程同步执行。已在主线程时直接执行，否则切过去等它完成（扩展的主运行循环平时是空闲的，不会互相等待）
private func onMain(_ body: @MainActor () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated(body)
    } else {
        DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
    }
}

@MainActor
final class ExtensionCore {
    static let shared = ExtensionCore()

    private var payload: FinderPayload
    /// 最近几次生成的菜单：每个菜单带着自己的动作表和生成那一刻的选中内容，
    /// 点击时按 tag 找到所属的菜单，不会把旧菜单的点击套到新菜单的选区上
    private var menus: [(renderer: MenuRenderer, items: [String], container: String?, kind: MenuKind)] = []
    private var nextTag = 1
    private var launching = false
    private static let cacheKey = "payload"
    /// 主程序没运行时，启动它并等端口出现的最长时间；超时的请求丢弃，避免很久以后突然执行
    private static let launchTimeout: TimeInterval = 15

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cached = try? JSONDecoder().decode(FinderPayload.self, from: data) {
            payload = cached
        } else {
            payload = FinderPayload(config: FinderConfig(), strings: Self.fallbackStrings(), runtime: Self.localRuntime())
        }
    }

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: FinderIPC.payload, object: nil, queue: .main) { note in
            let object = note.object as? String
            MainActor.assumeIsolated { ExtensionCore.shared.receive(payloadJSON: object) }
        }
        applyDirectories()
        center.postNotificationName(FinderIPC.hello, object: nil, userInfo: nil, deliverImmediately: true)
    }

    // MARK: - 设置

    private func receive(payloadJSON: String?) {
        guard let new = FinderIPC.decode(FinderPayload.self, from: payloadJSON) else { return }
        payload = new
        if let data = try? JSONEncoder().encode(new) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
        applyDirectories()
    }

    private func applyDirectories() {
        let paths = payload.config.enabled ? payload.config.monitoredPaths(home: PathFormat.realHome) : []
        FIFinderSyncController.default().directoryURLs = Set(paths.map { URL(fileURLWithPath: $0, isDirectory: true) })
    }

    /// 还没和主程序通信过时用扩展自己的本地化资源
    private static func fallbackStrings() -> MenuStrings { MenuStrings.localized() }

    private static func localRuntime() -> RuntimeState {
        var r = RuntimeState()
        for o in BuiltinOpener.all {
            for id in o.bundleIDs {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    r.openerPaths[o.id] = url.path
                    break
                }
            }
        }
        return r
    }

    // MARK: - 菜单

    func menu(for kind: FIMenuKind, target: AnyObject) -> NSMenu? {
        let controller = FIFinderSyncController.default()
        let menuKind: MenuKind
        switch kind {
        case .contextualMenuForItems: menuKind = .items
        case .contextualMenuForContainer: menuKind = .container
        case .contextualMenuForSidebar: menuKind = .sidebar
        case .toolbarItemMenu: menuKind = .toolbar
        @unknown default: return nil
        }
        let selected = menuKind == .container ? [] : (controller.selectedItemURLs() ?? [])
        let container = controller.targetedURL()?.path
        let context = MenuContext(kind: menuKind, items: selected.map(MenuItemInfo.init(url:)), container: container,
                                  runtime: payload.runtime)
        let nodes = MenuBuilder.build(config: payload.config, context: context, strings: payload.strings)
        guard !nodes.isEmpty else { return nil }
        let r = MenuRenderer(config: payload.config, firstTag: nextTag)
        let menu = r.menu(for: nodes, target: target, action: #selector(MacStewardFinderSync.performMenuAction(_:)))
        nextTag += max(r.actions.count, 1)
        if nextTag > 1_000_000 { nextTag = 1 }
        menus.append((r, selected.map(\.path), container, menuKind))
        if menus.count > 6 { menus.removeFirst(menus.count - 6) }
        return menu
    }

    func perform(tag: Int) {
        guard let entry = menus.last(where: { $0.renderer.action(forTag: tag) != nil }),
              let action = entry.renderer.action(forTag: tag) else { return }
        send(FinderRequest(action: action, items: entry.items, container: entry.container, kind: entry.kind))
    }

    // MARK: - 发送

    /// 在后台串行队列发送：主程序繁忙时发送最多等 2 秒，不能卡住访达等待菜单的主线程
    private static let sendQueue = DispatchQueue(label: "com.macsteward.finder.send")

    private func send(_ request: FinderRequest) {
        let timeout = Self.launchTimeout
        Self.sendQueue.async {
            if FinderMessagePort.send(request) { return }
            // 端口不存在说明主程序没在运行：启动它，等端口出现后再发（同一请求的 id 不变，主程序会去重）
            DispatchQueue.main.async { MainActor.assumeIsolated { ExtensionCore.shared.launchApp() } }
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                Thread.sleep(forTimeInterval: 0.25)
                if FinderMessagePort.send(request) { return }
            }
        }
    }

    private func launchApp() {
        guard !launching else { return }
        launching = true
        // 扩展位于 MacSteward.app/Contents/PlugIns/xxx.appex
        let appURL = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        config.arguments = ["--finder-request"]
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in
            Task { @MainActor in ExtensionCore.shared.launching = false }
        }
    }
}

