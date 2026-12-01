import AppKit
import FinderKit
import SwiftUI
import UniformTypeIdentifiers

/// 系统设置风格的彩色圆角图标
struct SymbolBadge: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 26

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolRenderingMode(.monochrome)
            }
            .shadow(color: color.opacity(0.25), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

/// 右键助手页面的卡片：标题行 + 内容，统一圆角和内边距
struct FinderCard<Content: View, Accessory: View>: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                accessory
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 18)
    }
}

extension FinderCard where Accessory == EmptyView {
    init(title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = EmptyView()
        self.content = content()
    }
}

/// 图标 + 标题 + 说明 + 右侧控件
struct SettingRow<Trailing: View>: View {
    let symbol: String
    let color: Color
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            SymbolBadge(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 2)
    }
}

/// 双击可编辑的名称。清空或改回默认值时恢复为默认（存 nil）
struct EditableTitle: View {
    @Binding var custom: String?
    let fallback: String
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing {
                TextField(fallback, text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, f in if !f { commit() } }
                    .onAppear { focused = true }
            } else {
                Text(custom ?? fallback)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        draft = custom ?? fallback
                        editing = true
                    }
                    .help("双击修改显示名称")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func commit() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        custom = t.isEmpty || t == fallback ? nil : t
        editing = false
    }
}

/// 卡片里的可拖动排序列表。List 放在 ScrollView 里需要固定高度
struct ReorderableList<Item: Identifiable, Row: View>: View {
    @Binding var items: [Item]
    var rowHeight: CGFloat = 40
    @ViewBuilder var row: (Binding<Item>) -> Row

    var body: some View {
        List {
            ForEach($items) { $item in
                row($item)
                    .frame(minHeight: rowHeight - 8)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 8))
            }
            .onMove { items.move(fromOffsets: $0, toOffset: $1) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .frame(height: CGFloat(items.count) * rowHeight + 4)
        .environment(\.defaultMinListRowHeight, rowHeight - 8)
    }
}

/// 文件、文件夹、App 的系统图标
struct FileIcon: View {
    let path: String
    var size: CGFloat = 22

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct FileTypeIcon: View {
    let fileExtension: String
    var size: CGFloat = 22

    var body: some View {
        let type = fileExtension.isEmpty ? UTType.data : (UTType(filenameExtension: fileExtension) ?? .data)
        Image(nsImage: NSWorkspace.shared.icon(for: type))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 打开“系统设置”的某个隐私面板
@MainActor
enum SystemSettingsLink {
    static func open(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor
enum FinderPanels {
    static func chooseFolders(prompt: String) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = true
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func chooseFiles(prompt: String, types: [UTType]? = nil, multiple: Bool = true) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = multiple
        if let types { panel.allowedContentTypes = types }
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func chooseApps() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = String(localized: "添加")
        return panel.runModal() == .OK ? panel.urls : []
    }
}

/// 对话框图标：圆角渐变底加白色符号，和设置页的图标风格一致，用来代替默认的 App 图标
@MainActor
enum AlertIcon {
    static func symbol(_ name: String, color: NSColor) -> NSImage {
        let side: CGFloat = 64
        return ImageRaster.make(size: NSSize(width: side, height: side)) { rect in
            let inset = rect.insetBy(dx: 4, dy: 4)
            let shape = NSBezierPath(roundedRect: inset, xRadius: 15, yRadius: 15)
            let top = color.blended(withFraction: 0.18, of: .white) ?? color
            let bottom = color.blended(withFraction: 0.12, of: .black) ?? color
            NSGradient(starting: top, ending: bottom)?.draw(in: shape, angle: -90)
            let config = NSImage.SymbolConfiguration(pointSize: 28, weight: .semibold)
                .applying(.init(paletteColors: [.white]))
            guard let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
            else { return }
            let g = glyph.size
            glyph.draw(in: NSRect(x: rect.midX - g.width / 2, y: rect.midY - g.height / 2, width: g.width, height: g.height))
        }
    }
}
