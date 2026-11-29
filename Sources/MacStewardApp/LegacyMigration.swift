import Foundation

/// 1.4.0 及更早版本叫 FansCtrl，bundle id、后台服务标识和路径都不一样。
/// 后台服务由 install.sh 负责替换，这里只处理 App 自己能做的部分。
enum LegacyFansCtrl {
    static let bundleID = "com.fansctrl.app"
    static let daemonPlist = "/Library/LaunchDaemons/com.fansctrl.daemon.plist"
    /// 写在新偏好域里，保证迁移只做一次，之后用户改的设置不会被旧值覆盖
    static let migratedKey = "migratedFromFansCtrl"

    /// 旧服务还在：新 App 连不上它的 socket，需要跑一次安装脚本把它换掉
    static func serviceInstalled(plistPath: String = daemonPlist) -> Bool {
        FileManager.default.fileExists(atPath: plistPath)
    }

    /// 把旧 App 的偏好（界面语言、启动时显示主窗口、网页探测开关等）合并到新域，新域已有的值优先。
    /// - Returns: 这次是否带过来了旧设置
    @discardableResult
    static func migratePreferences(defaults: UserDefaults, domain: String, legacyDomain: String = bundleID) -> Bool {
        var current = defaults.persistentDomain(forName: domain) ?? [:]
        guard current[migratedKey] == nil else { return false }
        let legacy = defaults.persistentDomain(forName: legacyDomain) ?? [:]
        current.merge(legacy) { mine, _ in mine }
        current[migratedKey] = true
        defaults.setPersistentDomain(current, forName: domain)
        return !legacy.isEmpty
    }
}
