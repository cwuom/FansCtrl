import AppKit
import FinderKit
import ImageIO
import UniformTypeIdentifiers

public enum ImageConvertError: Error, LocalizedError {
    case unreadable(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let n): return String(localized: "无法读取图片：\(n)")
        case .writeFailed(let n): return String(localized: "无法写入：\(n)")
        }
    }
}

/// 图片格式转换和图标生成。结果放在原图旁边，从不覆盖原文件。
public enum ImageConverter {
    public static func convert(_ source: URL, to target: ImageTarget, quality: Double = 0.9) async throws -> URL {
        let image = try loadOriented(source)
        let dir = source.deletingLastPathComponent()
        let base = FileNaming.split(source.lastPathComponent).base
        switch target {
        case .jpeg:
            let dest = FileNaming.uniqueURL(in: dir, name: base + ".jpg")
            try write(flattened(image), type: .jpeg, to: dest, quality: quality, metadataFrom: source)
            return dest
        case .png:
            let dest = FileNaming.uniqueURL(in: dir, name: base + ".png")
            try write(image, type: .png, to: dest, quality: nil, metadataFrom: source)
            return dest
        case .heic:
            let dest = FileNaming.uniqueURL(in: dir, name: base + ".heic")
            try write(image, type: .heic, to: dest, quality: quality, metadataFrom: source)
            return dest
        case .webp:
            let dest = FileNaming.uniqueURL(in: dir, name: base + ".webp")
            try await writeWebP(image, to: dest, quality: quality)
            return dest
        case .icns:
            let dest = FileNaming.uniqueURL(in: dir, name: base + ".icns")
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("macsteward-\(UUID().uuidString).iconset")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try writeMacIconset(image, to: tmp)
            let r = try await ProcessRunner.run("/usr/bin/iconutil", ["-c", "icns", "-o", dest.path, tmp.path], timeout: 120)
            guard r.succeeded else { throw ImageConvertError.writeFailed(r.errorSummary) }
            return dest
        case .macIconset:
            let dest = FileNaming.uniqueURL(in: dir, name: base + ".iconset")
            try writeMacIconset(image, to: dest)
            return dest
        case .iosIconset:
            let dest = FileNaming.uniqueURL(in: dir, name: base + ".appiconset")
            try writeIOSIconset(image, to: dest)
            return dest
        }
    }

    // MARK: - 读取

    /// 按 EXIF 方向转正后的完整图像（只取第一帧）
    static func loadOriented(_ url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            throw ImageConvertError.unreadable(url.lastPathComponent)
        }
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw ImageConvertError.unreadable(url.lastPathComponent)
        }
        return image
    }

    // MARK: - 写入

    static func write(_ image: CGImage, type: UTType, to url: URL, quality: Double?, metadataFrom source: URL?) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ImageConvertError.writeFailed(url.lastPathComponent)
        }
        var props: [CFString: Any] = [:]
        // 保留拍摄信息等元数据；像素已经转正，方向统一改为 1
        if let source, let src = CGImageSourceCreateWithURL(source as CFURL, nil),
           let meta = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
                if let v = meta[key] { props[key] = v }
            }
        }
        props[kCGImagePropertyOrientation] = 1
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: url)
            throw ImageConvertError.writeFailed(url.lastPathComponent)
        }
    }

    /// 有损编码器可用时用它（照片体积小得多），否则用内置的无损编码器
    public static var lossyWebPEncoder: String? { ProcessRunner.locate(["cwebp", "magick"]) }

    static func writeWebP(_ image: CGImage, to url: URL, quality: Double) async throws {
        if let tool = lossyWebPEncoder {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("macsteward-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try write(image, type: .png, to: tmp, quality: nil, metadataFrom: nil)
            let q = String(Int(quality * 100))
            let args = tool.hasSuffix("cwebp") ? ["-quiet", "-q", q, "-metadata", "icc", tmp.path, "-o", url.path]
                : [tmp.path, "-quality", q, url.path]
            let r = try await ProcessRunner.run(tool, args, timeout: 300)
            if r.succeeded, FileManager.default.fileExists(atPath: url.path) { return }
        }
        let (w, h, pixels) = rgbaPixels(image)
        let data = try WebPEncoder.encodeLossless(width: w, height: h, rgba: pixels)
        try data.write(to: url)
    }

    /// 非预乘 RGBA8 像素（sRGB）
    static func rgbaPixels(_ image: CGImage) -> (Int, Int, [UInt8]) {
        let w = image.width, h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        // CGContext 只支持预乘 alpha，这里还原
        for i in stride(from: 0, to: buf.count, by: 4) {
            let a = Int(buf[i + 3])
            guard a > 0, a < 255 else { continue }
            for c in 0..<3 { buf[i + c] = UInt8(min(255, (Int(buf[i + c]) * 255 + a / 2) / a)) }
        }
        return (w, h, buf)
    }

    /// 铺白底（JPEG 不支持透明）
    static func flattened(_ image: CGImage, background: CGColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)) -> CGImage {
        guard image.alphaInfo != .none, image.alphaInfo != .noneSkipLast, image.alphaInfo != .noneSkipFirst else { return image }
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        ctx.setFillColor(background)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    /// 缩放到 side×side，非正方形居中留边
    static func square(_ image: CGImage, side: Int, background: CGColor? = nil) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        if let background {
            ctx.setFillColor(background)
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        let scale = min(Double(side) / Double(image.width), Double(side) / Double(image.height))
        let w = Double(image.width) * scale, h = Double(image.height) * scale
        ctx.draw(image, in: CGRect(x: (Double(side) - w) / 2, y: (Double(side) - h) / 2, width: w, height: h))
        return ctx.makeImage()
    }

    // MARK: - 图标集

    /// macOS iconset 的文件名和像素尺寸
    static let macIconSizes: [(String, Int)] = [16, 32, 128, 256, 512].flatMap { size in
        [("icon_\(size)x\(size).png", size), ("icon_\(size)x\(size)@2x.png", size * 2)]
    }

    static func writeMacIconset(_ image: CGImage, to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, px) in macIconSizes {
            guard let icon = square(image, side: px) else { throw ImageConvertError.writeFailed(name) }
            try write(icon, type: .png, to: dir.appendingPathComponent(name), quality: nil, metadataFrom: nil)
        }
    }

    struct IOSIcon {
        let idiom: String
        let points: Double
        let scale: Int
        var pixels: Int { Int((points * Double(scale)).rounded()) }
        var sizeText: String { points == points.rounded() ? "\(Int(points))x\(Int(points))" : "\(points)x\(points)" }
        var fileName: String { "Icon-\(idiom)-\(sizeText)@\(scale)x.png" }
    }

    static let iosIcons: [IOSIcon] = [
        .init(idiom: "iphone", points: 20, scale: 2), .init(idiom: "iphone", points: 20, scale: 3),
        .init(idiom: "iphone", points: 29, scale: 2), .init(idiom: "iphone", points: 29, scale: 3),
        .init(idiom: "iphone", points: 40, scale: 2), .init(idiom: "iphone", points: 40, scale: 3),
        .init(idiom: "iphone", points: 60, scale: 2), .init(idiom: "iphone", points: 60, scale: 3),
        .init(idiom: "ipad", points: 20, scale: 1), .init(idiom: "ipad", points: 20, scale: 2),
        .init(idiom: "ipad", points: 29, scale: 1), .init(idiom: "ipad", points: 29, scale: 2),
        .init(idiom: "ipad", points: 40, scale: 1), .init(idiom: "ipad", points: 40, scale: 2),
        .init(idiom: "ipad", points: 76, scale: 1), .init(idiom: "ipad", points: 76, scale: 2),
        .init(idiom: "ipad", points: 83.5, scale: 2),
        .init(idiom: "ios-marketing", points: 1024, scale: 1),
    ]

    /// Xcode 的 AppIcon.appiconset：全尺寸 PNG + Contents.json。iOS 图标不能有透明，统一铺白底
    static func writeIOSIconset(_ image: CGImage, to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        var entries: [[String: String]] = []
        var written = Set<String>()
        for icon in iosIcons {
            if written.insert(icon.fileName).inserted {
                guard let img = square(image, side: icon.pixels, background: white) else {
                    throw ImageConvertError.writeFailed(icon.fileName)
                }
                try write(flattened(img), type: .png, to: dir.appendingPathComponent(icon.fileName), quality: nil, metadataFrom: nil)
            }
            entries.append(["filename": icon.fileName, "idiom": icon.idiom, "scale": "\(icon.scale)x", "size": icon.sizeText])
        }
        let json: [String: Any] = ["images": entries, "info": ["author": "xcode", "version": 1]]
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: dir.appendingPathComponent("Contents.json"))
    }
}
