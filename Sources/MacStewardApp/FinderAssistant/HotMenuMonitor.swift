import AppKit
import ApplicationServices
import FinderKit

/// 访达扩展的菜单不会出现在 iCloud 云盘、OneDrive 等文件提供程序目录里。
/// 这里提供备用入口：在访达里按鼠标中键，或按住修饰键再右键，弹出同样的菜单，作用于访达当前选中的项目。
@MainActor
final class HotMenuMonitor: NSObject {
    private var settings = HotMenuSettings()
    private var globalMonitor: Any?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    /// 吞掉了右键按下，对应的抬起也要吞掉，否则访达会收到半个点击
    private var swallowRightUp = false
    private var renderer: MenuRenderer?
    private var context: (items: [String], container: String?, kind: MenuKind)?

    static let finderID = "com.apple.finder"

    func apply(_ new: HotMenuSettings) {
        let accessibility = AXIsProcessTrusted()
        settings = new
        stop()
        // 修饰键 + 右键必须吞掉原事件（否则访达自己的菜单也会弹出），只能用需要辅助功能权限的事件监听
        if accessibility, new.middleClick || new.modifierClick {
            startTap()
        } else if new.middleClick {
            // 没有辅助功能权限时中键仍可用：只监听不拦截，访达对中键没有默认行为
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .otherMouseDown) { event in
                guard event.buttonNumber == 2 else { return }
                let point = event.cgEvent?.location ?? .zero
                MainActor.assumeIsolated { HotMenuMonitor.handle(point: point, monitor: FinderAssistant.shared.hotMenu) }
            }
        }
    }

    private func stop() {
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        globalMonitor = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
    }

    private func startTap() {
        let mask = (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.rightMouseUp.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<HotMenuMonitor>.fromOpaque(refcon).takeUnretainedValue()
            // 事件源加在主运行循环上，回调就在主线程；CGEvent 不是 Sendable，借局部变量带出隔离闭包
            nonisolated(unsafe) let input = event
            nonisolated(unsafe) var output: Unmanaged<CGEvent>?
            MainActor.assumeIsolated { output = monitor.filter(type: type, event: input) }
            return output
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: CGEventMask(mask), callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        tap = port
        tapSource = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func filter(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .rightMouseDown:
            if settings.modifierClick, event.flags.contains(requiredFlag), Self.finderOwnsWindow(at: event.location) {
                swallowRightUp = true
                let point = event.location
                DispatchQueue.main.async { Self.handle(point: point, monitor: self) }
                return nil
            }
        case .rightMouseUp:
            if swallowRightUp {
                swallowRightUp = false
                return nil
            }
        case .otherMouseDown:
            if settings.middleClick, event.getIntegerValueField(.mouseEventButtonNumber) == 2,
               Self.finderOwnsWindow(at: event.location) {
                let point = event.location
                DispatchQueue.main.async { Self.handle(point: point, monitor: self) }
                return nil
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private var requiredFlag: CGEventFlags {
        switch settings.modifier {
        case .shift: return .maskShift
        case .option: return .maskAlternate
        case .command: return .maskCommand
        }
    }

    // MARK: - 弹出菜单

    fileprivate static func handle(point: CGPoint, monitor: HotMenuMonitor) {
        guard finderOwnsWindow(at: point) else { return }
        monitor.showMenu()
    }

    /// 鼠标下面最上层的窗口属于访达（含桌面）。CGWindow 坐标原点在主屏左上角，和 CGEvent 一致
    static func finderOwnsWindow(at point: CGPoint) -> Bool {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: finderID).first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        for info in list {
            guard let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let layer = info[kCGWindowLayer as String] as? Int, layer >= 0,
                  (info[kCGWindowAlpha as String] as? CGFloat ?? 1) > 0 else { continue }
            let rect = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
            guard rect.contains(point) else { continue }
            // 程序坞、菜单栏等高层窗口挡在上面时不算访达
            return (info[kCGWindowOwnerPID as String] as? pid_t) == finder.processIdentifier
        }
        // 没有普通窗口覆盖时点在桌面上，桌面也属于访达
        return true
    }

    private func showMenu() {
        let assistant = FinderAssistant.shared
        let (items, container) = Self.finderSelection()
        let kind: MenuKind = items.isEmpty ? .container : .items
        let ctx = MenuContext(kind: kind, items: items.map { MenuItemInfo(url: URL(fileURLWithPath: $0)) }, container: container,
                              runtime: assistant.runtime)
        let nodes = MenuBuilder.build(config: assistant.config, context: ctx, strings: MenuStrings.localized())
        guard !nodes.isEmpty else { return }
        let r = MenuRenderer(config: assistant.config)
        renderer = r
        context = (items, container, kind)
        let menu = r.menu(for: nodes, target: self, action: #selector(menuAction(_:)))
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let r = renderer, let action = r.action(forTag: sender.tag), let ctx = context else { return }
        let request = FinderRequest(action: action, items: ctx.items, container: ctx.container, kind: ctx.kind)
        Task { await FinderAssistant.shared.runner.perform(request) }
    }

    /// 通过 Apple 事件读取访达当前的选中项和所在文件夹。
    /// 用列表逐项返回而不是拼成一段文字：文件名里可以有换行，按行拆分会把一个路径拆成几个
    static func finderSelection() -> (items: [String], container: String?) {
        let source = """
        with timeout of 3 seconds
            tell application id "com.apple.finder"
                set loc to ""
                try
                    set loc to POSIX path of (insertion location as alias)
                end try
                set paths to {}
                repeat with i in (selection as alias list)
                    set end of paths to POSIX path of i
                end repeat
                return {loc, paths}
            end tell
        end timeout
        """
        var error: NSDictionary?
        guard let result = NSAppleScript(source: source)?.executeAndReturnError(&error), error == nil,
              result.numberOfItems == 2 else { return ([], nil) }
        func trimmed(_ p: String) -> String { p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p }
        let loc = result.atIndex(1)?.stringValue ?? ""
        var items: [String] = []
        if let list = result.atIndex(2), list.numberOfItems > 0 {
            for i in 1...list.numberOfItems {
                if let p = list.atIndex(i)?.stringValue, !p.isEmpty { items.append(trimmed(p)) }
            }
        }
        return (items, loc.isEmpty ? nil : trimmed(loc))
    }
}

/// 让非 SwiftUI 代码（扩展请求、菜单）也能打开主窗口的指定页面
@MainActor
@Observable
final class AppNavigation {
    static let shared = AppNavigation()
    var requested: MainSection?
    @ObservationIgnored var openMainWindow: (() -> Void)?

    func show(_ section: MainSection) {
        requested = section
        openMainWindow?()
        NSApp.activate()
    }
}
