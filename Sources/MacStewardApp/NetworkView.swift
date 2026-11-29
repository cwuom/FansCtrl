import AppKit
import FanCore
import SwiftUI

/// 端口与服务：谁在监听哪个端口、哪些是能打开的 Web 服务、哪些对局域网开放。
struct NetworkView: View {
    let monitor: ResourceMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            NetworkSummaryRow(monitor: monitor)
            PortLookupCard(monitor: monitor)
            WebServicesCard(monitor: monitor)
            PortTableCard(monitor: monitor)
            Text("当前用户的进程可以查看命令行、工作目录并结束；系统和其他用户的进程只显示名称和 PID。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            if let m = monitor.message { NoticeRow(text: m, tint: .blue) }
        }
        .onAppear { monitor.begin(.network) }
        .onDisappear { monitor.end(.network) }
    }
}

// MARK: - 行数据

/// 端口表格的一行，把排序和显示需要的字段提前算好
struct PortRow: Identifiable {
    let port: ListeningPort
    let kind: ProcessKind
    let bundlePath: String?
    let web: WebServiceInfo?
    let detail: ProcessDetail?

    var id: String { port.id }
    var number: Int { Int(port.port) }
    var protoTitle: String { port.proto.title }
    var scopeRank: Int { port.scope.rawValue }
    var processName: String { port.processName }
    var pid: Int { Int(port.pid) }
    var kindTitle: String { kind.title }

    var service: String {
        if let web { return web.title ?? web.framework ?? (web.isHTTPS ? "HTTPS" : "HTTP") }
        return KnownPorts.name(for: port.port, proto: port.proto) ?? ""
    }

    var runningSeconds: Double {
        detail.map { max(Date().timeIntervalSince1970 - $0.startTime, 0) } ?? 0
    }

    /// 开发类服务运行超过一天，可能是忘了关的
    var isStale: Bool { kind.category == .development && runningSeconds > 86_400 }

    var searchText: String {
        [String(port.port), port.processName, kind.title, service, detail?.workingDirectory ?? "",
         port.addressText, web?.framework ?? ""].joined(separator: " ")
    }
}

extension ResourceMonitor {
    func rows(for ports: [ListeningPort]) -> [PortRow] {
        ports.map { p in
            let group = groupByPID[p.pid]
            let kind = group?.kind ?? ProcessClassifier.classify(ClassifierInput(
                name: p.processName, executableNames: [p.processName], executablePaths: [p.path ?? ""],
                isListening: true,
                protection: ProcessAnalyzer.protection(name: p.processName, path: p.path ?? "", isSelf: false)
            ))
            return PortRow(port: p, kind: kind, bundlePath: group?.bundlePath, web: webInfo(for: p),
                           detail: details[p.pid])
        }
    }
}

private func abbreviateHome(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
}

private func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

private extension BindScope {
    var tint: Color {
        switch self {
        case .loopback: return .green
        case .specific: return .blue
        case .allInterfaces: return .orange
        }
    }
}

// MARK: - 概况

private struct NetworkSummaryRow: View {
    let monitor: ResourceMonitor

    var body: some View {
        let rows = monitor.rows(for: monitor.ports)
        let tcp = rows.filter { $0.port.proto == .tcp }
        let web = rows.filter { $0.web != nil }
        let devWeb = web.filter { [.development, .service].contains($0.kind.category) }
        // 系统自带的共享服务（AirPlay、隔空投送等）本来就要对局域网开放，不算在内
        let exposed = tcp.filter { $0.port.scope != .loopback && $0.kind.category != .system }
        let stale = rows.filter(\.isStale)
        GlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                MetricTile(title: "监听端口", value: "\(tcp.count)",
                           detail: "另有 \(rows.count - tcp.count) 个 UDP", fraction: nil, tint: .blue,
                           symbol: "point.3.connected.trianglepath.dotted")
                MetricTile(title: "Web 服务", value: "\(web.count)",
                           detail: "其中开发与服务 \(devWeb.count) 个", fraction: nil, tint: .teal, symbol: "globe")
                MetricTile(title: "局域网可访问", value: "\(exposed.count)",
                           detail: "不含系统共享服务", fraction: nil,
                           tint: exposed.isEmpty ? .green : .orange, symbol: "wifi")
                MetricTile(title: "长时间运行", value: "\(stale.count)",
                           detail: "开发服务超过 1 天", fraction: nil,
                           tint: stale.isEmpty ? .mint : .orange, symbol: "hourglass")
            }
        }
    }
}

// MARK: - 端口查询

private struct PortLookupCard: View {
    let monitor: ResourceMonitor
    @State private var query = ""
    @State private var result: LookupResult?
    @State private var endTarget: EndRequest?

    private struct LookupResult: Equatable {
        let port: UInt16
        let tcp: PortAvailability
        let udp: PortAvailability
        let nextFree: UInt16?
    }

    private static let presets: [UInt16] = [3000, 5173, 8000, 8080, 8888]

    private var parsed: UInt16? {
        guard let v = Int(query.trimmingCharacters(in: .whitespaces)), (1...65_535).contains(v) else { return nil }
        return UInt16(v)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle("端口查询", symbol: "magnifyingglass")
            Text("输入端口号，查看是谁在占用；空闲时可以直接拿来用，被占用时给出附近的空闲端口。")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                TextField("端口号，例如 3000", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .onSubmit(lookup)
                Button("查询", action: lookup)
                    .glassButtonStyle(prominent: true)
                    .disabled(parsed == nil)
                Divider().frame(height: 16)
                ForEach(Self.presets, id: \.self) { p in
                    Button(String(p)) {
                        query = String(p)
                        lookup()
                    }
                    .buttonStyle(.plain)
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .accessibilityLabel("查询端口 \(String(p))")
                }
            }
            if !query.isEmpty, parsed == nil {
                Label("请输入 1–65535 之间的端口号", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let r = result { resultView(r) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glassCard()
        .modifier(EndProcessDialog(monitor: monitor, request: $endTarget))
    }

    private func lookup() {
        guard let p = parsed else { return }
        result = LookupResult(
            port: p,
            tcp: PortScanner.availability(of: p, proto: .tcp),
            udp: PortScanner.availability(of: p, proto: .udp),
            nextFree: PortScanner.nextFreePort(after: p)
        )
        monitor.refreshNetwork()
    }

    @ViewBuilder
    private func resultView(_ r: LookupResult) -> some View {
        let occupants = monitor.rows(for: monitor.ports.filter { $0.port == r.port })
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                availabilityTag("TCP", r.tcp)
                availabilityTag("UDP", r.udp)
                Spacer()
                if r.tcp == .inUse, let next = r.nextFree {
                    Text("附近的空闲端口：\(String(next))").font(.caption).foregroundStyle(.secondary)
                    Button("复制") { copyToPasteboard(String(next)) }
                        .controlSize(.small)
                }
            }
            if occupants.isEmpty {
                if r.tcp == .free && r.udp != .inUse {
                    Label("端口 \(String(r.port)) 空闲，可以直接使用", systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                } else if r.tcp == .inUse || r.udp == .inUse {
                    Label("端口已被占用，但列表里没有找到占用者：可能属于沙盒内的系统服务，或者刚刚启动，稍后刷新再看",
                          systemImage: "questionmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Label("无法判断端口状态", systemImage: "questionmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(occupants) { row in
                    OccupantRow(row: row, canEnd: monitor.canEnd(row.port)) {
                        endTarget = EndRequest(row: row, force: false)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.03)))
    }

    private func availabilityTag(_ proto: String, _ a: PortAvailability) -> some View {
        switch a {
        case .free: return TagLabel(text: String(localized: "\(proto) 空闲"), tint: .green)
        case .inUse: return TagLabel(text: String(localized: "\(proto) 已占用"), tint: .orange)
        case .unknown: return TagLabel(text: String(localized: "\(proto) 未知"), tint: .secondary)
        }
    }
}

private struct OccupantRow: View {
    let row: PortRow
    let canEnd: Bool
    let onEnd: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(path: row.bundlePath ?? row.port.path, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.processName).font(.callout.weight(.semibold))
                    Text("PID \(String(row.port.pid))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    TagLabel(text: row.port.proto.title, tint: .secondary)
                    TagLabel(text: row.port.scope.title, tint: row.port.scope.tint)
                    KindLabel(kind: row.kind).font(.caption)
                }
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let web = row.web {
                Button("打开") { NSWorkspace.shared.open(web.url) }
                    .controlSize(.small)
            }
            if canEnd {
                Button("结束", action: onEnd).controlSize(.small)
            }
        }
    }

    private var subtitle: String {
        var parts = [row.port.addressText]
        if let cwd = row.detail?.workingDirectory, cwd != "/" { parts.append(abbreviateHome(cwd)) }
        if let args = row.detail?.arguments, args.count > 1 { parts.append(ProcessInspector.displayCommand(args)) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Web 服务

private struct WebServicesCard: View {
    let monitor: ResourceMonitor
    @State private var endTarget: EndRequest?
    @State private var showAppServices = false

    var body: some View {
        let rows = monitor.rows(for: monitor.ports).filter { $0.web != nil }
        // 开发和服务类排前面；聊天、网盘等 App 自带的本地接口单独折叠
        let primary = rows.filter { ![.daily, .utility, .system].contains($0.kind.category) }
            .sorted { ($0.kind.category == .development ? 0 : 1, $0.number) < ($1.kind.category == .development ? 0 : 1, $1.number) }
        let embedded = rows.filter { [.daily, .utility, .system].contains($0.kind.category) }
        let probing = monitor.ports.filter { monitor.webState(for: $0) == .probing }.count

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                CardTitle("本机 Web 服务", symbol: "globe")
                if probing > 0 {
                    ProgressView().controlSize(.small)
                    Text("正在识别 \(probing) 个端口").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("自动识别", isOn: Binding(get: { monitor.autoProbe }, set: { monitor.autoProbe = $0 }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("向本机监听的 TCP 端口发送一次 GET / 请求，读取页面标题和服务器类型。数据库等已知非网页端口不会发送。")
                Button {
                    monitor.refreshNetwork()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .glassButtonStyle(prominent: false)
                .controlSize(.small)
            }

            if !monitor.autoProbe {
                Text("自动识别已关闭。开启后会向本机端口发送一次 GET / 请求来判断是不是网页服务。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if rows.isEmpty {
                Label(monitor.portsUpdatedAt == nil || probing > 0 ? "正在扫描…" : "没有发现本机 Web 服务",
                      systemImage: monitor.portsUpdatedAt == nil ? "hourglass" : "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                if primary.isEmpty {
                    Text("没有正在运行的开发服务").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(primary) { row in
                    WebServiceRow(row: row, canEnd: monitor.canEnd(row.port)) { force in
                        endTarget = EndRequest(row: row, force: force)
                    }
                }
                if !embedded.isEmpty {
                    DisclosureGroup(isExpanded: $showAppServices) {
                        VStack(spacing: 8) {
                            ForEach(embedded) { row in
                                WebServiceRow(row: row, canEnd: monitor.canEnd(row.port)) { force in
                                    endTarget = EndRequest(row: row, force: force)
                                }
                            }
                        }
                        .padding(.top, 6)
                    } label: {
                        Text("应用内置的本地服务（\(embedded.count)）")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glassCard()
        .modifier(EndProcessDialog(monitor: monitor, request: $endTarget))
    }
}

private struct WebServiceRow: View {
    let row: PortRow
    let canEnd: Bool
    let onEnd: (_ force: Bool) -> Void

    var body: some View {
        let web = row.web!
        HStack(alignment: .center, spacing: 12) {
            AppIcon(path: row.bundlePath ?? row.port.path, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(web.title ?? web.framework ?? row.processName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    if let f = web.framework, web.title != nil { TagLabel(text: f, tint: .blue) }
                    if !(200..<300).contains(web.statusCode) {
                        TagLabel(text: String(web.statusCode), tint: (300..<400).contains(web.statusCode) ? .secondary : .orange)
                    }
                    if web.isHTTPS { TagLabel(text: "HTTPS", tint: .green) }
                    TagLabel(text: row.port.scope.title, tint: row.port.scope.tint)
                        .help(row.port.scope.detail)
                    if row.isStale {
                        TagLabel(text: String(localized: "已运行 \(DurationText.short(row.runningSeconds))"), tint: .orange)
                    }
                }
                Link(destination: web.url) {
                    Text(web.url.absoluteString).font(.caption.monospaced())
                }
                .help("在浏览器中打开")
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.detail?.arguments.map(ProcessInspector.displayCommand) ?? row.processName)
            }
            Spacer(minLength: 8)
            Button("打开") { NSWorkspace.shared.open(web.url) }
                .glassButtonStyle(prominent: false)
                .controlSize(.small)
            Menu {
                PortActions(row: row, canEnd: canEnd, onEnd: onEnd)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("更多操作")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.03)))
    }

    private var subtitle: String {
        var parts = [row.processName, "PID \(row.port.pid)"]
        if let cwd = row.detail?.workingDirectory, cwd != "/" { parts.append(abbreviateHome(cwd)) }
        if row.detail != nil, !row.isStale {
            parts.append(String(localized: "已运行 \(DurationText.short(row.runningSeconds))"))
        }
        if let r = row.web?.redirect { parts.append(String(localized: "跳转到 \(r)")) }
        return parts.joined(separator: " · ")
    }
}

/// 端口相关的操作菜单，Web 服务行和表格右键共用
private struct PortActions: View {
    let row: PortRow
    let canEnd: Bool
    let onEnd: (_ force: Bool) -> Void

    var body: some View {
        if let web = row.web {
            Button("在浏览器中打开") { NSWorkspace.shared.open(web.url) }
            Button("复制链接") { copyToPasteboard(web.url.absoluteString) }
        }
        Button("复制地址") { copyToPasteboard("\(row.port.displayHost):\(row.port.port)") }
        Button("复制 PID") { copyToPasteboard(String(row.port.pid)) }
        if let args = row.detail?.arguments {
            Button("复制命令行") { copyToPasteboard(ProcessInspector.displayCommand(args)) }
        }
        if let cwd = row.detail?.workingDirectory, cwd != "/" {
            Button("打开工作目录") { NSWorkspace.shared.open(URL(fileURLWithPath: cwd)) }
        }
        if let path = row.bundlePath ?? row.port.path {
            Button("在访达中显示程序") { NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "") }
        }
        if canEnd {
            Divider()
            Button("结束进程…") { onEnd(false) }
            Button("强制结束…") { onEnd(true) }
        }
    }
}

// MARK: - 结束进程确认

struct EndRequest: Identifiable {
    let row: PortRow
    let force: Bool
    var id: String { row.id + (force ? "!" : "") }
}

private struct EndProcessDialog: ViewModifier {
    let monitor: ResourceMonitor
    @Binding var request: EndRequest?

    func body(content: Content) -> some View {
        let r = request
        content.confirmationDialog(
            r.map { $0.force ? String(localized: "强制结束“\($0.row.processName)”？")
                             : String(localized: "结束“\($0.row.processName)”？") } ?? "",
            isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } })
        ) {
            Button(r?.force == true ? String(localized: "强制结束") : String(localized: "结束"), role: .destructive) {
                if let r {
                    let ok = monitor.endProcess(of: r.row.port, force: r.force)
                    monitor.message = ok
                        ? String(localized: "已请求结束 \(r.row.processName)（PID \(String(r.row.port.pid))）")
                        : String(localized: "没有结束 \(r.row.processName)：进程已退出、已被替换，或无权结束")
                }
                request = nil
            }
        } message: {
            if let r {
                Text(message(for: r))
            }
        }
    }

    private func message(for r: EndRequest) -> String {
        var lines = [String(localized: "PID \(String(r.row.port.pid)) 正在监听 \(r.row.port.proto.title) \(String(r.row.port.port))。")]
        if let cwd = r.row.detail?.workingDirectory, cwd != "/" {
            lines.append(String(localized: "工作目录：\(abbreviateHome(cwd))"))
        }
        lines.append(r.force ? String(localized: "强制结束不会给进程保存数据的机会。")
                             : String(localized: "会先请求进程正常退出。"))
        return lines.joined(separator: "\n")
    }
}

// MARK: - 全部端口

private struct PortTableCard: View {
    enum ProtoFilter: String, CaseIterable, Identifiable {
        case tcp, udp, all
        var id: Self { self }
    }

    let monitor: ResourceMonitor
    @State private var proto: ProtoFilter = .tcp
    @State private var category: ProcessCategory?
    @State private var exposedOnly = false
    @State private var search = ""
    @State private var selection: PortRow.ID?
    @State private var sortOrder = [KeyPathComparator(\PortRow.number)]
    @State private var endTarget: EndRequest?

    private var allRows: [PortRow] { monitor.rows(for: monitor.ports) }

    private var rows: [PortRow] {
        allRows.filter { r in
            switch proto {
            case .tcp: if r.port.proto != .tcp { return false }
            case .udp: if r.port.proto != .udp { return false }
            case .all: break
            }
            if let category, r.kind.category != category { return false }
            if exposedOnly, r.port.scope == .loopback { return false }
            return search.isEmpty || r.searchText.localizedCaseInsensitiveContains(search)
        }
        .sorted(using: sortOrder)
    }

    var body: some View {
        let rows = rows
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                CardTitle("全部监听端口", symbol: "list.bullet.rectangle")
                if let t = monitor.portsUpdatedAt {
                    Text("\(rows.count) 项 · 更新于 \(t.formatted(date: .omitted, time: .standard))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                TextField("搜索端口、进程或目录", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }
            HStack(spacing: 12) {
                Picker("协议", selection: $proto) {
                    Text("TCP").tag(ProtoFilter.tcp)
                    Text("UDP").tag(ProtoFilter.udp)
                    Text("全部").tag(ProtoFilter.all)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
                Picker("分类", selection: $category) {
                    Text("全部分类").tag(ProcessCategory?.none)
                    ForEach(ProcessCategory.allCases) { c in
                        Label(c.title, systemImage: c.symbol).tag(ProcessCategory?.some(c))
                    }
                }
                .frame(width: 160)
                Toggle("仅看局域网可访问", isOn: $exposedOnly)
                    .toggleStyle(.checkbox)
                Spacer()
            }
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("端口", value: \.number) { r in
                    Text(String(r.port.port)).monospacedDigit().fontWeight(.medium)
                }
                .width(56)
                TableColumn("协议", value: \.protoTitle) { r in Text(r.protoTitle) }
                    .width(44)
                TableColumn("监听范围", value: \.scopeRank) { r in
                    Text(r.port.scope.title)
                        .foregroundStyle(r.port.scope.tint)
                        .help(r.port.addressText)
                }
                .width(72)
                TableColumn("进程", value: \.processName) { r in
                    HStack(spacing: 6) {
                        AppIcon(path: r.bundlePath ?? r.port.path, size: 16)
                        Text(r.processName).lineLimit(1)
                        if !r.port.isAccessible {
                            Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.tertiary)
                                .help("系统或其他用户的进程")
                        }
                    }
                }
                .width(min: 140, ideal: 180)
                TableColumn("PID", value: \.pid) { r in Text(String(r.pid)).monospacedDigit() }
                    .width(56)
                TableColumn("用途", value: \.kindTitle) { r in KindLabel(kind: r.kind) }
                    .width(min: 90, ideal: 110)
                TableColumn("服务", value: \.service) { r in
                    HStack(spacing: 4) {
                        if r.web != nil {
                            Image(systemName: "globe").foregroundStyle(.teal).font(.caption).accessibilityHidden(true)
                        }
                        Text(r.service).lineLimit(1).foregroundStyle(r.web != nil ? .primary : .secondary)
                    }
                    .help(r.detail?.workingDirectory.map(abbreviateHome) ?? "")
                }
                .width(min: 100, ideal: 160)
                TableColumn("已运行", value: \.runningSeconds) { r in
                    Text(r.detail == nil ? "—" : DurationText.short(r.runningSeconds))
                        .foregroundStyle(r.isStale ? Color.orange : Color.secondary)
                        .monospacedDigit()
                }
                .width(min: 70, ideal: 90)
            }
            .frame(height: 380)
            .contextMenu(forSelectionType: PortRow.ID.self) { ids in
                if let id = ids.first, let row = allRows.first(where: { $0.id == id }) {
                    PortActions(row: row, canEnd: monitor.canEnd(row.port)) { force in
                        endTarget = EndRequest(row: row, force: force)
                    }
                }
            } primaryAction: { ids in
                if let id = ids.first, let url = allRows.first(where: { $0.id == id })?.web?.url {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .padding(18)
        .glassCard()
        .modifier(EndProcessDialog(monitor: monitor, request: $endTarget))
    }
}
