import FanCore
import SwiftUI

extension ProcessCategory {
    var tint: Color {
        switch self {
        case .development: return .blue
        case .service: return .purple
        case .daily: return .green
        case .utility: return .teal
        case .system: return .gray
        case .other: return .brown
        }
    }
}

extension ProcessGroup {
    /// 表格排序用：运行越久值越大，未知为 0
    var runningSeconds: Double {
        startedAt.map { max(Date().timeIntervalSince1970 - $0, 0) } ?? 0
    }

    var kindTitle: String { kind.title }
}

/// 进程运行时长的简短写法
@MainActor
enum DurationText {
    static func short(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return String(localized: "不到 1 分钟") }
        if seconds < 3600 { return String(localized: "\(Int(seconds / 60)) 分钟") }
        return ResourceMetricsRow.uptimeText(seconds)
    }
}

/// 小号彩色胶囊标签
struct TagLabel: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.15)))
            .foregroundStyle(tint)
    }
}

/// 带分类颜色圆点的用途名称
struct KindLabel: View {
    let kind: ProcessKind

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(kind.category.tint).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(kind.title).lineLimit(1)
        }
        .help(kind.category.title)
    }
}

/// 按分类汇总内存占用的条形图，图例同时是筛选按钮
struct CategoryFilterBar: View {
    let groups: [ProcessGroup]
    @Binding var selection: ProcessCategory?

    private struct Stat: Identifiable {
        let category: ProcessCategory
        let count: Int
        let memory: UInt64
        let cpu: Double
        var id: ProcessCategory { category }
    }

    private var stats: [Stat] {
        ProcessCategory.allCases.compactMap { c in
            let items = groups.filter { $0.category == c }
            guard !items.isEmpty else { return nil }
            return Stat(category: c, count: items.count, memory: items.reduce(0) { $0 + $1.footprint },
                        cpu: items.reduce(0) { $0 + $1.cpuPercent })
        }
    }

    var body: some View {
        let stats = stats
        let total = max(stats.reduce(UInt64(0)) { $0 + $1.memory }, 1)
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(stats) { s in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(s.category.tint.opacity(selection == nil || selection == s.category ? 0.85 : 0.25))
                            .frame(width: max(geo.size.width * Double(s.memory) / Double(total) - 2, 3))
                    }
                }
            }
            .frame(height: 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("各分类内存占比")
            .accessibilityValue(stats.map { "\($0.category.title) \(ByteFormat.string($0.memory))" }.localizedList)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 6)], alignment: .leading, spacing: 6) {
                chip(title: String(localized: "全部"), tint: .primary, count: groups.count,
                     detail: nil, value: nil)
                ForEach(stats) { s in
                    chip(title: s.category.title, tint: s.category.tint, count: s.count,
                         detail: "\(ByteFormat.string(s.memory)) · \(Int(s.cpu.rounded()))% CPU", value: s.category)
                }
            }
        }
    }

    private func chip(title: String, tint: Color, count: Int, detail: String?, value: ProcessCategory?) -> some View {
        let on = selection == value
        return Button {
            selection = value
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Circle().fill(tint).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(title).font(.caption.weight(.semibold))
                    Text("\(count)").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
                if let detail {
                    Text(detail).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(on ? tint.opacity(0.16) : Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(on ? tint.opacity(0.5) : .clear, lineWidth: 1))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
