import Foundation
import zlib

public enum ZipError: Error, LocalizedError {
    case cannotCreate(String)
    case readFailed(String)
    case deflateFailed

    public var errorDescription: String? {
        switch self {
        case .cannotCreate(let p): return String(localized: "无法创建压缩包：\(p)")
        case .readFailed(let p): return String(localized: "无法读取：\(p)")
        case .deflateFailed: return String(localized: "压缩数据失败")
        }
    }
}

/// 流式写 zip。
///
/// 系统的 ditto 和 zip 都不设置 UTF-8 文件名标记，Windows 打开后中文文件名会乱码，
/// 所以自己写：文件名统一为 NFC + UTF-8 标记，Deflate 压缩，超过 4 GB 自动使用 Zip64。
public final class ZipArchiveWriter {
    private let handle: FileHandle
    private var offset: UInt64 = 0
    private var central = Data()
    private var entryCount = 0
    private let level: Int32

    /// 按 zlib 的 deflateBound 估算最坏情况下的压缩后大小（不可压缩的数据会略微变大）
    static func deflateBound(_ size: UInt64) -> UInt64 {
        size + (size >> 12) + (size >> 14) + (size >> 25) + 13
    }

    /// 压缩前就要决定本地文件头是否预留 Zip64 字段，按最坏情况判断
    static func needsZip64(size: UInt64) -> Bool { deflateBound(size) >= 0xFFFF_FFFF }

    /// 只创建新文件（O_EXCL），已存在时报错而不是覆盖
    public init(url: URL, level: Int32 = 6) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard fd >= 0 else { throw ZipError.cannotCreate(url.path) }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        self.level = level
    }

    deinit { try? handle.close() }

    // MARK: - 添加条目

    public func addDirectory(_ name: String, date: Date = Date(), mode: UInt16 = 0o755) throws {
        let n = name.hasSuffix("/") ? name : name + "/"
        try writeEntry(name: n, date: date, unixMode: 0o040000 | UInt32(mode), external: 0x10, method: 0, size: 0) { _ in
            (crc: 0, compressed: 0, uncompressed: 0)
        }
    }

    public func addData(_ data: Data, name: String, date: Date = Date(), mode: UInt16 = 0o644, compress: Bool = true) throws {
        let method: UInt16 = compress && !data.isEmpty ? 8 : 0
        try writeEntry(name: name, date: date, unixMode: 0o100000 | UInt32(mode), external: 0, method: method,
                       size: UInt64(data.count)) { sink in
            var crc = crc32(0, nil, 0)
            data.withUnsafeBytes { raw in
                if let p = raw.bindMemory(to: Bytef.self).baseAddress { crc = crc32(crc, p, uInt(data.count)) }
            }
            if method == 0 {
                try sink(data)
                return (UInt32(crc), UInt64(data.count), UInt64(data.count))
            }
            let out = try Deflater(level: level).process(data, finish: true)
            try sink(out)
            return (UInt32(crc), UInt64(out.count), UInt64(data.count))
        }
    }

    public func addSymlink(target: String, name: String, date: Date = Date()) throws {
        let data = Data(target.utf8)
        try writeEntry(name: name, date: date, unixMode: 0o120755, external: 0, method: 0, size: UInt64(data.count)) { sink in
            try sink(data)
            let crc = data.withUnsafeBytes { raw in
                crc32(0, raw.bindMemory(to: Bytef.self).baseAddress, uInt(data.count))
            }
            return (UInt32(crc), UInt64(data.count), UInt64(data.count))
        }
    }

    /// 流式压缩一个文件，内存占用与文件大小无关
    public func addFile(at url: URL, name: String, progress: ((Int) -> Void)? = nil) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let date = attrs[.modificationDate] as? Date ?? Date()
        let mode = UInt16(truncatingIfNeeded: (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o644)
        guard let input = try? FileHandle(forReadingFrom: url) else { throw ZipError.readFailed(url.path) }
        defer { try? input.close() }
        let method: UInt16 = size == 0 ? 0 : 8
        try writeEntry(name: name, date: date, unixMode: 0o100000 | UInt32(mode), external: 0, method: method, size: size) { sink in
            var crc = crc32(0, nil, 0)
            var compressed: UInt64 = 0
            var read: UInt64 = 0
            let deflater = method == 8 ? try Deflater(level: level) : nil
            while true {
                let chunk = try autoreleasepool { try input.read(upToCount: 1 << 20) ?? Data() }
                let finished = chunk.isEmpty
                if !chunk.isEmpty {
                    chunk.withUnsafeBytes { raw in
                        crc = crc32(crc, raw.bindMemory(to: Bytef.self).baseAddress, uInt(chunk.count))
                    }
                    progress?(chunk.count)
                    read += UInt64(chunk.count)
                }
                if let deflater {
                    let out = try deflater.process(chunk, finish: finished)
                    if !out.isEmpty { try sink(out); compressed += UInt64(out.count) }
                } else if !chunk.isEmpty {
                    try sink(chunk)
                    compressed += UInt64(chunk.count)
                }
                if finished { break }
            }
            // 用实际读到的字节数：文件在压缩期间被改写时，大小以实际内容为准
            return (UInt32(crc), compressed, read)
        }
    }

    // MARK: - 结尾

    public func finish() throws {
        let cdOffset = offset
        try write(central)
        let cdSize = UInt64(central.count)
        let needs64 = entryCount >= 0xFFFF || cdOffset >= 0xFFFF_FFFF || cdSize >= 0xFFFF_FFFF
        if needs64 {
            let eocd64Offset = offset
            var r = Data()
            r.le32(0x0606_4b50)
            r.le64(44)
            r.le16(45); r.le16(45)
            r.le32(0); r.le32(0)
            r.le64(UInt64(entryCount)); r.le64(UInt64(entryCount))
            r.le64(cdSize); r.le64(cdOffset)
            r.le32(0x0706_4b50)
            r.le32(0); r.le64(eocd64Offset); r.le32(1)
            try write(r)
        }
        var e = Data()
        e.le32(0x0605_4b50)
        e.le16(0); e.le16(0)
        e.le16(UInt16(min(entryCount, 0xFFFF))); e.le16(UInt16(min(entryCount, 0xFFFF)))
        e.le32(UInt32(min(cdSize, 0xFFFF_FFFF))); e.le32(UInt32(min(cdOffset, 0xFFFF_FFFF)))
        e.le16(0)
        try write(e)
        try handle.synchronize()
        try handle.close()
    }

    // MARK: - 内部

    private func write(_ data: Data) throws {
        try handle.write(contentsOf: data)
        offset += UInt64(data.count)
    }

    /// 先写占位的本地文件头，写完数据后回填 CRC 和大小（目标是普通文件，可以随机写）
    private func writeEntry(name rawName: String, date: Date, unixMode: UInt32, external: UInt32, method: UInt16, size: UInt64,
                            body: ((Data) throws -> Void) throws -> (crc: UInt32, compressed: UInt64, uncompressed: UInt64)) throws {
        let name = Data(rawName.precomposedStringWithCanonicalMapping.utf8)
        let headerOffset = offset
        let local64 = Self.needsZip64(size: size)
        let (dosTime, dosDate) = Self.dosDateTime(date)
        let flags: UInt16 = 0x0800 // UTF-8 文件名

        var header = Data()
        header.le32(0x0403_4b50)
        header.le16(local64 ? 45 : 20)
        header.le16(flags)
        header.le16(method)
        header.le16(dosTime); header.le16(dosDate)
        header.le32(0) // crc，稍后回填
        header.le32(local64 ? 0xFFFF_FFFF : 0)
        header.le32(local64 ? 0xFFFF_FFFF : 0)
        header.le16(UInt16(name.count))
        header.le16(local64 ? 20 : 0)
        header.append(name)
        if local64 {
            header.le16(0x0001); header.le16(16); header.le64(0); header.le64(0)
        }
        try write(header)
        let (crc, compressed, actualSize) = try body { try self.write($0) }
        let size = actualSize
        // 没预留 Zip64 字段却超出了 32 位（比如文件在压缩时变大），只能放弃，不能写出损坏的包
        guard local64 || (compressed < 0xFFFF_FFFF && size < 0xFFFF_FFFF) else { throw ZipError.deflateFailed }

        // 回填本地文件头
        let end = offset
        try handle.seek(toOffset: headerOffset + 14)
        var patch = Data()
        patch.le32(crc)
        if local64 {
            patch.le32(0xFFFF_FFFF); patch.le32(0xFFFF_FFFF)
        } else {
            patch.le32(UInt32(compressed)); patch.le32(UInt32(size))
        }
        try handle.write(contentsOf: patch)
        if local64 {
            try handle.seek(toOffset: headerOffset + 30 + UInt64(name.count) + 4)
            var sizes = Data()
            sizes.le64(size); sizes.le64(compressed)
            try handle.write(contentsOf: sizes)
        }
        try handle.seek(toOffset: end)

        // 中央目录
        let needSize64 = local64 || size >= 0xFFFF_FFFF || compressed >= 0xFFFF_FFFF
        let needOffset64 = headerOffset >= 0xFFFF_FFFF
        var extra = Data()
        if needSize64 || needOffset64 {
            var fields = Data()
            if needSize64 { fields.le64(size); fields.le64(compressed) }
            if needOffset64 { fields.le64(headerOffset) }
            extra.le16(0x0001); extra.le16(UInt16(fields.count)); extra.append(fields)
        }
        var c = Data()
        c.le32(0x0201_4b50)
        c.le16((3 << 8) | 45) // Unix，规范版本 4.5
        c.le16(extra.isEmpty ? 20 : 45)
        c.le16(flags)
        c.le16(method)
        c.le16(dosTime); c.le16(dosDate)
        c.le32(crc)
        c.le32(needSize64 ? 0xFFFF_FFFF : UInt32(compressed))
        c.le32(needSize64 ? 0xFFFF_FFFF : UInt32(size))
        c.le16(UInt16(name.count))
        c.le16(UInt16(extra.count))
        c.le16(0); c.le16(0); c.le16(0)
        c.le32((unixMode << 16) | external)
        c.le32(needOffset64 ? 0xFFFF_FFFF : UInt32(headerOffset))
        c.append(name)
        c.append(extra)
        central.append(c)
        entryCount += 1
    }

    static func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max((c.year ?? 1980) - 1980, 0)
        let time = UInt16(((c.hour ?? 0) << 11) | ((c.minute ?? 0) << 5) | ((c.second ?? 0) / 2))
        let day = UInt16((min(year, 127) << 9) | ((c.month ?? 1) << 5) | (c.day ?? 1))
        return (time, day)
    }
}

/// zlib 原始 Deflate 流（windowBits 取负数，不带 zlib 头，zip 要求这种格式）
final class Deflater {
    private var stream = z_stream()

    init(level: Int32) throws {
        let status = deflateInit2_(&stream, level, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                                   Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw ZipError.deflateFailed }
    }

    deinit { deflateEnd(&stream) }

    func process(_ input: Data, finish: Bool) throws -> Data {
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        var source = input
        let count = source.count
        try source.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            stream.next_in = raw.bindMemory(to: Bytef.self).baseAddress
            stream.avail_in = uInt(count)
            repeat {
                let status: Int32 = buffer.withUnsafeMutableBufferPointer { b in
                    stream.next_out = b.baseAddress
                    stream.avail_out = uInt(b.count)
                    return deflate(&stream, finish ? Z_FINISH : Z_NO_FLUSH)
                }
                guard status != Z_STREAM_ERROR else { throw ZipError.deflateFailed }
                let produced = buffer.count - Int(stream.avail_out)
                if produced > 0 { output.append(buffer, count: produced) }
                if finish && status == Z_STREAM_END { break }
                // 不结束时，输出缓冲没写满说明输入已经消化完；结束时一直刷到 Z_STREAM_END
            } while finish || stream.avail_out == 0
        }
        stream.next_in = nil
        return output
    }
}

extension Data {
    mutating func le16(_ v: UInt16) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func le32(_ v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func le64(_ v: UInt64) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}
