import Foundation

public struct ProcessResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String

    public var succeeded: Bool { status == 0 }
    /// 报错信息优先用 stderr，取最后几行，避免把整屏输出塞进提示里
    public var errorSummary: String {
        let text = stderr.isEmpty ? stdout : stderr
        return text.split(separator: "\n").suffix(3).joined(separator: "\n")
    }
}

public enum ProcessRunnerError: Error, LocalizedError {
    case launchFailed(String)
    case timedOut(String)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let m): return String(localized: "无法启动 \(m)")
        case .timedOut(let m): return String(localized: "\(m) 执行超时")
        }
    }
}

/// 直接执行可执行文件（不经过 shell，参数不会被解释），带超时。
public enum ProcessRunner {
    public static func run(_ executable: String, _ arguments: [String], cwd: URL? = nil,
                           environment: [String: String]? = nil, timeout: TimeInterval = 600) async throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let cwd { process.currentDirectoryURL = cwd }
        var env = ProcessInfo.processInfo.environment
        // 统一 UTF-8 区域设置，命令行工具才会按 UTF-8 处理中文文件名
        env["LC_ALL"] = "en_US.UTF-8"
        env["LANG"] = "en_US.UTF-8"
        if let environment { env.merge(environment) { _, new in new } }
        process.environment = env
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let collector = OutputCollector()
        out.fileHandleForReading.readabilityHandler = { h in collector.append(h.availableData, error: false) }
        err.fileHandleForReading.readabilityHandler = { h in collector.append(h.availableData, error: true) }

        return try await withCheckedThrowingContinuation { continuation in
            let gate = OnceGate()
            process.terminationHandler = { p in
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                collector.append(out.fileHandleForReading.readDataToEndOfFile(), error: false)
                collector.append(err.fileHandleForReading.readDataToEndOfFile(), error: true)
                guard gate.claim() else { return }
                let (o, e) = collector.strings()
                continuation.resume(returning: ProcessResult(status: p.terminationStatus, stdout: o, stderr: e))
            }
            do {
                try process.run()
            } catch {
                guard gate.claim() else { return }
                continuation.resume(throwing: ProcessRunnerError.launchFailed((executable as NSString).lastPathComponent))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard process.isRunning, gate.claim() else { return }
                process.terminate()
                continuation.resume(throwing: ProcessRunnerError.timedOut((executable as NSString).lastPathComponent))
            }
        }
    }

    /// 在常见位置找命令行工具（Homebrew 装的不在 App 的 PATH 里）
    public static func locate(_ names: [String]) -> String? {
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/opt/local/bin"]
        for name in names {
            for dir in dirs {
                let path = dir + "/" + name
                if FileManager.default.isExecutableFile(atPath: path) { return path }
            }
        }
        return nil
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()

    func append(_ data: Data, error: Bool) {
        guard !data.isEmpty else { return }
        lock.lock()
        if error { err.append(data) } else { out.append(data) }
        lock.unlock()
    }

    func strings() -> (String, String) {
        lock.lock()
        defer { lock.unlock() }
        return (String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }
}

/// 保证 continuation 只恢复一次（正常结束和超时可能同时发生）
final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
