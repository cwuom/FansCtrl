import AppKit
import SwiftUI

/// 屏幕下方居中的轻提示，样式接近系统的音量/亮度提示。不抢焦点、不挡鼠标，几秒后自动消失。
@MainActor
enum FinderHUD {
    enum Style {
        case success, failure, info, progress

        var symbol: String {
            switch self {
            case .success: return "checkmark.circle.fill"
            case .failure: return "exclamationmark.triangle.fill"
            case .info: return "info.circle.fill"
            case .progress: return "hourglass"
            }
        }

        var tint: Color {
            switch self {
            case .success: return .green
            case .failure: return .orange
            case .info: return .accentColor
            case .progress: return .secondary
            }
        }
    }

    @Observable
    final class Model {
        var style: Style = .info
        var text = ""
        var symbol: String?
        var progress: Double?
    }

    private static var panel: NSPanel?
    private static let model = Model()
    private static var hideTask: Task<Void, Never>?

    /// symbol 不传时用样式自带的图标
    static func show(_ style: Style, _ text: String, symbol: String? = nil, progress: Double? = nil) {
        model.style = style
        model.text = text
        model.symbol = symbol
        model.progress = progress
        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
        }
        hideTask?.cancel()
        guard style != .progress else { return }
        let delay: Double = style == .failure ? 4 : 1.8
        hideTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            hide()
        }
    }

    static func update(progress: Double) {
        model.progress = progress
    }

    static func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 }) {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 64),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: HUDView(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        return panel
    }

    private static func position(_ panel: NSPanel) {
        guard let host = panel.contentView else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        // 显示在鼠标所在的屏幕
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.minY + 90, width: size.width, height: size.height),
                       display: true)
    }
}

private struct HUDView: View {
    let model: FinderHUD.Model

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if model.style == .progress, model.progress == nil {
                    ProgressView().controlSize(.small)
                } else {
                    // 单色：分层渲染会把“文档叠文档”这类符号画成两种深浅，像重影
                    Image(systemName: model.symbol ?? model.style.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(model.style == .failure ? Color.orange : Color.primary)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 24)
            VStack(alignment: .leading, spacing: 6) {
                Text(model.text)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let p = model.progress {
                    ProgressView(value: p).progressViewStyle(.linear).frame(width: 220)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(minWidth: 200, maxWidth: 420, alignment: .leading)
        .glassCard(cornerRadius: 22)
        .padding(12)
        .animation(.smooth(duration: 0.2), value: model.text)
        .accessibilityElement(children: .combine)
    }
}

/// 独立的小窗口（文件信息、磁盘分析），每个窗口关闭后自动释放。
@MainActor
enum AuxWindows {
    private static var controllers: [NSWindowController] = []

    static func present<V: View>(_ view: V, title: String, size: NSSize, resizable: Bool = true) {
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = title
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if resizable { style.insert(.resizable) }
        window.styleMask = style
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.setContentSize(size)
        window.center()
        // 多个窗口错开显示，不完全重叠
        if let last = controllers.last?.window {
            window.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 28, y: last.frame.maxY - 28))
        }
        let controller = NSWindowController(window: window)
        controllers.append(controller)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { controllers.removeAll { $0 === controller } }
        }
        NSApp.activate()
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }
}
