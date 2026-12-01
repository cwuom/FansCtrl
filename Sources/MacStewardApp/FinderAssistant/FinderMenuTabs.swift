import AppKit
import FinderKit
import FinderTools
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 新建文件

struct FinderNewFileTab: View {
    @Bindable var assistant: FinderAssistant
    private var strings: MenuStrings { FinderMenuView.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FinderCard(title: "模板", subtitle: "拖动调整顺序，双击名称可以改名。勾选“第一层”的模板直接显示在右键菜单里，其余放进“新建文件”子菜单。") {
                Button("恢复默认") { assistant.config.newFile.templates = NewFileSettings.defaultTemplates }
                    .controlSize(.small)
            } content: {
                VStack(alignment: .leading, spacing: 8) {
                    ReorderableList(items: $assistant.config.newFile.templates, rowHeight: 42) { $t in
                        templateRow($t)
                    }
                    HStack {
                        Button { addTemplates() } label: { Label("添加模板文件…", systemImage: "plus") }
                        Spacer()
                        Text("任何文件都可以作为模板，新建时复制一份").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            FinderCard(title: "新建之后") {
                VStack(spacing: 10) {
                    SettingRow(symbol: "arrow.up.forward.square", color: .blue, title: "自动打开") {
                        Toggle("自动打开", isOn: $assistant.config.newFile.autoOpen).labelsHidden().toggleStyle(.switch)
                    }
                    Divider()
                    SettingRow(symbol: "character.cursor.ibeam", color: .orange, title: "选中并开始重命名",
                               detail: "需要辅助功能权限；没有权限时只选中新文件") {
                        Toggle("选中并开始重命名", isOn: $assistant.config.newFile.autoRename).labelsHidden().toggleStyle(.switch)
                            .disabled(assistant.config.newFile.autoOpen)
                    }
                    Divider()
                    SettingRow(symbol: "speaker.wave.2", color: .pink, title: "播放提示音") {
                        Toggle("播放提示音", isOn: $assistant.config.newFile.playSound).labelsHidden().toggleStyle(.switch)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func templateRow(_ t: Binding<TemplateItem>) -> some View {
        let item = t.wrappedValue
        let missingApp = item.builtin?.requiredBundleID.map { !assistant.runtime.availableTemplates.contains(item.id) && !$0.isEmpty } ?? false
        HStack(spacing: 10) {
            Toggle("启用", isOn: t.enabled).labelsHidden().toggleStyle(.checkbox)
            if item.fileExtension.isEmpty {
                SymbolBadge(symbol: "square.and.pencil", color: .gray, size: 24)
            } else if let source = item.sourcePath {
                FileIcon(path: source, size: 24)
            } else {
                FileTypeIcon(fileExtension: item.fileExtension, size: 24)
            }
            EditableTitle(custom: t.title, fallback: strings.template(TemplateItem(id: item.id, enabled: true, fileExtension: item.fileExtension)))
            if missingApp {
                Text("未安装").font(.caption).foregroundStyle(.secondary)
                    .help("需要安装对应的 App 才能新建这种文档")
            }
            Text(item.fileExtension.isEmpty ? String(localized: "询问名称") : ".\(item.fileExtension)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
            Toggle("第一层", isOn: t.inMainMenu)
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("直接显示在右键菜单第一层")
            if item.isUserTemplate {
                Button {
                    assistant.config.newFile.templates.removeAll { $0.id == item.id }
                    if let s = item.sourcePath { try? FileManager.default.removeItem(atPath: s) }
                } label: { Image(systemName: "trash").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .help("删除这个模板")
                    .accessibilityLabel("删除模板")
            }
        }
        .opacity(missingApp ? 0.55 : 1)
    }

    private func addTemplates() {
        let fm = FileManager.default
        let dir = FinderAssistant.templatesDirectory
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for url in FinderPanels.chooseFiles(prompt: String(localized: "添加")) {
            // 复制一份保存，原文件之后移动或删除都不影响模板
            let id = "user.\(UUID().uuidString)"
            let dest = dir.appendingPathComponent(id).appendingPathExtension(url.pathExtension)
            do {
                try fm.copyItem(at: url, to: dest)
            } catch {
                FinderHUD.show(.failure, error.localizedDescription)
                continue
            }
            let base = FileNaming.split(url.lastPathComponent).base
            assistant.config.newFile.templates.append(
                TemplateItem(id: id, enabled: true, title: base, fileExtension: url.pathExtension, sourcePath: dest.path))
        }
    }
}

// MARK: - 打开方式

struct FinderOpenersTab: View {
    @Bindable var assistant: FinderAssistant
    @State private var showMissing = false
    private var strings: MenuStrings { FinderMenuView.strings }

    private func installed(_ o: OpenerItem) -> Bool { assistant.runtime.openerPaths[o.id] != nil }

    var body: some View {
        let missing = assistant.config.openers.filter { !installed($0) }
        VStack(alignment: .leading, spacing: 16) {
            FinderCard(title: "已安装的 App", subtitle: "拖动调整顺序。终端类 App 选中文件时会进入文件所在的文件夹。") {
                Toggle("收进子菜单", isOn: $assistant.config.groupOpeners).toggleStyle(.switch).controlSize(.small)
            } content: {
                VStack(alignment: .leading, spacing: 8) {
                    ReorderableList(items: installedBinding, rowHeight: 44) { $o in openerRow($o) }
                    Button { addApps() } label: { Label("添加 App…", systemImage: "plus") }
                }
            }
            if !missing.isEmpty {
                FinderCard(title: "未安装") {
                    Button(showMissing ? "收起" : "显示 \(missing.count) 个") { withAnimation { showMissing.toggle() } }
                        .controlSize(.small)
                } content: {
                    if showMissing {
                        let names = missing.map { strings.opener($0) }.joined(separator: String(localized: "、"))
                        Text(names).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Text("安装后会自动出现在上面的列表里").font(.caption).foregroundStyle(.tertiary)
                    } else {
                        Text("这些 App 装好后会自动可用").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// 只对已安装的项目排序，未安装的保持在后面
    private var installedBinding: Binding<[OpenerItem]> {
        Binding(get: { assistant.config.openers.filter(installed) }, set: { new in
            let rest = assistant.config.openers.filter { !installed($0) }
            assistant.config.openers = new + rest
        })
    }

    @ViewBuilder
    private func openerRow(_ o: Binding<OpenerItem>) -> some View {
        let item = o.wrappedValue
        HStack(spacing: 10) {
            Toggle("启用", isOn: o.enabled).labelsHidden().toggleStyle(.checkbox)
            if let path = assistant.runtime.openerPaths[item.id] { FileIcon(path: path, size: 26) }
            EditableTitle(custom: o.title, fallback: strings.opener(OpenerItem(id: item.id, enabled: true, appPath: item.appPath)))
            if let modes = item.builtin?.modes, modes.count > 1 {
                Picker("打开方式", selection: o.mode) {
                    ForEach(modes, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
            }
            if item.builtin == nil {
                Button {
                    assistant.config.openers.removeAll { $0.id == item.id }
                } label: { Image(systemName: "trash").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("移除")
            }
        }
    }

    private func addApps() {
        for url in FinderPanels.chooseApps() {
            guard !assistant.config.openers.contains(where: { $0.appPath == url.path }) else { continue }
            if let id = Bundle(url: url)?.bundleIdentifier, let b = BuiltinOpener.all.first(where: { $0.bundleIDs.contains(id) }),
               let index = assistant.config.openers.firstIndex(where: { $0.id == b.id }) {
                // 内置列表里已有这个 App，直接启用
                assistant.config.openers[index].enabled = true
                continue
            }
            assistant.config.openers.insert(OpenerItem(id: "user.\(UUID().uuidString)", enabled: true, appPath: url.path), at: 0)
        }
        assistant.refreshRuntime()
    }
}

// MARK: - 工具箱

struct FinderToolsTab: View {
    @Bindable var assistant: FinderAssistant
    private var strings: MenuStrings { FinderMenuView.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("只在适用时出现：比如图片转换只在选中图片时显示，解散文件夹只在选中文件夹时显示。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Menu("批量") {
                    Button("全部开启") { setAll(true) }
                    Button("全部关闭") { setAll(false) }
                    Divider()
                    Button("恢复默认") { assistant.config.tools = FinderConfig.defaultTools }
                }
                .fixedSize()
            }
            ForEach(ToolID.Group.allCases, id: \.self) { group in
                let indices = assistant.config.tools.indices.filter { assistant.config.tools[$0].tool?.group == group }
                if !indices.isEmpty {
                    FinderCard(title: group.title) {
                        VStack(spacing: 10) {
                            ForEach(Array(indices.enumerated()), id: \.element) { n, i in
                                if n > 0 { Divider() }
                                toolRow($assistant.config.tools[i], color: group.color)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func toolRow(_ item: Binding<ToolItem>, color: Color) -> some View {
        if let tool = item.wrappedValue.tool {
            HStack(spacing: 12) {
                SymbolBadge(symbol: tool.symbol, color: color)
                VStack(alignment: .leading, spacing: 2) {
                    EditableTitle(custom: item.title, fallback: tool.defaultTitle)
                    Text(tool.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if !tool.options.isEmpty {
                    Picker("选项", selection: Binding(get: { item.wrappedValue.option ?? tool.options[0] }, set: { item.wrappedValue.option = $0 })) {
                        ForEach(tool.options, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
                Toggle(tool.defaultTitle, isOn: item.enabled).labelsHidden().toggleStyle(.switch)
            }
        }
    }

    private func setAll(_ on: Bool) {
        for i in assistant.config.tools.indices { assistant.config.tools[i].enabled = on }
    }
}

extension ToolID.Group {
    var title: LocalizedStringKey {
        switch self {
        case .info: return "信息"
        case .organize: return "整理"
        case .share: return "分享与图片"
        case .visibility: return "显示与隐藏"
        case .permission: return "锁定与权限"
        case .image: return "图片转换"
        case .archive: return "压缩与解压"
        case .danger: return "删除"
        }
    }

    var color: Color {
        switch self {
        case .info: return .blue
        case .organize: return .orange
        case .share: return .pink
        case .visibility: return .gray
        case .permission: return .green
        case .image: return .purple
        case .archive: return .brown
        case .danger: return .red
        }
    }
}

// MARK: - 拷贝与常用目录

struct FinderFoldersTab: View {
    @Bindable var assistant: FinderAssistant

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FinderCard(title: "拷贝到 / 移动到", subtitle: "选中文件后右键，一步拷贝或移动到这些文件夹。重名时自动改名，不会覆盖。") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 18) {
                        Toggle("显示“拷贝到”", isOn: $assistant.config.copyToEnabled)
                        Toggle("显示“移动到”", isOn: $assistant.config.moveToEnabled)
                    }
                    .toggleStyle(.checkbox)
                    FolderListEditor(folders: $assistant.config.sendToFolders)
                }
            }
            FinderCard(title: "常用目录", subtitle: "在任何位置右键都能直接打开。也可以对文件夹使用“添加到常用目录”。") {
                Toggle("显示", isOn: $assistant.config.favoritesEnabled).toggleStyle(.switch).controlSize(.small)
            } content: {
                FolderListEditor(folders: $assistant.config.favorites)
            }
        }
    }
}

private struct FolderListEditor: View {
    @Binding var folders: [FolderEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if folders.isEmpty {
                Text("还没有文件夹").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 44)
            } else {
                ReorderableList(items: $folders, rowHeight: 44) { $f in
                    let entry = f
                    HStack(spacing: 10) {
                        FileIcon(path: entry.expandedPath, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            EditableTitle(custom: $f.title, fallback: FileManager.default.displayName(atPath: entry.expandedPath))
                            Text(entry.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        if !FileManager.default.fileExists(atPath: entry.expandedPath) {
                            Label("不存在", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                        }
                        Button {
                            folders.removeAll { $0.id == entry.id }
                        } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("移除 \(entry.displayTitle)")
                    }
                }
            }
            Button {
                for url in FinderPanels.chooseFolders(prompt: String(localized: "添加")) {
                    let path = PathFormat.abbreviateTilde(url.path, home: PathFormat.realHome)
                    if !folders.contains(where: { $0.expandedPath == url.path }) { folders.append(FolderEntry(path: path)) }
                }
            } label: { Label("添加文件夹…", systemImage: "plus") }
        }
    }
}

// MARK: - 文件夹图标

struct FinderIconsTab: View {
    @Bindable var assistant: FinderAssistant
    @State private var color = Color.blue
    @State private var useColor = false
    @State private var symbol: String? = "star.fill"

    private var strings: MenuStrings { FinderMenuView.strings }
    static let symbols = [
        "star.fill", "heart.fill", "bolt.fill", "flame.fill", "leaf.fill", "sparkles", "moon.fill", "sun.max.fill",
        "cloud.fill", "folder.fill", "doc.text", "book", "graduationcap", "briefcase", "cart", "creditcard",
        "photo", "camera", "film", "music.note", "mic", "gamecontroller", "paintbrush", "pencil",
        "hammer", "wrench.and.screwdriver", "terminal", "chevron.left.forwardslash.chevron.right", "cpu", "server.rack", "externaldrive", "network",
        "lock", "key", "shield", "person", "person.2", "house", "airplane", "car",
        "globe", "map", "flag", "bookmark", "tag", "archivebox", "trash", "apple.logo",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FinderCard(title: "图标预设", subtitle: "选中文件夹后右键 > 文件夹图标。点击预设切换是否显示在菜单里，右键可以直接应用到文件夹。") {
                Toggle("显示", isOn: $assistant.config.folderIconsEnabled).toggleStyle(.switch).controlSize(.small)
            } content: {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 10)], spacing: 12) {
                    ForEach($assistant.config.folderIcons) { $preset in presetCell($preset) }
                }
            }
            FinderCard(title: "新建预设") {
                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 8) {
                        Image(nsImage: FolderIconRenderer.render(colorHex: useColor ? NSColor(color).hexString : nil, symbol: symbol, size: 128))
                            .resizable()
                            .frame(width: 96, height: 96)
                            .accessibilityLabel("新预设的预览")
                        Button("添加到预设") { addPreset() }
                            .glassButtonStyle(prominent: true)
                        Button("使用图片…") { addImagePreset() }
                            .controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Toggle("着色", isOn: $useColor).toggleStyle(.checkbox)
                            ColorPicker("颜色", selection: $color, supportsOpacity: false).labelsHidden().disabled(!useColor)
                            Spacer()
                            Button("不加符号") { symbol = nil }.controlSize(.small).disabled(symbol == nil)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 8), spacing: 6) {
                            ForEach(Self.symbols, id: \.self) { s in
                                Button { symbol = s } label: {
                                    Image(systemName: s)
                                        .font(.system(size: 14))
                                        .frame(width: 30, height: 30)
                                        .background(symbol == s ? Color.accentColor.opacity(0.25) : Color.clear,
                                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .help(s)
                                .accessibilityLabel(s)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func presetCell(_ preset: Binding<FolderIconPreset>) -> some View {
        let p = preset.wrappedValue
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: FolderIconRenderer.image(for: p, size: 128))
                    .resizable()
                    .frame(width: 60, height: 60)
                    .opacity(p.enabled ? 1 : 0.35)
                if p.enabled {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .font(.system(size: 15))
                        .offset(x: 4, y: -2)
                }
            }
            Text(strings.folderIcon(p)).font(.caption).lineLimit(1).foregroundStyle(p.enabled ? .primary : .secondary)
        }
        .frame(width: 86, height: 86)
        .contentShape(Rectangle())
        .onTapGesture { preset.wrappedValue.enabled.toggle() }
        .contextMenu {
            Button("应用到文件夹…") { apply(p) }
            if p.isUserPreset {
                Button("删除预设", role: .destructive) {
                    assistant.config.folderIcons.removeAll { $0.id == p.id }
                    if let path = p.imagePath { try? FileManager.default.removeItem(atPath: path) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.folderIcon(p))
        .accessibilityValue(p.enabled ? "显示在菜单中" : "不显示")
        .accessibilityAddTraits(.isButton)
    }

    private func addPreset() {
        let preset = FolderIconPreset(id: "user.\(UUID().uuidString)", colorHex: useColor ? NSColor(color).hexString : nil, symbol: symbol)
        assistant.config.folderIcons.append(preset)
    }

    private func addImagePreset() {
        guard let url = FinderPanels.chooseFiles(prompt: String(localized: "使用"), types: [.image], multiple: false).first else { return }
        let id = "user.\(UUID().uuidString)"
        let dir = FinderAssistant.iconsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(id).appendingPathExtension(url.pathExtension)
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            assistant.config.folderIcons.append(FolderIconPreset(id: id, title: FileNaming.split(url.lastPathComponent).base,
                                                                 imagePath: dest.path))
        } catch {
            FinderHUD.show(.failure, error.localizedDescription)
        }
    }

    private func apply(_ preset: FolderIconPreset) {
        let folders = FinderPanels.chooseFolders(prompt: String(localized: "应用图标"))
        guard !folders.isEmpty else { return }
        let request = FinderRequest(action: .folderIcon(preset.id), items: folders.map(\.path), container: nil, kind: .items)
        Task { await assistant.runner.perform(request) }
    }
}
