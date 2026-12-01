import Compression
import Foundation

public enum ArchiverError: Error, LocalizedError {
    case failed(String)
    case passwordRequired
    case unsupported(String)
    case empty

    public var errorDescription: String? {
        switch self {
        case .failed(let m): return m
        case .passwordRequired: return String(localized: "压缩包有密码")
        case .unsupported(let ext): return String(localized: "不支持解压 .\(ext) 文件")
        case .empty: return String(localized: "压缩包里没有内容")
        }
    }
}

public enum Archiver {
    /// 打包时跳过的系统文件
    static let junkNames: Set<String> = [".DS_Store", "__MACOSX", ".Spotlight-V100", ".Trashes", ".fseventsd"]

    // MARK: - 压缩

    /// 压缩成 zip，放在第一个项目所在的文件夹。单个项目以它命名，多个项目叫“归档.zip”
    public static func zip(_ items: [URL], progress: (@Sendable (Double) -> Void)? = nil) throws -> URL {
        guard let first = items.first else { throw ArchiverError.empty }
        let parent = first.deletingLastPathComponent()
        let base = items.count == 1 ? FileNaming.split(first.lastPathComponent).base : String(localized: "归档")
        let total = max(items.reduce(UInt64(0)) { $0 + totalSize(of: $1) }, 1)
        var done: UInt64 = 0
        // 先写到同目录的隐藏临时文件，完成后再以不覆盖的方式改成正式名字；失败只删自己的临时文件
        let tmp = parent.appendingPathComponent(".\(base).macsteward-\(UUID().uuidString.prefix(8)).zip")
        do {
            let writer = try ZipArchiveWriter(url: tmp)
            var used = Set<String>()
            for item in items {
                // 来自不同文件夹的同名项目，根条目名不能重复，否则解压时会互相覆盖
                var name = item.lastPathComponent
                var n = 2
                while used.contains(name) {
                    let (b, e) = FileNaming.split(item.lastPathComponent)
                    name = FileNaming.join("\(b) \(n)", e)
                    n += 1
                }
                used.insert(name)
                try add(item, name: name, to: writer) { bytes in
                    done += UInt64(bytes)
                    progress?(Double(done) / Double(total))
                }
            }
            try writer.finish()
            return try FileOperations.publish(name: base + ".zip", in: parent) { try FileManager.default.moveItem(at: tmp, to: $0) }
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    private static func add(_ url: URL, name: String, to writer: ZipArchiveWriter, progress: @escaping (Int) -> Void) throws {
        let fm = FileManager.default
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey])
        if values.isSymbolicLink == true {
            try writer.addSymlink(target: try fm.destinationOfSymbolicLink(atPath: url.path), name: name)
        } else if values.isDirectory == true {
            try writer.addDirectory(name, date: values.contentModificationDate ?? Date())
            let children = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                .filter { !junkNames.contains($0.lastPathComponent) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for child in children {
                try add(child, name: name + "/" + child.lastPathComponent, to: writer, progress: progress)
            }
        } else {
            try writer.addFile(at: url, name: name, progress: progress)
        }
    }

    static func totalSize(of url: URL) -> UInt64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        guard isDir.boolValue else { return (try? fm.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0 }
        var sum: UInt64 = 0
        let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        while let child = e?.nextObject() as? URL {
            sum += UInt64((try? child.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return sum
    }

    /// 压缩成 7z：装了 7-Zip 用它（压缩率更高），否则用系统 bsdtar（libarchive 自带 7z 写入）
    public static func sevenZip(_ items: [URL]) async throws -> URL {
        guard let first = items.first else { throw ArchiverError.empty }
        let parent = first.deletingLastPathComponent()
        // 命令行工具按名字在同一个文件夹里找输入，跨文件夹会找错文件
        guard items.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL == parent.standardizedFileURL }) else {
            throw ArchiverError.failed(String(localized: "不同文件夹里的项目不能一起压缩为 7z"))
        }
        let base = items.count == 1 ? FileNaming.split(first.lastPathComponent).base : String(localized: "归档")
        // 7-Zip 对已存在的同名包会往里追加而不是新建，所以一定写到独占的临时文件
        let tmp = parent.appendingPathComponent(".\(base).macsteward-\(UUID().uuidString.prefix(8)).7z")
        let names = items.map(\.lastPathComponent)
        let result: ProcessResult
        if let sevenZ = ProcessRunner.locate(["7zz", "7z", "7za"]) {
            result = try await ProcessRunner.run(sevenZ, ["a", "-t7z", "-mx=7", "-xr!.DS_Store", "-xr!__MACOSX", "--", tmp.path] + names,
                                                 cwd: parent, timeout: 3600)
        } else {
            result = try await ProcessRunner.run("/usr/bin/tar", ["--format", "7zip", "--exclude", ".DS_Store", "--exclude", "__MACOSX",
                                                                  "-cf", tmp.path, "--"] + names, cwd: parent, timeout: 3600)
        }
        guard result.succeeded else {
            try? FileManager.default.removeItem(at: tmp)
            throw ArchiverError.failed(result.errorSummary)
        }
        do {
            return try FileOperations.publish(name: base + ".7z", in: parent) { try FileManager.default.moveItem(at: tmp, to: $0) }
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    // MARK: - 解压

    /// 单文件压缩格式（不是 tar 包），bsdtar 会把它们误当成别的格式
    enum SingleFileCodec { case gzip, bzip2, xz }

    static func singleFileCodec(for name: String) -> SingleFileCodec? {
        let lower = name.lowercased()
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tar.bz2") || lower.hasSuffix(".tar.xz") { return nil }
        switch (lower as NSString).pathExtension {
        case "gz": return .gzip
        case "bz2": return .bzip2
        case "xz", "lzma": return .xz
        default: return nil
        }
    }

    /// 解压到压缩包所在的文件夹：只有一个顶层项目时直接放出来，否则放进以压缩包命名的文件夹。
    /// 解压后自动修复 Windows 压缩包常见的中文乱码文件名。
    public static func extract(_ archive: URL, password: String? = nil) async throws -> URL {
        let fm = FileManager.default
        let parent = archive.deletingLastPathComponent()
        let base = FileNaming.split(archive.lastPathComponent).base
        // 先解到同一卷上的隐藏临时目录，整理好再整体移动，失败不会留下半截文件
        let staging = parent.appendingPathComponent(".\(base).macsteward-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }

        let output: URL
        if let codec = singleFileCodec(for: archive.lastPathComponent) {
            output = try attemptDirectory(in: staging, 1)
            try await decompressSingle(archive, codec: codec, to: output.appendingPathComponent(base))
        } else {
            output = try await extractArchive(archive, staging: staging, password: password)
        }

        for junk in ["__MACOSX", ".DS_Store"] {
            let url = output.appendingPathComponent(junk)
            // 只清理系统生成的类型：__MACOSX 是文件夹，.DS_Store 是普通文件
            if (junk == "__MACOSX") == FileOperations.isRealDirectory(url) { try? fm.removeItem(at: url) }
        }
        // 在临时目录里修好乱码再发布：修复不会碰到临时目录以外的东西，返回的也是最终路径
        let entries = try fm.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
        _ = try? MojibakeFixer.fix(urls: entries)
        let top = try fm.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
        guard !top.isEmpty else { throw ArchiverError.empty }

        if top.count == 1 {
            return try FileOperations.publish(name: top[0].lastPathComponent, in: parent) { try fm.moveItem(at: top[0], to: $0) }
        }
        return try FileOperations.publish(name: base, in: parent) { try fm.moveItem(at: output, to: $0) }
    }

    /// 每次尝试用一个全新的子目录，失败的尝试留下的内容不会混进下一次的结果
    private static func attemptDirectory(in staging: URL, _ n: Int) throws -> URL {
        let dir = staging.appendingPathComponent("attempt-\(n)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        return dir
    }

    private static func extractArchive(_ archive: URL, staging: URL, password: String?) async throws -> URL {
        let ext = archive.pathExtension.lowercased()
        var n = 0
        func next() throws -> URL { n += 1; return try attemptDirectory(in: staging, n) }
        // zip 优先用 ditto：能正确合并 __MACOSX 里的资源分支和扩展属性
        if ext == "zip", password == nil {
            let dir = try next()
            let r = try await ProcessRunner.run("/usr/bin/ditto", ["-x", "-k", archive.path, dir.path], timeout: 3600)
            if r.succeeded { return dir }
            // 加密或 ditto 不认识的 zip 交给 bsdtar 再试
        }
        let pass = password.map { ["--passphrase", $0] } ?? []
        let dir = try next()
        let r = try await ProcessRunner.run("/usr/bin/tar", pass + ["-xf", archive.path, "-C", dir.path], timeout: 3600)
        if r.succeeded { return dir }
        let message = r.errorSummary.lowercased()
        if message.contains("passphrase") || message.contains("encrypt") || message.contains("password") {
            throw ArchiverError.passwordRequired
        }
        // 文件名不是 UTF-8 时 APFS 会拒绝创建，按 GBK 重新解读文件名再试一次
        if message.contains("illegal byte") || message.contains("invalid argument") || message.contains("can't create") {
            let retry = try next()
            let r2 = try await ProcessRunner.run("/usr/bin/tar", pass + ["--options", "hdrcharset=CP936", "-xf", archive.path,
                                                                          "-C", retry.path], timeout: 3600)
            if r2.succeeded { return retry }
        }
        throw ArchiverError.failed(r.errorSummary.isEmpty ? String(localized: "解压失败") : r.errorSummary)
    }


    private static func decompressSingle(_ src: URL, codec: SingleFileCodec, to dest: URL) async throws {
        switch codec {
        case .gzip, .bzip2:
            let tool = codec == .gzip ? "/usr/bin/gzip" : "/usr/bin/bzip2"
            // -c 输出到标准输出会经过管道缓冲，大文件改用临时副本解压
            let copy = dest.deletingLastPathComponent().appendingPathComponent(src.lastPathComponent)
            try FileManager.default.copyItem(at: src, to: copy)
            let r = try await ProcessRunner.run(tool, ["-d", "-f", copy.path], timeout: 3600)
            guard r.succeeded else { throw ArchiverError.failed(r.errorSummary) }
            let produced = copy.deletingPathExtension()
            if produced.path != dest.path { try FileManager.default.moveItem(at: produced, to: dest) }
        case .xz:
            try decompressXZ(src, to: dest)
        }
    }

    /// 系统没有 xz 命令，用 Compression 框架的 LZMA 流解码（它读取的就是 .xz 容器格式）
    static func decompressXZ(_ src: URL, to dest: URL) throws {
        guard let input = try? FileHandle(forReadingFrom: src) else { throw ZipError.readFailed(src.path) }
        defer { try? input.close() }
        FileManager.default.createFile(atPath: dest.path, contents: nil)
        guard let output = try? FileHandle(forWritingTo: dest) else { throw ZipError.cannotCreate(dest.path) }
        defer { try? output.close() }
        let filter = try InputFilter(.decompress, using: .lzma) { length in
            try input.read(upToCount: length)
        }
        while let chunk = try filter.readData(ofLength: 1 << 20), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }
    }
}
