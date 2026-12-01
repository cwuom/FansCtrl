import Foundation

public struct DiskItem: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let isDirectory: Bool
    /// 实际占用的磁盘空间（APFS 克隆和稀疏文件按真实占用计算）
    public let size: Int64
    /// 文件夹内的文件数
    public let fileCount: Int

    public var url: URL { URL(fileURLWithPath: path) }
}

/// 统计文件夹下每个子项目的占用空间。每个子项目并行统计，可以随时取消。
public enum DiskScanner {
    static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]

    public static func scan(_ folder: URL, progress: (@Sendable (Int) -> Void)? = nil) async -> [DiskItem] {
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        let counter = Counter()
        let items = await withTaskGroup(of: DiskItem?.self) { group in
            var running = 0
            var results: [DiskItem] = []
            for child in children {
                // 限制并发，避免同时打开过多目录句柄
                if running >= 8, let r = await group.next() {
                    if let r { results.append(r) }
                    running -= 1
                }
                group.addTask { Task.isCancelled ? nil : measure(child, counter: counter, progress: progress) }
                running += 1
            }
            for await r in group { if let r { results.append(r) } }
            return results
        }
        return items.sorted { $0.size > $1.size }
    }

    static func measure(_ url: URL, counter: Counter, progress: (@Sendable (Int) -> Void)?) -> DiskItem {
        let values = try? url.resourceValues(forKeys: Set(keys))
        let isDir = values?.isDirectory == true && values?.isSymbolicLink != true
        guard isDir else {
            let size = Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
            progress?(counter.add(1))
            return DiskItem(path: url.path, name: url.lastPathComponent, isDirectory: false, size: size, fileCount: 1)
        }
        var total: Int64 = 0
        var files = 0
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        while let child = e?.nextObject() as? URL {
            if Task.isCancelled { break }
            guard let v = try? child.resourceValues(forKeys: Set(keys)), v.isDirectory != true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            files += 1
            if files % 500 == 0 { progress?(counter.add(500)) }
        }
        progress?(counter.add(files % 500))
        return DiskItem(path: url.path, name: url.lastPathComponent, isDirectory: true, size: total, fileCount: files)
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        func add(_ n: Int) -> Int {
            lock.lock()
            defer { lock.unlock() }
            value += n
            return value
        }
    }
}
