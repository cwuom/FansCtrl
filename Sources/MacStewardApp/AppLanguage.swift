import AppKit
import Foundation

/// App 界面语言
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    var id: Self { self }

    var title: String {
        switch self {
        case .system: return String(localized: "跟随系统")
        // 语言名用它自己的写法，在任何界面语言下都一样，方便看不懂当前语言的人找到
        case .english: return "English"
        case .simplifiedChinese: return "简体中文" // l10n-ignore
        }
    }
}

/// 读写 App 域里的 AppleLanguages。
///
/// 这和“系统设置 → 通用 → 语言与地区 → 应用程序”写的是同一个偏好，两边设置互相同步。
/// macOS 只在启动时决定 App 用哪种本地化，切换后要重新打开才生效。
struct LanguagePreference {
    static let key = "AppleLanguages"

    let defaults: UserDefaults
    /// App 自己的偏好域名，用来区分“App 单独设置”和“继承系统”
    let domain: String
    /// App 包里实际带的本地化
    var available: [String] = ["en", "zh-Hans"]

    static var standard: LanguagePreference {
        LanguagePreference(defaults: .standard, domain: Bundle.main.bundleIdentifier ?? "com.macsteward.app",
                           available: Bundle.main.localizations.filter { $0 != "Base" })
    }

    /// 只看 App 域：`defaults.array(forKey:)` 会读到全局语言列表，分不清是不是“跟随系统”
    var selected: AppLanguage {
        guard let list = defaults.persistentDomain(forName: domain)?[Self.key] as? [String],
              let first = list.first else { return .system }
        return Self.match(first)
    }

    func select(_ language: AppLanguage) {
        if language == .system {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set([language.rawValue], forKey: Self.key)
        }
    }

    /// 按某个选择，重新打开后实际会用到的本地化
    func effectiveLocalization(for language: AppLanguage, systemLanguages: [String]) -> String? {
        let preferences = language == .system ? systemLanguages : [language.rawValue]
        return Bundle.preferredLocalizations(from: available, forPreferences: preferences).first
    }

    /// 系统设置里在 App 单独设了其他语言（例如日语）时，界面里显示为“跟随系统”
    static func match(_ identifier: String) -> AppLanguage {
        let id = identifier.lowercased()
        if id.hasPrefix("en") { return .english }
        if id.hasPrefix("zh"), !id.contains("hant"), !id.hasSuffix("-tw"), !id.hasSuffix("-hk"), !id.hasSuffix("-mo") {
            return .simplifiedChinese
        }
        return .system
    }

    /// 系统级的语言顺序（不受 App 单独设置影响）
    static var systemLanguages: [String] {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? [String]
            ?? Locale.preferredLanguages
    }
}

@MainActor
enum AppRelauncher {
    /// 从 .app 运行时才能重新打开自己（swift run 直接跑可执行文件时不行）
    static var canRelaunch: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// 先启动一个新实例，确认启动成功后再退出当前实例；失败时保持当前实例运行
    static func relaunch(onFailure: @escaping @MainActor (Error) -> Void) {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            DispatchQueue.main.async {
                if let error {
                    onFailure(error)
                } else {
                    NSApplication.shared.terminate(nil)
                }
            }
        }
    }
}
