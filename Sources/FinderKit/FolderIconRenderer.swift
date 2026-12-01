import AppKit

/// 用系统文件夹图标做底，按预设着色并在正面压印 SF Symbol，效果接近系统“下载”“文稿”文件夹。
public enum FolderIconRenderer {
    /// 系统默认文件夹的蓝色，用来给没有着色的预设算符号颜色
    static let systemFolderBlue = NSColor(srgbRed: 0.33, green: 0.68, blue: 0.94, alpha: 1)

    @MainActor
    public static func image(for preset: FolderIconPreset, size: CGFloat) -> NSImage {
        if let path = preset.imagePath, let custom = NSImage(contentsOfFile: path) {
            return resized(custom, to: size)
        }
        return render(colorHex: preset.colorHex, symbol: preset.symbol, size: size)
    }

    @MainActor
    public static func render(colorHex: String?, symbol: String?, size: CGFloat) -> NSImage {
        let tint = colorHex.flatMap(NSColor.init(hex:))
        let folder = NSWorkspace.shared.icon(for: .folder)
        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        return NSImage(size: rect.size, flipped: false) { _ in
            folder.draw(in: rect)
            if let tint {
                // 用“颜色”混合保留原图的明暗层次，再按文件夹轮廓裁剪
                tint.setFill()
                rect.fill(using: .color)
                folder.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1)
            }
            if let symbol, let glyph = glyphImage(symbol, size: size, color: glyphColor(for: tint)) {
                let w = glyph.size.width, h = glyph.size.height
                // 文件夹主体大约在图标下方 3/4，符号放在主体中部略偏下
                let center = NSPoint(x: size / 2, y: size * 0.43)
                let target = NSRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
                // 下方一像素白色描边，形成压印的立体感
                if let highlight = glyphImage(symbol, size: size, color: NSColor.white.withAlphaComponent(0.45)) {
                    highlight.draw(in: target.offsetBy(dx: 0, dy: -max(size / 256, 0.5)))
                }
                glyph.draw(in: target)
            }
            return true
        }
    }

    static func glyphColor(for tint: NSColor?) -> NSColor {
        let base = (tint ?? systemFolderBlue).usingColorSpace(.sRGB) ?? systemFolderBlue
        return (base.blended(withFraction: 0.38, of: .black) ?? base).withAlphaComponent(0.82)
    }

    @MainActor
    static func glyphImage(_ name: String, size: CGFloat, color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size * 0.3, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
            return nil
        }
        // 符号太宽时等比缩小，避免超出文件夹正面
        let maxWidth = size * 0.42
        guard symbol.size.width > maxWidth else { return symbol }
        let scale = maxWidth / symbol.size.width
        return resized(symbol, to: NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale))
    }

    @MainActor
    static func resized(_ image: NSImage, to size: CGFloat) -> NSImage {
        // 保持比例居中，非方形图片不被拉伸
        let s = image.size
        let scale = min(size / max(s.width, 1), size / max(s.height, 1))
        let w = s.width * scale, h = s.height * scale
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            image.draw(in: NSRect(x: (size - w) / 2, y: (size - h) / 2, width: w, height: h))
            return true
        }
    }

    @MainActor
    static func resized(_ image: NSImage, to size: NSSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
    }
}

extension NSColor {
    /// 解析 #RRGGBB
    public convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    public var hexString: String? {
        guard let c = usingColorSpace(.sRGB) else { return nil }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
}
