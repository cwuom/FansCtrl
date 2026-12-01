// 生成 DMG 窗口背景：swift scripts/make-dmg-background.swift <输出 .tiff 路径>
// 输出 1x 与 2x 两种分辨率合并的 TIFF，访达在 Retina 屏上会自动用 2x。
// 布局数值要和 scripts/build-dmg.sh 里的窗口大小、图标位置保持一致。
import AppKit
import CoreGraphics

let width: CGFloat = 640
let height: CGFloat = 400
/// 图标中心（窗口内容坐标，左上为原点），与 build-dmg.sh 的 set position 一致
let appCenter = CGPoint(x: 170, y: 196)
let applicationsCenter = CGPoint(x: 470, y: 196)
let iconSize: CGFloat = 128

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// 和 App 图标同一组颜色：青绿 → 蓝 → 靛蓝
let teal = rgb(0x4FD1C5), blue = rgb(0x3B82F6), indigo = rgb(0x5B4FE0)

func draw(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    let ns = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ns
    let ctx = ns.cgContext
    // 翻转成左上原点，和访达的图标坐标一致
    ctx.translateBy(x: 0, y: height)
    ctx.scaleBy(x: 1, y: -1)
    let flipped = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.current = flipped

    // 底色：很浅的冷白，从左上到右下略带色温变化
    let base = NSGradient(colors: [rgb(0xF7F9FF), rgb(0xF1F5FB), rgb(0xF4F2FC)])!
    base.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)

    // 柔和光斑，给浅色背景一点层次
    func glow(_ center: CGPoint, _ radius: CGFloat, _ color: NSColor) {
        let g = NSGradient(colors: [color, color.withAlphaComponent(0)])!
        g.draw(fromCenter: center, radius: 0, toCenter: center, radius: radius, options: [])
    }
    glow(CGPoint(x: 60, y: 40), 260, teal.withAlphaComponent(0.20))
    glow(CGPoint(x: 600, y: 360), 300, indigo.withAlphaComponent(0.16))
    glow(CGPoint(x: 560, y: 30), 200, blue.withAlphaComponent(0.10))
    glow(CGPoint(x: 120, y: 380), 220, blue.withAlphaComponent(0.08))

    // 图标下方的浅色托盘，让两个图标在一条线上，也让文字标签有稳定的底色
    for c in [appCenter, applicationsCenter] {
        let plate = NSBezierPath(roundedRect: NSRect(x: c.x - 92, y: c.y - 86, width: 184, height: 196), xRadius: 28, yRadius: 28)
        NSColor.white.withAlphaComponent(0.55).setFill()
        plate.fill()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        plate.lineWidth = 1
        plate.stroke()
    }

    // 指向“应用程序”的箭头：渐变描边的弧线 + 圆润箭头
    let start = CGPoint(x: appCenter.x + iconSize / 2 + 34, y: appCenter.y - 4)
    let end = CGPoint(x: applicationsCenter.x - iconSize / 2 - 40, y: applicationsCenter.y - 4)
    let mid = CGPoint(x: (start.x + end.x) / 2, y: start.y - 26)
    let curve = CGMutablePath()
    curve.move(to: start)
    curve.addQuadCurve(to: end, control: mid)
    ctx.saveGState()
    ctx.addPath(curve)
    ctx.setLineWidth(5)
    ctx.setLineCap(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let stroke = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                            colors: [teal.cgColor, blue.cgColor, indigo.cgColor] as CFArray, locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(stroke, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
    // 箭头方向取曲线末端的切线
    let angle = atan2(end.y - mid.y, end.x - mid.x)
    let head = CGMutablePath()
    let len: CGFloat = 16, spread: CGFloat = 0.55
    head.move(to: CGPoint(x: end.x - len * cos(angle - spread), y: end.y - len * sin(angle - spread)))
    head.addLine(to: CGPoint(x: end.x + 3 * cos(angle), y: end.y + 3 * sin(angle)))
    head.addLine(to: CGPoint(x: end.x - len * cos(angle + spread), y: end.y - len * sin(angle + spread)))
    ctx.addPath(head)
    ctx.setStrokeColor(indigo.cgColor)
    ctx.setLineWidth(5)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    // 文案
    func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, y: CGFloat) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style,
            .kern: size > 14 ? 0.2 : 0,
        ]
        NSAttributedString(string: s, attributes: attrs).draw(in: NSRect(x: 0, y: y, width: width, height: size * 1.6))
    }
    text("拖到“应用程序”文件夹即可安装", size: 17, weight: .semibold, color: rgb(0x1E2440), y: 30)
    text("Drag MacSteward to Applications to install", size: 12, weight: .regular, color: rgb(0x5B6178), y: 56)
    text("首次打开被拦截时：系统设置 › 隐私与安全性 › 仍要打开", size: 11, weight: .regular, color: rgb(0x6B7088), y: 344)
    text("If macOS blocks the first launch: System Settings › Privacy & Security › Open Anyway", size: 10,
         weight: .regular, color: rgb(0x8A8FA3), y: 362)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Support/dmg-background.tiff"
let reps = [draw(scale: 1), draw(scale: 2)]
let image = NSImage(size: NSSize(width: width, height: height))
reps.forEach(image.addRepresentation)
guard let data = NSBitmapImageRep.tiffRepresentationOfImageReps(in: reps, using: .lzw, factor: 1) else {
    FileHandle.standardError.write(Data("无法生成 TIFF\n".utf8))
    exit(1)
}
try data.write(to: URL(fileURLWithPath: output))
print("已生成 \(output)")
