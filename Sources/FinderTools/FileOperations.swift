import AppKit
import Foundation

public enum FileOperationError: Error, LocalizedError {
    case intoItself(String)
    case notAFolder(String)
    case packageRefused(String)
    case partial(String)

    public var errorDescription: String? {
        switch self {
        case .intoItself(let n): return String(localized: "不能把“\(n)”移到它自己里面")
        case .notAFolder(let n): return String(localized: "“\(n)”不是文件夹")
        case .packageRefused(let n): return String(localized: "“\(n)”是应用或文件包，不能解散")
        case .partial(let m): return m
        }
    }
}

/// 文件身份：卷 + 文件编号。路径相同但文件被替换后身份会变，用来确认操作的还是用户当初选的那个文件
public struct FileIdentity: Equatable, Sendable {
    let volume: String
    let file: String

    public init?(_ url: URL) {
        // URL 会缓存资源值，不清掉就读到文件被替换之前的身份
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let v = try? fresh.resourceValues(forKeys: [.volumeIdentifierKey, .fileResourceIdentifierKey]),
              let vol = v.volumeIdentifier, let file = v.fileResourceIdentifier else { return nil }
        volume = "\(vol)"
        self.file = "\(file)"
    }
}

/// 文件整理类操作。同名时一律自动改名（“名称 2”），不会覆盖已有文件。
public enum FileOperations {
    // MARK: - 拷贝 / 移动

    /// 目录项本身的位置：父目录解析符号链接，末级保留原名。
    /// 末级是符号链接时代表链接本身，不能解析成它指向的目标
    public static func entryURL(_ url: URL) -> URL {
        url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent)
    }

    static func isRealDirectory(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return v?.isDirectory == true && v?.isSymbolicLink != true
    }

    /// 目标是否在 item 自己里面（只对真实文件夹有意义）
    static func isInside(_ target: URL, of item: URL) -> Bool {
        guard isRealDirectory(item) else { return false }
        let src = entryURL(item).path
        return target.path == src || target.path.hasPrefix(src + "/")
    }

    /// 拷贝到 folder，返回新位置
    public static func copy(_ items: [URL], to folder: URL, fileManager fm: FileManager = .default) throws -> [URL] {
        let target = folder.standardizedFileURL.resolvingSymlinksInPath()
        return try items.map { item in
            // 拷进自己的子文件夹会无限递归
            if isInside(target, of: item) { throw FileOperationError.intoItself(item.lastPathComponent) }
            return try publish(name: item.lastPathComponent, in: folder, fileManager: fm) { try fm.copyItem(at: item, to: $0) }
        }
    }

    /// 移动到 folder。已经在目标文件夹里的项目跳过
    public static func move(_ items: [URL], to folder: URL, fileManager fm: FileManager = .default) throws -> [URL] {
        let target = folder.standardizedFileURL.resolvingSymlinksInPath()
        return try items.compactMap { item in
            if entryURL(item).deletingLastPathComponent().path == target.path { return nil }
            if isInside(target, of: item) { throw FileOperationError.intoItself(item.lastPathComponent) }
            return try publish(name: item.lastPathComponent, in: folder, fileManager: fm) { try fm.moveItem(at: item, to: $0) }
        }
    }

    /// 先在 folder 里的隐藏临时位置生成内容，完成后再以不覆盖的方式改成正式名字。
    /// 生成过程中别人占了同名也不会被覆盖；失败只清理本次的临时文件
    /// 在调用方的隔离域里执行（#isolation），主线程调用时 write 也在主线程，不需要 Sendable
    public static func writeThenPublish(name: String, in folder: URL, fileManager fm: FileManager = .default,
                                        isolation: isolated (any Actor)? = #isolation,
                                        _ write: (URL) async throws -> Void) async throws -> URL {
        let ext = FileNaming.split(name).ext
        let tmp = folder.appendingPathComponent(".macsteward-\(UUID().uuidString)" + (ext.isEmpty ? "" : "." + ext))
        do {
            try await write(tmp)
            guard fm.fileExists(atPath: tmp.path) else { throw CocoaError(.fileNoSuchFile) }
            return try publish(name: name, in: folder, fileManager: fm) { try fm.moveItem(at: tmp, to: $0) }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }

    /// 选一个不冲突的名字执行 operation。查重和写入之间如果被别人占了名字（moveItem/copyItem 不会覆盖，会报错），
    /// 就换下一个名字重试，保证永远不覆盖已有文件
    public static func publish(name: String, in folder: URL, fileManager fm: FileManager = .default,
                               _ operation: (URL) throws -> Void) throws -> URL {
        var attempt = 0
        while true {
            let dest = FileNaming.uniqueURL(in: folder, name: name, fileManager: fm)
            do {
                try operation(dest)
                return dest
            } catch let error as CocoaError where error.code == .fileWriteFileExists && attempt < 5 {
                attempt += 1
            }
        }
    }

    // MARK: - 整理

    /// 为每个文件建一个同名文件夹（不含后缀）并把文件放进去
    public static func newFolderWithName(_ items: [URL], fileManager fm: FileManager = .default) throws -> [URL] {
        try items.map { item in
            let base = FileNaming.split(item.lastPathComponent).base
            let folder = FileNaming.uniqueURL(in: item.deletingLastPathComponent(), name: base, fileManager: fm)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            try fm.moveItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent))
            return folder
        }
    }

    /// 把文件夹里的内容移到上一层，然后把空文件夹移到废纸篓
    public static func dissolve(_ folder: URL, fileManager fm: FileManager = .default) throws -> [URL] {
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        guard values.isDirectory == true else { throw FileOperationError.notAFolder(folder.lastPathComponent) }
        guard values.isPackage != true else { throw FileOperationError.packageRefused(folder.lastPathComponent) }
        let parent = folder.deletingLastPathComponent()
        var moved: [URL] = []
        let children = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for child in children {
            // 访达自己的 .DS_Store 文件留在原文件夹里，随它进废纸篓；同名的文件夹照常移出
            if child.lastPathComponent == ".DS_Store", !isRealDirectory(child) { continue }
            moved.append(try publish(name: child.lastPathComponent, in: parent, fileManager: fm) { try fm.moveItem(at: child, to: $0) })
        }
        // 移到废纸篓而不是删除：即使期间有新文件写进来也还能找回
        try fm.trashItem(at: folder, resultingItemURL: nil)
        return moved
    }

    /// 在 folder（默认桌面）创建指向 item 的替身
    public static func makeAlias(to item: URL, in folder: URL, fileManager fm: FileManager = .default) throws -> URL {
        let data = try item.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        let name = String(localized: "\(item.lastPathComponent) 替身")
        let dest = FileNaming.uniqueURL(in: folder, name: name, fileManager: fm)
        try URL.writeBookmarkData(data, to: dest)
        return dest
    }

    // MARK: - 属性

    public static func setHidden(_ items: [URL], hidden: Bool) throws {
        for var url in items {
            var v = URLResourceValues()
            v.isHidden = hidden
            try url.setResourceValues(v)
        }
    }

    /// 根据第一个项目的当前状态统一切换，避免多选时有的显示有的隐藏
    public static func toggleExtensionHidden(_ items: [URL]) throws {
        guard let first = items.first else { return }
        let hide = !((try? first.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension) ?? false)
        for var url in items {
            var v = URLResourceValues()
            v.hasHiddenExtension = hide
            try url.setResourceValues(v)
        }
    }

    /// 锁定 = 访达“简介”里的“已锁定”（uchg 标志）
    public static func setLocked(_ items: [URL], locked: Bool) throws {
        for url in items {
            try FileManager.default.setAttributes([.immutable: locked], ofItemAtPath: url.path)
        }
    }

    /// 给当前用户加写权限（含子项目）。返回自己改不了、需要管理员权限的项目
    public static func grantWrite(_ items: [URL], fileManager fm: FileManager = .default) -> [URL] {
        var denied: [URL] = []
        let uid = getuid()
        func fix(_ url: URL) {
            guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { return }
            let owner = (attrs[.ownerAccountID] as? NSNumber)?.uint32Value
            if owner != uid { denied.append(url); return }
            var changes: [FileAttributeKey: Any] = [:]
            if (attrs[.immutable] as? Bool) == true { changes[.immutable] = false }
            let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
            let isDir = (attrs[.type] as? FileAttributeType) == .typeDirectory
            // 文件夹还需要执行位才能进入
            let wanted = perms | 0o600 | (isDir ? 0o100 : 0)
            if wanted != perms { changes[.posixPermissions] = wanted }
            if !changes.isEmpty {
                do { try fm.setAttributes(changes, ofItemAtPath: url.path) } catch { denied.append(url) }
            }
        }
        for item in items {
            fix(item)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue,
                  let e = fm.enumerator(at: item, includingPropertiesForKeys: nil) else { continue }
            for case let child as URL in e { fix(child) }
        }
        return denied
    }

    /// 不经过废纸篓直接删除
    public static func deletePermanently(_ items: [URL], fileManager fm: FileManager = .default) throws {
        var failures: [String] = []
        for item in items {
            do {
                // 锁定的文件先解锁，否则删除会失败
                try? fm.setAttributes([.immutable: false], ofItemAtPath: item.path)
                try fm.removeItem(at: item)
            } catch {
                failures.append("\(item.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        if !failures.isEmpty { throw FileOperationError.partial(failures.joined(separator: "\n")) }
    }
}
