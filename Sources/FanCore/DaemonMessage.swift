import Foundation

/// 后台服务以 root 运行，没有本地化资源，发给 App 的提示（智能档原因、错误、压制结束说明）都是中文原文。
/// App 显示前用这里按原文换成当前界面语言；认不出的原样返回。
public enum DaemonMessage {
    public static func localized(_ text: String, bundle: Bundle = .main) -> String {
        guard !text.isEmpty else { return text }
        func inner(_ s: Substring) -> String { localized(String(s), bundle: bundle) }

        if let m = text.wholeMatch(of: /强力压制冷却中，(\d+) 秒后可再次开启/) {
            let seconds = String(m.1)
            return String(localized: "强力压制冷却中，\(seconds) 秒后可再次开启", bundle: bundle)
        }
        if let m = text.wholeMatch(of: /连续 (\d+) 次控制失败，已停止接管：(.+)/) {
            let count = String(m.1), reason = inner(m.2)
            return String(localized: "连续 \(count) 次控制失败，已停止接管：\(reason)", bundle: bundle)
        }
        if let m = text.wholeMatch(of: /强力压制已提前结束：(.+)/) {
            let state = inner(m.1)
            return String(localized: "强力压制已提前结束：\(state)", bundle: bundle)
        }
        if let m = text.wholeMatch(of: /保存配置失败：(.+)/) {
            let detail = String(m.1)
            return String(localized: "保存配置失败：\(detail)", bundle: bundle)
        }
        if let m = text.wholeMatch(of: /系统热压力(.+)/) {
            let level = inner(m.1)
            return String(localized: "系统热压力\(level)", bundle: bundle)
        }
        if let m = text.wholeMatch(of: /无法打开 AppleSMC \((.+)\)/) {
            let code = String(m.1)
            return String(localized: "无法打开 AppleSMC (\(code))", bundle: bundle)
        }
        if let m = text.wholeMatch(of: /SMC key 不存在: (.+)/) {
            let key = String(m.1)
            return String(localized: "SMC key 不存在: \(key)", bundle: bundle)
        }
        if let m = text.wholeMatch(of: /SMC 调用失败 (.+): (0x[0-9a-f]+)/) {
            let key = String(m.1), code = String(m.2)
            return String(localized: "SMC 调用失败 \(key): \(code)", bundle: bundle)
        }
        if let m = text.wholeMatch(of: /SMC key (.+) 的类型 (.+) 不支持写入/) {
            let key = String(m.1), type = String(m.2)
            return String(localized: "SMC key \(key) 的类型 \(type) 不支持写入", bundle: bundle)
        }
        if let m = text.wholeMatch(of: /写入 (.+) 后回读不一致，固件可能拒绝手动控制/) {
            let key = String(m.1)
            return String(localized: "写入 \(key) 后回读不一致，固件可能拒绝手动控制", bundle: bundle)
        }
        // 固定文案（档位、状态名、智能档原因等）与 App 内同一个 key，直接查表
        return bundle.localizedString(forKey: text, value: text, table: nil)
    }
}
