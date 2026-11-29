import AppKit
import FanCore
import SwiftUI

enum ProjectLinks {
    static let repository = URL(string: "https://github.com/cwuom/MacSteward")!
    static let issues = repository.appending(path: "issues")
    static let releases = repository.appending(path: "releases")
    /// 页面上显示的短地址，去掉协议头
    static let displayRepository = "github.com/cwuom/MacSteward"
}

struct AboutView: View {
    @Environment(\.openURL) private var openURL

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            hero
            features
            safety
            footer
        }
    }

    private var hero: some View {
        HStack(alignment: .center, spacing: 22) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MacSteward").font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("按场景调节风扇，顺带照看内存、进程和本地服务。")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    VersionChip(title: "App", value: version)
                    VersionChip(title: "后台服务", value: BuildInfo.serviceVersion)
                }
                HStack(spacing: 8) {
                    Button { openURL(ProjectLinks.repository) } label: {
                        Label("在 GitHub 查看", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .glassButtonStyle(prominent: true)
                    Button { openURL(ProjectLinks.releases) } label: {
                        Label("更新日志", systemImage: "sparkles")
                    }
                    .glassButtonStyle(prominent: false)
                    Button { openURL(ProjectLinks.issues) } label: {
                        Label("反馈问题", systemImage: "exclamationmark.bubble")
                    }
                    .glassButtonStyle(prominent: false)
                }
                .controlSize(.large)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 24, tint: Color.teal.opacity(0.08))
    }

    private var features: some View {
        GlassGroup(spacing: 16) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16, alignment: .top)], spacing: 16) {
                FeatureCard(symbol: "fan", tint: .teal, title: "风扇",
                            detail: "七个档位按场景切换，智能档跟着负载、电源和热压力自动选。")
                FeatureCard(symbol: "memorychip", tint: .indigo, title: "资源",
                            detail: "找出长期占用、持续增长和退出后残留的进程，一键整理。")
                FeatureCard(symbol: "network", tint: .orange, title: "端口与服务",
                            detail: "列出正在监听的端口，识别本地网页服务和它所在的项目。")
            }
        }
    }

    private var safety: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle("安全设计", symbol: "lock.shield")
            VStack(alignment: .leading, spacing: 8) {
                Label("后台服务只接受档位切换命令，不开放任意硬件写入", systemImage: "checkmark.shield")
                Label("过热、传感器异常、睡眠与退出时自动交还系统控制", systemImage: "arrow.uturn.backward.circle")
                Label("系统默认档零后台开销，其余档位每 2 秒采样一次", systemImage: "leaf")
            }
            .font(.callout)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text("MIT 许可证")
            Text("·").accessibilityHidden(true)
            Text("© 2026 cwuom")
            Spacer()
            Link(ProjectLinks.displayRepository, destination: ProjectLinks.repository)
                .help(ProjectLinks.repository.absoluteString)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
}

private struct VersionChip: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit().textSelection(.enabled)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .glassCapsule()
    }
}

private struct FeatureCard: View {
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .glassCard()
    }
}
