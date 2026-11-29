import Darwin
import Foundation

/// 读取单个进程的命令行与工作目录，用来区分“哪个项目里的 node”。只对当前用户的进程有效。
public enum ProcessInspector {
    public static func arguments(pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
        return parseProcArgs2(Array(buf.prefix(size)))
    }

    /// KERN_PROCARGS2 的布局：int32 argc，可执行路径，若干 NUL 填充，然后是 argc 个以 NUL 结尾的参数，之后是环境变量。
    /// 只取参数，环境变量里可能有密钥，不读取。纯函数。
    public static func parseProcArgs2(_ data: [UInt8]) -> [String]? {
        guard data.count > 4 else { return nil }
        let argc = Int(data[0..<4].withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard argc > 0, argc < 4096 else { return nil }
        var i = 4
        while i < data.count, data[i] != 0 { i += 1 }  // 可执行路径
        while i < data.count, data[i] == 0 { i += 1 }  // 填充
        var args: [String] = []
        while args.count < argc, i < data.count {
            let start = i
            while i < data.count, data[i] != 0 { i += 1 }
            args.append(String(decoding: data[start..<i], as: UTF8.self))
            i += 1
        }
        return args.count == argc ? args : nil
    }

    public static func workingDirectory(pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    /// 命令行显示用：去掉可执行文件的目录，参数里含空格的加引号
    public static func displayCommand(_ args: [String]) -> String {
        args.enumerated().map { i, a in
            let s = i == 0 ? (a as NSString).lastPathComponent : a
            return s.contains(" ") ? "\"\(s)\"" : s
        }.joined(separator: " ")
    }
}
