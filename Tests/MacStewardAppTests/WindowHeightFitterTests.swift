import AppKit
import Testing
@testable import MacStewardApp

@MainActor
@Suite struct WindowHeightFitterTests {
    private func makeWindow(height: CGFloat) -> (NSWindow, WindowHeightFitter) {
        let window = NSWindow(
            contentRect: NSRect(x: 200, y: 200, width: 360, height: height),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let fitter = WindowHeightFitter()
        window.contentView?.addSubview(fitter)
        return (window, fitter)
    }

    /// 测试本身跑在主队列的任务里，嵌套 RunLoop 不会执行后续主队列任务，只能挂起让出主线程
    private func drainMainQueue() async throws {
        try await Task.sleep(for: .milliseconds(50))
    }

    @Test func shrinksToTargetKeepingTopEdge() async throws {
        let (window, fitter) = makeWindow(height: 616)
        let top = window.frame.maxY
        fitter.targetHeight = 550
        try await drainMainQueue()
        #expect(window.frame.height == 550)
        #expect(window.frame.maxY == top)
    }

    /// 回归：面板重新弹出时窗口被恢复成旧的较大尺寸，而内容高度没变，之前不会再贴合
    @Test func refitsWhenWindowIsResizedFromOutside() async throws {
        let (window, fitter) = makeWindow(height: 550)
        fitter.targetHeight = 550
        try await drainMainQueue()
        let top = window.frame.maxY

        var stale = window.frame
        stale.size.height = 616
        stale.origin.y = top - 616
        window.setFrame(stale, display: false)
        try await drainMainQueue()

        #expect(window.frame.height == 550)
        #expect(window.frame.maxY == top)
    }

    /// 模拟 MenuBarExtra：窗口每被改小一次就立刻改回 616，最多改 limit 次
    private func overrideShrinks(of window: NSWindow, limit: Int, counter: @escaping @MainActor (Int) -> Void) -> NSObjectProtocol {
        var overrides = 0
        return NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                guard window.frame.height < 616, overrides < limit else { return }
                overrides += 1
                counter(overrides)
                var f = window.frame
                f.origin.y -= 616 - f.height
                f.size.height = 616
                window.setFrame(f, display: false)
            }
        }
    }

    private func enlarge(_ window: NSWindow) {
        var f = window.frame
        f.origin.y -= 616 - f.height
        f.size.height = 616
        window.setFrame(f, display: false)
    }

    /// 回归：面板弹出时被连续改回超过纠正上限，之前会永久放弃，留白一直存在
    @Test func winsAfterShortFightEndsInsteadOfGivingUp() async throws {
        let (window, fitter) = makeWindow(height: 550)
        fitter.targetHeight = 550
        try await drainMainQueue()
        let top = window.frame.maxY

        let token = overrideShrinks(of: window, limit: 6) { _ in }
        defer { NotificationCenter.default.removeObserver(token) }
        enlarge(window)
        for _ in 0..<12 { try await drainMainQueue() }

        #expect(window.frame.height == 550)
        #expect(window.frame.maxY == top)
    }

    /// 回归：持续对抗耗尽重试后，窗口再次显示时要重新贴合
    @Test func refitsOnReshowAfterGivingUp() async throws {
        let (window, fitter) = makeWindow(height: 550)
        fitter.targetHeight = 550
        try await drainMainQueue()

        let token = overrideShrinks(of: window, limit: 1_000) { _ in }
        enlarge(window)
        for _ in 0..<30 { try await drainMainQueue() }
        NotificationCenter.default.removeObserver(token)
        #expect(window.frame.height == 616, "对抗期间放弃，保持外部设置的尺寸")

        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        try await drainMainQueue()
        #expect(window.frame.height == 550)
    }

    @Test func stopsFightingAfterRepeatedOverrides() async throws {
        let (window, fitter) = makeWindow(height: 550)
        fitter.targetHeight = 550
        try await drainMainQueue()

        // 外部每次都把窗口改回大尺寸：每轮纠正次数有上限、重试轮数也有上限，不会无限来回
        var overrides = 0
        let token = overrideShrinks(of: window, limit: 1_000) { overrides = $0 }
        defer { NotificationCenter.default.removeObserver(token) }
        enlarge(window)
        for _ in 0..<30 { try await drainMainQueue() }
        let settled = overrides
        #expect(settled <= 4 * 4, "首轮加 3 次重试，每轮最多纠正 4 次")

        for _ in 0..<10 { try await drainMainQueue() }
        #expect(overrides == settled, "重试用完后不再继续纠正")
    }
}
