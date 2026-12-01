import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct FileInfoSummary: Sendable {
    public let url: URL
    public let name: String
    public let kind: String
    public let typeIdentifier: String?
    public let isDirectory: Bool
    public let isPackage: Bool
    /// 文件为字节数；文件夹另行统计
    public let size: Int64?
    public let allocatedSize: Int64?
    public let created: Date?
    public let modified: Date?
    public let accessed: Date?
    public let permissions: String
    public let owner: String
    public let group: String
    public let isLocked: Bool
    public let isHidden: Bool
    public let pixelSize: String?
    public let symlinkTarget: String?
}

public struct FileHashes: Sendable {
    public let md5: String
    public let sha1: String
    public let sha256: String
}

public enum FileInfoReader {
    public static func read(_ url: URL) -> FileInfoSummary {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .totalFileAllocatedSizeKey, .creationDateKey,
                                         .contentModificationDateKey, .contentAccessDateKey, .contentTypeKey, .isHiddenKey,
                                         .localizedTypeDescriptionKey, .localizedNameKey]
        let v = try? url.resourceValues(forKeys: keys)
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let isDir = v?.isDirectory ?? false
        return FileInfoSummary(
            url: url,
            name: v?.localizedName ?? url.lastPathComponent,
            kind: v?.localizedTypeDescription ?? (isDir ? String(localized: "文件夹") : String(localized: "文件")),
            typeIdentifier: v?.contentType?.identifier,
            isDirectory: isDir,
            isPackage: v?.isPackage ?? false,
            size: isDir ? nil : (v?.fileSize).map(Int64.init),
            allocatedSize: isDir ? nil : (v?.totalFileAllocatedSize).map(Int64.init),
            created: v?.creationDate,
            modified: v?.contentModificationDate,
            accessed: v?.contentAccessDate,
            permissions: permissionString(perms, isDirectory: isDir),
            owner: attrs[.ownerAccountName] as? String ?? "-",
            group: attrs[.groupOwnerAccountName] as? String ?? "-",
            isLocked: attrs[.immutable] as? Bool ?? false,
            isHidden: v?.isHidden ?? false,
            pixelSize: isDir ? nil : pixelSize(url),
            symlinkTarget: try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
        )
    }

    public static func permissionString(_ mode: Int, isDirectory: Bool) -> String {
        let chars = Array("rwxrwxrwx")
        var s = isDirectory ? "d" : "-"
        for i in 0..<9 { s.append(mode & (1 << (8 - i)) != 0 ? chars[i] : "-") }
        return s + String(format: " (%03o)", mode & 0o777)
    }

    static func pixelSize(_ url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(src) > 0,
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(w) × \(h)"
    }

    /// 递归统计文件夹：逻辑大小、占用空间、文件数
    public static func folderTotals(_ url: URL) async -> (size: Int64, allocated: Int64, files: Int) {
        var size: Int64 = 0, allocated: Int64 = 0, files = 0
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, errorHandler: { _, _ in true })
        while let child = e?.nextObject() as? URL {
            if Task.isCancelled { break }
            guard let v = try? child.resourceValues(forKeys: Set(keys)), v.isDirectory != true else { continue }
            size += Int64(v.fileSize ?? 0)
            allocated += Int64(v.totalFileAllocatedSize ?? 0)
            files += 1
        }
        return (size, allocated, files)
    }

    /// 分块读取计算校验值，大文件也不会占用大量内存
    public static func hashes(_ url: URL) async throws -> FileHashes {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var md5 = Insecure.MD5(), sha1 = Insecure.SHA1(), sha256 = SHA256()
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty else { break }
            md5.update(data: chunk)
            sha1.update(data: chunk)
            sha256.update(data: chunk)
        }
        func hex<D: Digest>(_ d: D) -> String { d.map { String(format: "%02x", $0) }.joined() }
        return FileHashes(md5: hex(md5.finalize()), sha1: hex(sha1.finalize()), sha256: hex(sha256.finalize()))
    }
}
