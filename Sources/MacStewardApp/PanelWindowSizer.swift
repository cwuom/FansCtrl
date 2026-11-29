import AppKit
import SwiftUI

/// 把所在窗口的高度贴合到 `targetHeight`，顶边保持不动。
///
/// MenuBarExtra 的窗口只会随内容变高、不会随内容变矮，而且面板重新弹出时会被恢复成之前记住的较大尺寸，
/// 多出的高度被平均分到上下形成留白。后一种情况内容高度没变，只在内容高度变化时贴合是不够的，
/// 所以窗口每次被外部改尺寸或重新显示时也要再贴合一次。
final class WindowHeightFitter: NSView {
    var targetHeight: CGFloat = 0 {
        didSet {
            guard targetHeight != oldValue else { return }
            startEpisode()
        }
    }

    /// 一轮里和 SwiftUI 来回抢尺寸时最多连续纠正几次，避免死循环
    private static let maxCorrections = 4
    /// 一轮纠正被反复改回后，隔一段时间再开新一轮：面板弹出时 MenuBarExtra 会连续恢复几次旧尺寸，
    /// 等它恢复完再贴合才能生效。重试次数有限，持续对抗时最终会停手。
    private static let retryDelays: [TimeInterval] = [0.1, 0.3, 0.8]
    private var corrections = 0
    private var retries = 0
    private var retryPending = false
    /// 新一轮开始时递增，让上一轮排队中的重试失效
    private var episode = 0
    private var fitScheduled = false
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let window else { return }
        // 尺寸被改动属于当前这一轮；窗口重新显示或成为焦点是新一轮，之前放弃过也要重新贴合
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleFit() }
        })
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.startEpisode() }
            })
        }
        startEpisode()
    }

    private func startEpisode() {
        episode += 1
        corrections = 0
        retries = 0
        retryPending = false
        scheduleFit()
    }

    private func scheduleFit() {
        guard !fitScheduled else { return }
        fitScheduled = true
        // 等 SwiftUI 完成本轮布局和它自己的窗口调整之后再贴合，否则会被它覆盖
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            fitScheduled = false
            fit()
        }
    }

    private func scheduleRetry() {
        guard !retryPending, retries < Self.retryDelays.count else { return }
        retryPending = true
        let current = episode
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelays[retries]) { [weak self] in
            guard let self, episode == current, retryPending else { return }
            retryPending = false
            retries += 1
            corrections = 0
            fit()
        }
    }

    private func fit() {
        guard targetHeight > 0, let window else { return }
        var frame = window.frame
        let delta = targetHeight - window.contentRect(forFrameRect: frame).height
        guard abs(delta) > 0.5 else {
            corrections = 0
            return
        }
        guard corrections < Self.maxCorrections else {
            scheduleRetry()
            return
        }
        corrections += 1
        frame.size.height += delta
        frame.origin.y -= delta
        window.setFrame(frame, display: true, animate: false)
    }
}

private struct PanelWindowSizer: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> WindowHeightFitter { WindowHeightFitter() }

    func updateNSView(_ view: WindowHeightFitter, context: Context) {
        view.targetHeight = height
    }
}

extension View {
    /// 让所在窗口的高度始终等于该视图的理想高度
    func sizesWindowToContent() -> some View {
        modifier(SizesWindowToContent())
    }
}

private struct SizesWindowToContent: ViewModifier {
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // 让视图报告自身理想高度，而不是被窗口撑满
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .background(PanelWindowSizer(height: height))
    }
}
