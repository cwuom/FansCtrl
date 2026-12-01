import AppKit
import FinderKit
import FinderTools
import SwiftUI

// MARK: - 文件信息

struct FileInfoView: View {
    let url: URL
    @State private var info: FileInfoSummary?
    @State private var totals: (size: Int64, allocated: Int64, files: Int)?
    @State private var hashes: FileHashes?
    @State private var hashing = false
    @State private var hashError: String?

    /// 超过这个大小不自动算校验值，避免打开窗口就占满磁盘读写
    private static let autoHashLimit: Int64 = 512 << 20

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let info {
                    InfoSection(title: "基本信息") {
                        InfoRow("种类", info.kind)
                        InfoRow("位置", url.deletingLastPathComponent().path, mono: true)
                        if let target = info.symlinkTarget { InfoRow("指向", target, mono: true) }
                        sizeRows(info)
                        if let px = info.pixelSize { InfoRow("尺寸", px) }
                        if let uti = info.typeIdentifier { InfoRow("类型标识", uti, mono: true) }
                    }
                    InfoSection(title: "日期") {
                        InfoRow("创建", info.created.map(Self.date) ?? "-")
                        InfoRow("修改", info.modified.map(Self.date) ?? "-")
                        InfoRow("访问", info.accessed.map(Self.date) ?? "-")
                    }
                    InfoSection(title: "权限") {
                        InfoRow("所有者", "\(info.owner) : \(info.group)")
                        InfoRow("权限", info.permissions, mono: true)
                        InfoRow("锁定", info.isLocked ? String(localized: "是") : String(localized: "否"))
                        InfoRow("隐藏", info.isHidden ? String(localized: "是") : String(localized: "否"))
                    }
                    if !info.isDirectory { hashSection(info) }
                }
            }
            .padding(20)
        }
        .frame(minWidth: 420, minHeight: 400)
        .task { await load() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(info?.name ?? url.lastPathComponent).font(.title3.weight(.semibold)).textSelection(.enabled)
                Text(info?.kind ?? "").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Label("在访达中显示", systemImage: "magnifyingglass")
            }
            .glassButtonStyle(prominent: false)
        }
    }

    @ViewBuilder
    private func sizeRows(_ info: FileInfoSummary) -> some View {
        if info.isDirectory {
            if let t = totals {
                InfoRow("大小", String(localized: "\(FileSize.string(t.size))（\(t.size.formatted()) 字节）"))
                InfoRow("占用", FileSize.string(t.allocated))
                InfoRow("包含", String(localized: "\(t.files) 个文件"))
            } else {
                InfoRow("大小", String(localized: "正在计算…"))
            }
        } else if let size = info.size {
            InfoRow("大小", String(localized: "\(FileSize.string(size))（\(size.formatted()) 字节）"))
            if let a = info.allocatedSize { InfoRow("占用", FileSize.string(a)) }
        }
    }

    @ViewBuilder
    private func hashSection(_ info: FileInfoSummary) -> some View {
        InfoSection(title: "校验值") {
            if let h = hashes {
                InfoRow("MD5", h.md5, mono: true)
                InfoRow("SHA-1", h.sha1, mono: true)
                InfoRow("SHA-256", h.sha256, mono: true)
            } else if hashing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在计算…").foregroundStyle(.secondary)
                }
            } else if let hashError {
                Text(hashError).foregroundStyle(.orange)
            } else {
                Button("计算 MD5 / SHA-1 / SHA-256") { Task { await computeHashes() } }
            }
        }
    }

    private func load() async {
        let summary = FileInfoReader.read(url)
        info = summary
        if summary.isDirectory {
            let u = url
            totals = await Task.detached { await FileInfoReader.folderTotals(u) }.value
        } else if (summary.size ?? 0) <= Self.autoHashLimit {
            await computeHashes()
        }
    }

    private func computeHashes() async {
        hashing = true
        defer { hashing = false }
        let u = url
        do {
            hashes = try await Task.detached { try await FileInfoReader.hashes(u) }.value
        } catch {
            hashError = error.localizedDescription
        }
    }

    static func date(_ d: Date) -> String { d.formatted(date: .long, time: .standard) }
}

private struct InfoSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            VStack(alignment: .leading, spacing: 7) { content }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 14)
        }
    }
}

private struct InfoRow: View {
    let label: LocalizedStringKey
    let value: String
    var mono = false

    init(_ label: LocalizedStringKey, _ value: String, mono: Bool = false) {
        self.label = label
        self.value = value
        self.mono = mono
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
            Text(value)
                .font(mono ? .system(.callout, design: .monospaced) : .callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 多选时的文件信息

/// 多个项目的汇总：总大小、数量和类型分布，下面列出每一项，双击打开单项详情
struct MultiFileInfoView: View {
    let urls: [URL]
    @State private var rows: [Row] = []
    @State private var done = 0

    struct Row: Identifiable {
        let url: URL
        let kind: String
        let isDirectory: Bool
        var size: Int64?
        var allocated: Int64?
        var files: Int?
        var id: String { url.path }
    }

    private var totalSize: Int64 { rows.reduce(0) { $0 + ($1.size ?? 0) } }
    private var totalAllocated: Int64 { rows.reduce(0) { $0 + ($1.allocated ?? 0) } }
    private var finished: Bool { done >= urls.count }
    private var folderCount: Int { rows.filter(\.isDirectory).count }
    private var fileCount: Int { rows.count - folderCount }
    /// 子文件夹里的文件也算上
    private var nestedFiles: Int { rows.reduce(0) { $0 + ($1.files ?? 1) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            List(rows) { row in
                HStack(spacing: 10) {
                    FileIcon(path: row.url.path, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(row.kind).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let size = row.size {
                        Text(FileSize.string(size)).monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { openDetail(row.url) }
                .contextMenu {
                    Button("显示简介") { openDetail(row.url) }
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([row.url]) }
                }
                .help("双击查看详细信息")
            }
            .listStyle(.inset)
        }
        .frame(minWidth: 460, minHeight: 420)
        .task { await load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    // 最多叠三个图标，示意多选
                    ForEach(Array(urls.prefix(3).enumerated().reversed()), id: \.offset) { i, url in
                        FileIcon(path: url.path, size: 52)
                            .rotationEffect(.degrees(Double(i) * -7))
                            .offset(x: CGFloat(i) * -6, y: CGFloat(i) * 2)
                    }
                }
                .frame(width: 70, height: 64)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(urls.count) 个项目").font(.title3.weight(.semibold))
                    Text(summaryLine).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                } label: { Label("在访达中显示", systemImage: "magnifyingglass") }
                    .glassButtonStyle(prominent: false)
            }
            HStack(spacing: 10) {
                stat("总大小", finished ? FileSize.string(totalSize) : String(localized: "正在计算…"))
                stat("占用空间", finished ? FileSize.string(totalAllocated) : "—")
                stat("包含文件", finished ? nestedFiles.formatted() : "—")
            }
            if let parent = commonParent {
                Label(parent, systemImage: "folder").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 36)
        .padding(.bottom, 14)
    }

    private func stat(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.body, design: .rounded).weight(.semibold)).monospacedDigit()
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .glassCard(cornerRadius: 12)
    }

    /// “3 个文件、2 个文件夹 · 4 种类型”
    private var summaryLine: String {
        var parts: [String] = []
        if fileCount > 0 { parts.append(String(localized: "\(fileCount) 个文件")) }
        if folderCount > 0 { parts.append(String(localized: "\(folderCount) 个文件夹")) }
        let kinds = Set(rows.map(\.kind)).count
        let base = parts.localizedList
        return kinds > 1 ? String(localized: "\(base) · \(kinds) 种类型") : base
    }

    private var commonParent: String? {
        let parents = Set(urls.map { $0.deletingLastPathComponent().path })
        return parents.count == 1 ? parents.first : nil
    }

    private func load() async {
        rows = urls.map { url in
            let info = FileInfoReader.read(url)
            return Row(url: url, kind: info.kind, isDirectory: info.isDirectory && !info.isPackage,
                       size: info.isDirectory ? nil : info.size, allocated: info.isDirectory ? nil : info.allocatedSize,
                       files: info.isDirectory ? nil : 1)
        }
        done = rows.filter { $0.size != nil }.count
        // 文件夹逐个后台统计，统计完一个就更新一行
        for i in rows.indices where rows[i].size == nil {
            let url = rows[i].url
            let t = await Task.detached { await FileInfoReader.folderTotals(url) }.value
            rows[i].size = t.size
            rows[i].allocated = t.allocated
            rows[i].files = t.files
            done += 1
        }
    }

    private func openDetail(_ url: URL) {
        AuxWindows.present(FileInfoView(url: url), title: url.lastPathComponent, size: NSSize(width: 460, height: 560))
    }
}

// MARK: - 磁盘占用

struct DiskUsageView: View {
    let root: URL
    @State private var path: [URL] = []
    @State private var items: [DiskItem] = []
    @State private var scanned = 0
    @State private var scanning = false
    @State private var cache: [String: [DiskItem]] = [:]
    @State private var selection: DiskItem.ID?

    private var current: URL { path.last ?? root }
    private var total: Int64 { items.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if scanning && items.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("已检查 \(scanned) 个文件…").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                ContentUnavailableView("文件夹是空的", systemImage: "folder")
            } else {
                List(items, selection: $selection) { item in
                    DiskRow(item: item, total: max(total, 1))
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { open(item) }
                        .contextMenu {
                            if item.isDirectory { Button("打开") { open(item) } }
                            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                            Divider()
                            Button("移到废纸篓", role: .destructive) { trash(item) }
                        }
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 520, minHeight: 420)
        .task(id: current) { await scan() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { path.removeLast() } label: { Image(systemName: "chevron.left") }
                .disabled(path.isEmpty)
                .help("返回上一层")
                .accessibilityLabel("返回上一层")
            Image(nsImage: NSWorkspace.shared.icon(forFile: current.path)).resizable().frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(FileManager.default.displayName(atPath: current.path)).font(.headline)
                Text(current.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if scanning { ProgressView().controlSize(.small) }
            VStack(alignment: .trailing, spacing: 1) {
                Text(FileSize.string(total)).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                Text("\(items.count) 个项目").font(.caption).foregroundStyle(.secondary)
            }
            Button {
                cache[current.path] = nil
                Task { await scan() }
            } label: { Image(systemName: "arrow.clockwise") }
                .help("重新扫描")
                .accessibilityLabel("重新扫描")
                .disabled(scanning)
        }
        .padding(.horizontal, 16)
        .padding(.top, 34)
        .padding(.bottom, 12)
    }

    private func open(_ item: DiskItem) {
        guard item.isDirectory else {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
            return
        }
        path.append(item.url)
    }

    private func trash(_ item: DiskItem) {
        do {
            try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
            items.removeAll { $0.id == item.id }
            cache[current.path] = items
        } catch {
            FinderHUD.show(.failure, error.localizedDescription)
        }
    }

    private func scan() async {
        if let hit = cache[current.path] {
            items = hit
            return
        }
        items = []
        scanned = 0
        scanning = true
        let folder = current
        let result = await DiskScanner.scan(folder) { n in Task { @MainActor in scanned = n } }
        guard !Task.isCancelled, folder == current else { return }
        items = result
        cache[folder.path] = result
        scanning = false
    }
}

private struct DiskRow: View {
    let item: DiskItem
    let total: Int64

    var body: some View {
        let fraction = Double(item.size) / Double(total)
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path)).resizable().frame(width: 22, height: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(FileSize.string(item.size)).monospacedDigit().foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(barColor(fraction).gradient).frame(width: max(geo.size.width * fraction, 2))
                    }
                }
                .frame(height: 5)
            }
            Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue("\(FileSize.string(item.size))，\(fraction.formatted(.percent.precision(.fractionLength(0))))")
    }

    private func barColor(_ f: Double) -> Color {
        f > 0.4 ? .orange : f > 0.15 ? .blue : .teal
    }
}

// MARK: - 贴图

/// 把图片钉在屏幕上：始终置顶，可拖动、滚轮缩放，双击或按 Esc 关闭
@MainActor
enum PinnedImageWindow {
    private static var windows: [NSPanel] = []

    static func show(_ url: URL) throws {
        guard let image = NSImage(contentsOf: url) else {
            throw ActionError.message(String(localized: "无法读取图片：\(url.lastPathComponent)"))
        }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        // 初始最多占屏幕的一半，保持比例
        var size = image.size
        let scale = min(1, visible.width * 0.5 / max(size.width, 1), visible.height * 0.5 / max(size.height, 1))
        size = NSSize(width: max(size.width * scale, 80), height: max(size.height * scale, 80))
        let panel = PinPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel, .resizable],
                             backing: .buffered, defer: false)
        panel.aspectRatio = size
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = PinImageView(frame: NSRect(origin: .zero, size: size))
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        view.wantsLayer = true
        view.layer?.cornerRadius = 10
        view.layer?.masksToBounds = true
        view.onClose = { [weak panel] in
            guard let panel else { return }
            panel.orderOut(nil)
            windows.removeAll { $0 === panel }
        }
        panel.contentView = view
        panel.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x - size.width / 2, y: NSEvent.mouseLocation.y - size.height / 2))
        panel.orderFrontRegardless()
        panel.makeKey()
        windows.append(panel)
    }
}

private final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class PinImageView: NSImageView {
    var onClose: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onClose?(); return }
        window?.performDrag(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onClose?() } else { super.keyDown(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let window else { return }
        let factor = 1 + event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.004 : 0.04)
        var frame = window.frame
        let w = min(max(frame.width * factor, 60), 4000), h = w * frame.height / max(frame.width, 1)
        // 以鼠标位置为中心缩放
        let mouse = NSEvent.mouseLocation
        frame.origin.x = mouse.x - (mouse.x - frame.minX) * w / frame.width
        frame.origin.y = mouse.y - (mouse.y - frame.minY) * h / frame.height
        frame.size = NSSize(width: w, height: h)
        window.setFrame(frame, display: true)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "拷贝图片"), action: #selector(copyImage), keyEquivalent: "").target = self
        let opacity = NSMenuItem(title: String(localized: "不透明度"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for v in [100, 80, 60, 40] {
            let item = NSMenuItem(title: "\(v)%", action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.tag = v
            item.target = self
            item.state = Int(((window?.alphaValue ?? 1) * 100).rounded()) == v ? .on : .off
            sub.addItem(item)
        }
        opacity.submenu = sub
        menu.addItem(opacity)
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "关闭"), action: #selector(closePin), keyEquivalent: "").target = self
        return menu
    }

    @objc private func copyImage() {
        guard let image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    @objc private func setOpacity(_ sender: NSMenuItem) { window?.alphaValue = CGFloat(sender.tag) / 100 }
    @objc private func closePin() { onClose?() }
}

/// 和访达一致的文件大小写法（十进制单位，小文件显示到 KB）
enum FileSize {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
