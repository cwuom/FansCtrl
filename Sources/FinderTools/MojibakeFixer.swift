import Foundation

/// 修复乱码文件名。
///
/// 最常见的来源是 Windows 打的 zip：文件名按 GBK 存储却没有 UTF-8 标记，解压工具按 CP437 解读，
/// 于是 “中文.txt” 变成 “ÖÐÎÄ.txt” 一类的字符。做法是把乱码按误用的编码还原成字节，再用正确的编码解读，
/// 只有结果明显更合理（出现常用汉字或假名，且没有残留乱码字符）时才采用。
public enum MojibakeFixer {
    private static func cf(_ e: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(e.rawValue)))
    }

    /// 被误用来解读的编码
    static let wrongEncodings: [String.Encoding] = [
        cf(.dosLatinUS), .isoLatin1, .windowsCP1252, .macOSRoman,
    ]

    static let gb18030 = cf(.GB_18030_2000)
    static let gb2312 = cf(.EUC_CN)

    /// 返回修复后的名字；看起来不是乱码或无法可靠修复时返回 nil
    public static func repaired(_ name: String) -> String? {
        let original = name.precomposedStringWithCanonicalMapping
        guard original.unicodeScalars.contains(where: { !$0.isASCII }) else { return nil }
        // 已经包含汉字/假名的正常名字不碰
        guard !original.unicodeScalars.contains(where: isCJK) else { return nil }

        var best: (text: String, score: Double)?
        for wrong in wrongEncodings {
            guard let bytes = original.data(using: wrong, allowLossyConversion: false) else { continue }
            for candidate in decodings(of: bytes, original: original) {
                let s = score(candidate.text) + candidate.bonus
                if s > 0, s > (best?.score ?? 0) { best = (candidate.text, s) }
            }
        }
        guard let fixed = best?.text, fixed != original else { return nil }
        return fixed
    }

    private static func decodings(of bytes: Data, original: String) -> [(text: String, bonus: Double)] {
        var result: [(String, Double)] = []
        // UTF-8 解码很严格，能解出来基本就是对的
        if let s = String(data: bytes, encoding: .utf8) { result.append((s, 1)) }
        // GBK 每个汉字两个字节，乱码里非 ASCII 字符总是成对出现；单个重音字母（如 Renée）不是乱码。
        // 两个相邻重音字母（如 Ação 的 çã）也能凑出一个汉字，所以还要求有 CP437 特有的制表符/希腊字母，
        // 或者至少连续两个汉字（原文里四个以上连续的非 ASCII 字符），才认为是 GBK 乱码
        if nonASCIIRunsAreEven(original), hasCP437Signature(original) || longestNonASCIIRun(original) >= 4,
           let s = String(data: bytes, encoding: gb18030), commonChineseRatio(s) >= 0.9 {
            result.append((s, 0.5))
        }
        if let s = String(data: bytes, encoding: .shiftJIS), s.unicodeScalars.contains(where: isKana) {
            result.append((s, 0))
        }
        return result
    }

    /// 解出来的文本越像正常文字得分越高；残留控制字符、替换符或乱码字符直接判为 0
    static func score(_ text: String) -> Double {
        var cjk = 0, bad = 0
        for u in text.unicodeScalars {
            if isCJK(u) { cjk += 1 }
            else if u.value == 0xFFFD || u.properties.generalCategory == .control || u.properties.generalCategory == .privateUse {
                bad += 1
            } else if (0x80...0x2FF).contains(u.value) || (0x2500...0x25FF).contains(u.value) || (0x370...0x3FF).contains(u.value) {
                // 拉丁扩展、制表符、希腊字母：典型的残留乱码
                bad += 1
            }
        }
        guard cjk > 0, bad == 0 else { return 0 }
        return Double(cjk)
    }

    /// CP437 高半区里 Latin-1 没有的字符：制表符、方块、希腊字母和数学符号。
    /// 解压工具按 CP437 解读 GBK 文件名时几乎一定会出现它们
    static func hasCP437Signature(_ s: String) -> Bool {
        s.unicodeScalars.contains { u in
            switch u.value {
            case 0x2500...0x259F, 0x0391...0x03C9, 0x2219, 0x221A, 0x221E, 0x2229, 0x2248, 0x2261, 0x2264, 0x2265,
                 0x2320, 0x2321, 0x207F, 0x2310, 0x0192:
                return true
            default:
                return false
            }
        }
    }

    static func longestNonASCIIRun(_ s: String) -> Int {
        var best = 0, run = 0
        for u in s.unicodeScalars {
            run = u.isASCII ? 0 : run + 1
            best = max(best, run)
        }
        return best
    }

    static func nonASCIIRunsAreEven(_ s: String) -> Bool {
        var run = 0
        for u in s.unicodeScalars {
            if u.isASCII {
                if run % 2 == 1 { return false }
                run = 0
            } else {
                run += 1
            }
        }
        return run % 2 == 0
    }

    /// 汉字里属于 GB2312 常用字的比例。真实文字几乎全是常用字，误解出来的往往是生僻字
    static func commonChineseRatio(_ s: String) -> Double {
        let han = s.unicodeScalars.filter(isCJK)
        guard !han.isEmpty else { return 0 }
        let common = han.filter { String($0).data(using: gb2312, allowLossyConversion: false) != nil }
        return Double(common.count) / Double(han.count)
    }

    static func isCJK(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x3000...0x303F, 0xFF00...0xFFEF, 0x3040...0x30FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    static func isKana(_ u: Unicode.Scalar) -> Bool { (0x3040...0x30FF).contains(u.value) }

    /// 修复一批路径（文件夹会连同里面的内容一起处理），返回实际改名的 (旧路径, 新路径)
    public static func fix(urls: [URL], recursive: Bool = true, fileManager: FileManager = .default) throws -> [(URL, URL)] {
        var seen = Set<String>()
        var targets: [URL] = []
        func add(_ url: URL) {
            if seen.insert(url.standardizedFileURL.path).inserted { targets.append(url) }
        }
        for url in urls {
            add(url)
            // 符号链接不往里走，否则会改到链接指向的外部文件
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard recursive, v?.isDirectory == true, v?.isSymbolicLink != true,
                  let e = fileManager.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants])
            else { continue }
            for case let child as URL in e { add(child) }
        }
        // 先改最深的，父文件夹改名后子路径才不会失效
        targets.sort { $0.pathComponents.count > $1.pathComponents.count }
        var renamed: [(URL, URL)] = []
        for url in targets {
            guard let fixed = repaired(url.lastPathComponent) else { continue }
            let dest = try FileOperations.publish(name: fixed, in: url.deletingLastPathComponent(), fileManager: fileManager) {
                try fileManager.moveItem(at: url, to: $0)
            }
            renamed.append((url, dest))
        }
        return renamed
    }
}
