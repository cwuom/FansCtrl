import AppKit
import FinderKit
import SwiftUI

enum FinderTab: String, CaseIterable, Identifiable {
    case general, newFile, openers, tools, folders, icons

    var id: Self { self }

    var title: String {
        switch self {
        case .general: return String(localized: "常规")
        case .newFile: return String(localized: "新建文件")
        case .openers: return String(localized: "打开方式")
        case .tools: return String(localized: "工具箱")
        case .folders: return String(localized: "拷贝与常用")
        case .icons: return String(localized: "文件夹图标")
        }
    }
}

/// 主窗口“右键助手”页面
struct FinderMenuView: View {
    @Bindable var assistant: FinderAssistant
    @SceneStorage("finderTab") private var tab: FinderTab = .general

    static let strings = MenuStrings.localized()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FinderHeroCard(assistant: assistant)
            Picker("分页", selection: $tab) {
                ForEach(FinderTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            Group {
                switch tab {
                case .general: FinderGeneralTab(assistant: assistant)
                case .newFile: FinderNewFileTab(assistant: assistant)
                case .openers: FinderOpenersTab(assistant: assistant)
                case .tools: FinderToolsTab(assistant: assistant)
                case .folders: FinderFoldersTab(assistant: assistant)
                case .icons: FinderIconsTab(assistant: assistant)
                }
            }
            .transition(.opacity)
            .animation(.smooth(duration: 0.2), value: tab)
        }
        .onAppear {
            assistant.refreshRuntime()
            assistant.refreshAccessibility()
            Task { await assistant.refreshExtensionStatus() }
        }
        // 从系统设置授权回来后刷新状态
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            assistant.refreshAccessibility()
            Task { await assistant.refreshExtensionStatus() }
        }
    }
}

// MARK: - 顶部状态

private struct FinderHeroCard: View {
    @Bindable var assistant: FinderAssistant

    private enum Status { case ready, off, extensionOff, unbundled, checking, working, needsRestart, failed }

    private var status: Status {
        if FinderAssistant.extensionURL == nil { return .unbundled }
        switch assistant.activation {
        case .working: return .working
        case .needsFinderRestart: return .needsRestart
        case .failed: return .failed
        case .idle: break
        }
        if !assistant.config.enabled { return .off }
        switch assistant.extensionEnabled {
        case .none: return .checking
        case .some(true): return .ready
        case .some(false): return .extensionOff
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "contextualmenu.and.cursorarrow")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 60, height: 60)
                .shadow(color: .indigo.opacity(0.3), radius: 8, y: 4)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("访达右键菜单").font(.title2.weight(.semibold))
                    HStack(spacing: 6) {
                        if status == .working {
                            ProgressView().controlSize(.mini)
                        } else {
                            Circle().fill(statusColor).frame(width: 8, height: 8).accessibilityHidden(true)
                        }
                        Text(statusText).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("启用右键菜单", isOn: enabledBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.large)
                    .disabled(status == .working || status == .unbundled)
                    .help("打开后立即在访达中生效；关闭后右键菜单里不再显示 MacSteward 的项目")
            }
            switch status {
            case .extensionOff, .failed:
                callout(symbol: "puzzlepiece.extension.fill",
                        title: status == .failed ? "没能开启右键助手" : "访达扩展还没有启用",
                        detail: failureDetail) {
                    Button("系统设置…") { assistant.openExtensionSettings() }
                    Button("重试") { Task { await assistant.activate() } }
                        .glassButtonStyle(prominent: true)
                }
            case .needsRestart:
                callout(symbol: "arrow.clockwise.circle.fill", title: "需要重新启动访达",
                        detail: String(localized: "扩展已经启用，但访达还没有加载它。重新启动访达后立即生效，打开的访达窗口会自动恢复。")) {
                    Button("重新启动访达") { Task { await assistant.restartFinder() } }
                        .glassButtonStyle(prominent: true)
                }
            case .unbundled:
                NoticeRow(text: String(localized: "当前运行的是开发构建，没有包含访达扩展。用 scripts/build-app.sh 打包后，右键菜单才会出现在访达里；中键呼出的备用菜单仍然可以测试。"))
            default:
                EmptyView()
            }
        }
        .padding(18)
        .glassCard(cornerRadius: 22)
        .animation(.smooth(duration: 0.2), value: status)
    }

    private var failureDetail: String {
        if case .failed(let message) = assistant.activation { return message }
        return String(localized: "打开右上角的开关即可启用；也可以在“系统设置 > 通用 > 登录项与扩展”里打开。")
    }

    private func callout<Buttons: View>(symbol: String, title: LocalizedStringKey, detail: String,
                                        @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.orange).font(.title3).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            buttons()
        }
        .padding(12)
        .glassCard(cornerRadius: 14, tint: Color.orange.opacity(0.12))
    }

    /// 一个开关管到底：打开时注册并启用访达扩展，并确认访达已经加载；关闭时只隐藏菜单项
    private var enabledBinding: Binding<Bool> {
        Binding(get: {
            assistant.config.enabled && (status == .ready || status == .checking || status == .working)
        }, set: { on in
            if on {
                Task { await assistant.activate() }
            } else {
                assistant.config.enabled = false
            }
        })
    }

    private var statusColor: Color {
        switch status {
        case .ready: return .green
        case .off, .checking, .working: return .secondary
        case .extensionOff, .unbundled, .needsRestart, .failed: return .orange
        }
    }

    private var statusText: String {
        switch status {
        case .ready:
            let scope: String
            switch assistant.config.scope {
            case .everywhere: scope = String(localized: "所有磁盘")
            case .home: scope = String(localized: "个人文件夹")
            case .custom: scope = String(localized: "指定的文件夹")
            }
            return String(localized: "已启用 · 在\(scope)中右键即可使用")
        case .off: return String(localized: "已关闭")
        case .checking: return String(localized: "正在检查访达扩展…")
        case .working: return String(localized: "正在开启，并确认访达已加载…")
        case .extensionOff: return String(localized: "访达扩展未启用")
        case .needsRestart: return String(localized: "等待访达加载扩展")
        case .failed: return String(localized: "开启失败")
        case .unbundled: return String(localized: "开发构建，访达扩展不可用")
        }
    }
}

// MARK: - 常规

struct FinderGeneralTab: View {
    @Bindable var assistant: FinderAssistant
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    appearanceCard.frame(minWidth: 340)
                    MenuPreviewCard(assistant: assistant).frame(width: 300)
                }
                VStack(spacing: 16) {
                    MenuPreviewCard(assistant: assistant)
                    appearanceCard
                }
            }
            hotMenuCard
            permissionsCard
            HStack {
                Spacer()
                Button("恢复全部默认设置…", role: .destructive) { confirmReset = true }
            }
        }
        .confirmationDialog("恢复右键助手的全部默认设置？", isPresented: $confirmReset) {
            Button("恢复默认", role: .destructive) { assistant.resetToDefaults() }
        } message: {
            Text("模板、打开方式、常用目录和图标预设都会回到初始状态。")
        }
    }

    private var appearanceCard: some View {
        FinderCard(title: "菜单样式", subtitle: "决定右键菜单里显示什么、怎么排列") {
            VStack(spacing: 10) {
                SettingRow(symbol: "photo", color: .blue, title: "显示图标", detail: "单色符号与系统菜单一致，打开方式显示 App 图标") {
                    Toggle("显示图标", isOn: $assistant.config.showIcons).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                SettingRow(symbol: "photo.stack", color: .purple, title: "图片转换收进子菜单") {
                    Toggle("图片转换收进子菜单", isOn: $assistant.config.groupImageConversion).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                SettingRow(symbol: "ellipsis.circle", color: .gray, title: "工具收进“更多操作”", detail: "菜单更短，常用项需要多点一层") {
                    Toggle("工具收进“更多操作”", isOn: $assistant.config.groupTools).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                SettingRow(symbol: "arrow.up.forward.app", color: .teal, title: "打开方式收进子菜单", detail: "收进“在 App 中打开”，菜单更短") {
                    Toggle("打开方式收进子菜单", isOn: $assistant.config.groupOpeners).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                SettingRow(symbol: "scope", color: .orange, title: "生效范围") {
                    Picker("生效范围", selection: $assistant.config.scope) {
                        Text("所有磁盘").tag(MenuScope.everywhere)
                        Text("个人文件夹").tag(MenuScope.home)
                        Text("指定文件夹").tag(MenuScope.custom)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if assistant.config.scope == .custom { scopeEditor }
            }
        }
    }

    private var scopeEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(assistant.config.customScopePaths, id: \.self) { path in
                HStack(spacing: 8) {
                    FileIcon(path: PathFormat.expandTilde(path, home: PathFormat.realHome), size: 18)
                    Text(path).font(.callout).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button {
                        assistant.config.customScopePaths.removeAll { $0 == path }
                    } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除 \(path)")
                }
            }
            Button {
                for url in FinderPanels.chooseFolders(prompt: String(localized: "添加")) {
                    let p = PathFormat.abbreviateTilde(url.path, home: PathFormat.realHome)
                    if !assistant.config.customScopePaths.contains(p) { assistant.config.customScopePaths.append(p) }
                }
            } label: { Label("添加文件夹…", systemImage: "plus") }
        }
        .padding(.leading, 38)
    }

    private var hotMenuCard: some View {
        FinderCard(title: "备用呼出方式",
                   subtitle: "iCloud 云盘、OneDrive 等由文件提供程序管理的文件夹不显示扩展菜单，可以用下面的方式在访达里呼出同样的菜单，作用于当前选中的项目。") {
            VStack(spacing: 10) {
                SettingRow(symbol: "computermouse", color: .indigo, title: "鼠标中键点击",
                           detail: "触控板可以用 MiddleClick 等工具把三指轻点映射成中键") {
                    Toggle("鼠标中键点击", isOn: $assistant.config.hotMenu.middleClick).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                SettingRow(symbol: "keyboard", color: .indigo, title: "按住修饰键再右键",
                           detail: "需要辅助功能权限，用来拦下访达自己的右键菜单") {
                    HStack(spacing: 8) {
                        Picker("修饰键", selection: $assistant.config.hotMenu.modifier) {
                            Text("⇧ Shift").tag(HotModifier.shift)
                            Text("⌥ Option").tag(HotModifier.option)
                            Text("⌘ Command").tag(HotModifier.command)
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(!assistant.config.hotMenu.modifierClick)
                        Toggle("按住修饰键再右键", isOn: $assistant.config.hotMenu.modifierClick).labelsHidden().toggleStyle(.switch)
                    }
                }
                if assistant.config.hotMenu.modifierClick && !assistant.accessibilityTrusted {
                    HStack {
                        Label("还没有辅助功能权限", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button("授权…") { assistant.requestAccessibility() }
                    }
                    .padding(.leading, 38)
                }
            }
        }
    }

    private var permissionsCard: some View {
        FinderCard(title: "权限", subtitle: "按需授权，不给也能使用大部分功能") {
            VStack(spacing: 10) {
                SettingRow(symbol: "internaldrive", color: .gray, title: "完全磁盘访问权限",
                           detail: "处理桌面、文稿、下载等受保护的文件夹时不再逐个询问。系统不会自动列出本 App，需要点列表下方的 + 添加，或把访达里选中的 MacSteward 拖进去") {
                    PermissionState(granted: assistant.fullDiskAccess, action: "添加…") { assistant.requestFullDiskAccess() }
                }
                Divider()
                SettingRow(symbol: "accessibility", color: .blue, title: "辅助功能",
                           detail: "修饰键右键、新建后自动重命名需要。列表里已打开却仍显示未授权时，点授权会清掉旧版本留下的无效记录") {
                    PermissionState(granted: assistant.accessibilityTrusted, action: "授权…") { assistant.requestAccessibility() }
                }
                Divider()
                SettingRow(symbol: "gearshape.2", color: .purple, title: "自动化",
                           detail: "读取访达选中项、打印时系统会询问一次") {
                    Button("打开设置…") { SystemSettingsLink.open("Privacy_Automation") }
                }
            }
        }
    }
}

/// 已授权显示绿色勾，未授权显示按钮
private struct PermissionState: View {
    let granted: Bool
    let action: LocalizedStringKey
    let perform: () -> Void

    var body: some View {
        if granted {
            Label("已授权", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
        } else {
            Button(action, action: perform)
        }
    }
}

// MARK: - 菜单预览

private enum PreviewScenario: String, CaseIterable, Identifiable {
    case background, file, image, folder, archive

    var id: Self { self }

    var title: String {
        switch self {
        case .background: return String(localized: "空白处")
        case .file: return String(localized: "文件")
        case .image: return String(localized: "图片")
        case .folder: return String(localized: "文件夹")
        case .archive: return String(localized: "压缩包")
        }
    }

    func context(runtime: RuntimeState) -> MenuContext {
        let home = PathFormat.realHome
        switch self {
        case .background:
            return MenuContext(kind: .container, items: [], container: home + "/Desktop", runtime: runtime)
        case .file:
            return MenuContext(kind: .items, items: [MenuItemInfo(path: home + "/Documents/Report.docx", isDirectory: false)],
                               container: home + "/Documents", runtime: runtime)
        case .image:
            return MenuContext(kind: .items, items: [MenuItemInfo(path: home + "/Pictures/Photo.png", isDirectory: false)],
                               container: home + "/Pictures", runtime: runtime)
        case .folder:
            return MenuContext(kind: .items, items: [MenuItemInfo(path: home + "/Projects", isDirectory: true)],
                               container: home, runtime: runtime)
        case .archive:
            return MenuContext(kind: .items, items: [MenuItemInfo(path: home + "/Downloads/Archive.zip", isDirectory: false)],
                               container: home + "/Downloads", runtime: runtime)
        }
    }
}

private struct MenuPreviewCard: View {
    let assistant: FinderAssistant
    @State private var scenario: PreviewScenario = .background

    var body: some View {
        let nodes = MenuBuilder.build(config: assistant.config, context: scenario.context(runtime: assistant.runtime),
                                      strings: FinderMenuView.strings)
        let renderer = MenuRenderer(config: assistant.config)
        FinderCard(title: "实时预览", subtitle: "修改设置后立即反映在这里") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("场景", selection: $scenario) {
                    ForEach(PreviewScenario.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                if nodes.isEmpty {
                    Text("右键菜单已关闭").font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    MenuMock(nodes: nodes, renderer: renderer)
                }
            }
        }
    }
}

/// 仿系统右键菜单的静态预览。子菜单点击后就地展开
private struct MenuMock: View {
    let nodes: [MenuNode]
    let renderer: MenuRenderer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
                MenuMockRow(node: node, renderer: renderer, depth: 0)
            }
        }
        .padding(5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("右键菜单预览")
    }
}

private struct MenuMockRow: View {
    let node: MenuNode
    let renderer: MenuRenderer
    let depth: Int
    @State private var hovering = false
    @State private var expanded = false

    var body: some View {
        switch node {
        case .separator:
            Divider().padding(.vertical, 4).padding(.horizontal, 8)
        case .item(let entry):
            row(title: entry.title, icon: entry.icon, isSubmenu: false)
        case .submenu(let title, let icon, let children):
            VStack(alignment: .leading, spacing: 0) {
                row(title: title, icon: icon, isSubmenu: true)
                    .onTapGesture { withAnimation(.snappy(duration: 0.2)) { expanded.toggle() } }
                if expanded {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                            MenuMockRow(node: child, renderer: renderer, depth: depth + 1)
                        }
                    }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(.separator).frame(width: 1).padding(.leading, 10)
                    }
                }
            }
        }
    }

    private func row(title: String, icon: MenuIcon, isSubmenu: Bool) -> some View {
        HStack(spacing: 7) {
            Group {
                if case .symbol(let name) = icon {
                    Image(systemName: name).font(.system(size: 12)).frame(width: 16, height: 16)
                } else if let image = renderer.image(for: icon) {
                    Image(nsImage: image).resizable().frame(width: 16, height: 16)
                } else if icon != .none {
                    Color.clear.frame(width: 16, height: 16)
                }
            }
            .foregroundStyle(hovering ? .white : .primary)
            Text(title).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 12)
            if isSubmenu {
                Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovering ? .white : .secondary)
            }
        }
        .foregroundStyle(hovering ? .white : .primary)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(hovering ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSubmenu ? .isButton : [])
    }
}
