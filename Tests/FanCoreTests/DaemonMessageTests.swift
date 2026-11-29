import Foundation
import Testing
@testable import FanCore

/// 用仓库里的 en.lproj 组一个临时 bundle，确认后台服务发来的中文原文能换成英文。
@Suite(.timeLimit(.minutes(1))) struct DaemonMessageTests {
    static let english: Bundle = {
        let repo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = FileManager.default.temporaryDirectory.appending(path: "macsteward-l10n-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(at: repo.appending(path: "Support/en.lproj"), to: dir.appending(path: "en.lproj"))
        return Bundle(url: dir)!
    }()

    @Test(arguments: [
        ("中等负载", "Moderate load"),
        ("静音优先 · 负载较高", "Quiet first · high load"),
        ("系统热压力较高", "Thermal pressure: Serious"),
        ("强力压制冷却中，12 秒后可再次开启", "Suppress is cooling down. Try again in 12 s."),
        ("强力压制已提前结束：紧急降温：满速", "Suppress ended early: Emergency: full speed"),
        ("连续 3 次控制失败，已停止接管：风扇模式被系统改回自动",
         "Stopped after 3 failed attempts: macOS switched the fans back to automatic"),
        ("SMC 调用失败 F0Tg: 0x84", "SMC call failed for F0Tg: 0x84"),
        ("未检测到风扇（无风扇机型无需控制）", "No fans found (fanless Macs don’t need control)"),
    ])
    func translatesDaemonText(raw: String, expected: String) {
        #expect(DaemonMessage.localized(raw, bundle: Self.english) == expected)
    }

    @Test func passesThroughUnknownText() {
        #expect(DaemonMessage.localized("something new", bundle: Self.english) == "something new")
        #expect(DaemonMessage.localized("", bundle: Self.english) == "")
    }

    /// 测试进程没有译文表，displayName 返回的就是中文 key；每个 key 都要有英文
    @Test func everyStateAndProfileHasEnglish() {
        let keys = FanProfile.allCases.flatMap { [$0.displayName, $0.summary] }
            + [ControlState.system, .manual, .capped, .suppressed, .released, .emergency, .sensorFault, .paused, .unsupported]
                .map(\.displayName)
            + [ThermalLevel.nominal, .fair, .serious, .critical].map(\.displayName)
        for key in keys {
            #expect(Self.english.localizedString(forKey: key, value: nil, table: nil) != key, "缺少译文：\(key)")
        }
    }
}
