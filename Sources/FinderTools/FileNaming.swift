import Foundation

/// 生成不冲突的文件名，规则和访达一致：“名称.txt” 已存在时依次尝试 “名称 2.txt”“名称 3.txt”。
public enum FileNaming {
    /// 双后缀压缩包要整体当作扩展名，否则会生成 “a 2.tar.gz” 以外的怪名字
    static let compoundExtensions = ["tar.gz", "tar.bz2", "tar.xz", "tar.zst", "tar.lz"]

    public static func split(_ name: String) -> (base: String, ext: String) {
        let lower = name.lowercased()
        for c in compoundExtensions where lower.hasSuffix("." + c) && lower.count > c.count + 1 {
            return (String(name.dropLast(c.count + 1)), String(name.suffix(c.count)))
        }
        let ns = name as NSString
        let ext = ns.pathExtension
        // “.zshrc” 这类隐藏文件整个名字都是主体
        guard !ext.isEmpty, ns.deletingPathExtension.isEmpty == false else { return (name, "") }
        return (ns.deletingPathExtension, ext)
    }

    public static func join(_ base: String, _ ext: String) -> String {
        ext.isEmpty ? base : base + "." + ext
    }

    /// 在 directory 里找一个不冲突的名字
    public static func uniqueURL(in directory: URL, name: String, fileManager: FileManager = .default) -> URL {
        let first = directory.appendingPathComponent(name)
        guard exists(first, fileManager) else { return first }
        var (base, ext) = split(name)
        var n = 2
        // 已经是 “名称 3” 时从 4 继续编号，而不是变成 “名称 3 2”
        if let range = base.range(of: #" (\d+)$"#, options: .regularExpression),
           let current = Int(base[range].dropFirst()), current >= 2 {
            base = String(base[..<range.lowerBound])
            n = current + 1
        }
        while true {
            let candidate = directory.appendingPathComponent(join("\(base) \(n)", ext))
            if !exists(candidate, fileManager) { return candidate }
            n += 1
        }
    }

    private static func exists(_ url: URL, _ fm: FileManager) -> Bool {
        // 断开的符号链接 fileExists 返回 false，但名字已被占用
        fm.fileExists(atPath: url.path) || (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    /// 文件名里不允许的字符替换掉（冒号在访达里显示为斜杠，容易混淆）
    public static func sanitized(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? String(localized: "未命名") : cleaned
    }
}
