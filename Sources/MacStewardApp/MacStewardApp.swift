import AppKit
import FanCore
import SwiftUI

enum AppPreferences {
    static let showWindowOnLaunch = "showWindowOnLaunch"
    /// 访达扩展为执行右键动作而拉起 App 时带这个参数，此时不弹主窗口
    static let launchedForFinder = CommandLine.arguments.contains("--finder-request")
}

/// 右键助手要在 App 启动时就开始监听访达扩展的请求，不能等主窗口出现
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            FinderAssistant.shared.start()
        }
    }
}

@main
struct MacStewardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = StatusModel()
    @State private var resources = ResourceMonitor()
    @AppStorage(AppPreferences.showWindowOnLaunch) private var showWindowOnLaunch = true

    init() {
        // 系统在进程启动时就按偏好选定了界面语言，迁移过来的语言要下次打开才生效，设置页会提示重新打开
        if let domain = Bundle.main.bundleIdentifier {
            LegacyFansCtrl.migratePreferences(defaults: .standard, domain: domain)
        }
    }

    var body: some Scene {
        Window("MacSteward", id: MainWindow.id) {
            MainWindow(model: model, resources: resources)
        }
        .defaultSize(width: 920, height: 680)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(showWindowOnLaunch && !AppPreferences.launchedForFinder ? .presented : .suppressed)

        MenuBarExtra {
            PanelView(model: model, resources: resources)
        } label: {
            // 强力压制期间在菜单栏直接显示倒计时，面板收起也能看到
            HStack(spacing: 3) {
                Image(systemName: model.suppressCountdown == nil
                      ? (model.status?.selectedProfile.symbolName ?? "fan")
                      : ControlState.suppressed.symbolName)
                if let left = model.suppressCountdown {
                    Text("\(left)s").monospacedDigit()
                }
            }
            .accessibilityLabel(model.suppressCountdown.map { "MacSteward 强力压制中，剩余 \($0) 秒" } ?? "MacSteward 风扇控制")
            .task { await model.refresh() }
            .background(MainWindowOpener())
        }
        .menuBarExtraStyle(.window)
    }
}

/// 菜单栏图标一直存在，借它的环境拿到 openWindow，供右键菜单里的“设置”等非 SwiftUI 代码打开主窗口
private struct MainWindowOpener: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear { AppNavigation.shared.openMainWindow = { openWindow(id: MainWindow.id) } }
    }
}
