import AppKit

/// 把 MenuNode 树转成 NSMenu。访达扩展和 App 的备用菜单共用。
///
/// 访达会复制扩展返回的菜单，representedObject 不会保留，只能靠 tag 找回动作，
/// 所以返回的 actions 数组下标就是菜单项的 tag。
@MainActor
public final class MenuRenderer {
    public private(set) var actions: [ActionRef] = []
    /// 本菜单第一个菜单项的 tag。每个菜单用不重叠的 tag 区间，点击旧菜单时不会对上新菜单的动作
    public let firstTag: Int
    private let presets: [String: FolderIconPreset]
    private var cache: [String: NSImage] = [:]
    /// 访达会把扩展菜单里的图片当成普通位图显示（模板图不会自动反色），所以按当前外观自己上色
    private let dark: Bool

    public static let iconSize: CGFloat = 16

    public init(config: FinderConfig, firstTag: Int = 0, appearance: NSAppearance? = nil) {
        self.firstTag = firstTag
        presets = Dictionary(config.folderIcons.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let match = (appearance ?? NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing())
            .bestMatch(from: [.aqua, .darkAqua])
        dark = match == .darkAqua
    }

    public func menu(for nodes: [MenuNode], target: AnyObject?, action: Selector) -> NSMenu {
        actions = []
        return build(nodes, target: target, action: action)
    }

    private func build(_ nodes: [MenuNode], target: AnyObject?, action: Selector) -> NSMenu {
        let menu = NSMenu(title: "")
        menu.autoenablesItems = false
        for node in nodes {
            switch node {
            case .separator:
                menu.addItem(.separator())
            case .item(let entry):
                let item = NSMenuItem(title: entry.title, action: action, keyEquivalent: "")
                item.target = target
                item.tag = firstTag + actions.count
                item.image = image(for: entry.icon)
                item.isEnabled = true
                actions.append(entry.action)
                menu.addItem(item)
            case .submenu(let title, let icon, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.image = image(for: icon)
                item.submenu = build(children, target: target, action: action)
                menu.addItem(item)
            }
        }
        return menu
    }

    /// tag 属于本菜单时返回对应动作
    public func action(forTag tag: Int) -> ActionRef? {
        let i = tag - firstTag
        return actions.indices.contains(i) ? actions[i] : nil
    }

    public func image(for icon: MenuIcon) -> NSImage? {
        let key: String
        switch icon {
        case .none: return nil
        case .symbol(let s): key = "s:\(s)"
        case .app(let p): key = "a:\(p)"
        case .file(let p): key = "f:\(p)"
        case .folderPreset(let id): key = "p:\(id)"
        }
        if let hit = cache[key] { return hit }
        let made: NSImage?
        switch icon {
        case .none: made = nil
        case .symbol(let name): made = symbolImage(name)
        case .app(let path), .file(let path):
            made = FileManager.default.fileExists(atPath: path) ? sized(NSWorkspace.shared.icon(forFile: path)) : nil
        case .folderPreset(let id):
            made = presets[id].map { FolderIconRenderer.image(for: $0, size: Self.iconSize * 2) }.map(sized)
        }
        if let made { cache[key] = made }
        return made
    }

    private func sized(_ image: NSImage) -> NSImage {
        let side = Self.iconSize
        return ImageRaster.make(size: NSSize(width: side, height: side)) { rect in image.draw(in: rect) }
    }

    /// 单色符号画成位图，颜色接近菜单文字
    private func symbolImage(_ name: String) -> NSImage? {
        let color = dark ? NSColor(white: 0.92, alpha: 0.95) : NSColor(white: 0.12, alpha: 0.9)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(.init(paletteColors: [color]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
            return nil
        }
        let side = Self.iconSize
        let s = symbol.size
        let scale = min(side / max(s.width, 1), side / max(s.height, 1), 1)
        let w = s.width * scale, h = s.height * scale
        return ImageRaster.make(size: NSSize(width: side, height: side)) { _ in
            symbol.draw(in: NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
    }
}

/// 把绘制结果固定成位图。访达复制扩展菜单时要序列化图片，惰性绘制的 NSImage 传不过去
public enum ImageRaster {
    @MainActor
    public static func make(size: NSSize, scales: [CGFloat] = [1, 2], draw: (NSRect) -> Void) -> NSImage {
        let image = NSImage(size: size)
        for scale in scales {
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0
            ) else { continue }
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSGraphicsContext.current?.imageInterpolation = .high
            draw(NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        }
        return image
    }
}
