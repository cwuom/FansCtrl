import Foundation

/// WebP 无损（VP8L）编码器。
///
/// ImageIO 能读 WebP 但不能写，系统里也没有 cwebp。这里实现规范的一个子集：
/// “减绿色”+“预测”两种变换，加按通道的哈夫曼编码，不做 LZ77 回溯。压缩率不如 cwebp，
/// 但结果是标准 WebP，任何解码器都能读，且完全无损。
public enum WebPEncoder {
    public enum EncodeError: Error { case invalidSize }

    /// 预测块大小为 2^blockBits 像素，每块选一种预测模式
    static let blockBits = 5
    /// 用到的预测模式：1 左、2 上、7 左上平均、11 Select。避开用到右上像素的模式，省去最右一列的特殊规则
    static let modes: [UInt32] = [1, 2, 7, 11]

    /// rgba：非预乘、逐行排列的 RGBA8 像素
    public static func encodeLossless(width: Int, height: Int, rgba: [UInt8]) throws -> Data {
        guard (1...16384).contains(width), (1...16384).contains(height), rgba.count == width * height * 4 else {
            throw EncodeError.invalidSize
        }
        let count = width * height
        // 打包成 ARGB（与规范的像素布局一致），同时做减绿色变换：红蓝通道存与绿色的差
        var argb = [UInt32](repeating: 0, count: count)
        var alphaUsed = false
        rgba.withUnsafeBufferPointer { src in
            argb.withUnsafeMutableBufferPointer { dst in
                for i in 0..<count {
                    let o = i * 4
                    let g = src[o + 1]
                    let a = src[o + 3]
                    if a != 255 { alphaUsed = true }
                    dst[i] = UInt32(a) << 24 | UInt32(src[o] &- g) << 16 | UInt32(g) << 8 | UInt32(src[o + 2] &- g)
                }
            }
        }

        // 预测变换：每块选残差最小的模式（隔点采样估算），残差集中在 0 附近，哈夫曼编码更短
        let bw = (width + (1 << blockBits) - 1) >> blockBits
        let bh = (height + (1 << blockBits) - 1) >> blockBits
        var blockModes = [UInt32](repeating: 1, count: bw * bh)
        var residuals = [UInt32](repeating: 0, count: count)
        argb.withUnsafeBufferPointer { px in
            blockModes.withUnsafeMutableBufferPointer { bm in
                for by in 0..<bh {
                    for bx in 0..<bw {
                        var best: UInt32 = 1, bestCost = Int.max
                        let y0 = by << blockBits, y1 = min((by + 1) << blockBits, height)
                        let x0 = bx << blockBits, x1 = min((bx + 1) << blockBits, width)
                        for mode in modes {
                            var cost = 0
                            var y = y0
                            while y < y1 {
                                var x = x0
                                while x < x1 {
                                    let i = y * width + x
                                    cost += pixelCost(sub(px[i], predict(mode, x, y, width, px)))
                                    x += 2
                                }
                                y += 2
                            }
                            if cost < bestCost { bestCost = cost; best = mode }
                        }
                        bm[by * bw + bx] = best
                    }
                }
            }
            residuals.withUnsafeMutableBufferPointer { res in
                blockModes.withUnsafeBufferPointer { bm in
                    for y in 0..<height {
                        let row = (y >> blockBits) * bw
                        for x in 0..<width {
                            let i = y * width + x
                            res[i] = sub(px[i], predict(bm[row + (x >> blockBits)], x, y, width, px))
                        }
                    }
                }
            }
        }

        var w = BitWriter()
        w.reserve(count * 2)
        w.write(0x2F, 8) // 签名
        w.write(UInt32(width - 1), 14)
        w.write(UInt32(height - 1), 14)
        w.write(alphaUsed ? 1 : 0, 1)
        w.write(0, 3) // 版本
        // 变换按编码顺序写入，解码时逆序还原：先减绿色，再预测
        w.write(1, 1); w.write(2, 2) // SUBTRACT_GREEN
        w.write(1, 1); w.write(0, 2) // PREDICTOR
        w.write(UInt32(blockBits - 2), 3)
        // 预测模式图：模式放在绿色通道
        writeImage(blockModes.map { 0xFF00_0000 | $0 << 8 }, isMain: false, writer: &w)
        w.write(0, 1) // 没有更多变换
        writeImage(residuals, isMain: true, writer: &w)

        var payload = w.finish()
        let chunkSize = payload.count
        if payload.count % 2 == 1 { payload.append(0) }

        var out = Data()
        out.append(contentsOf: Array("RIFF".utf8))
        out.le32(UInt32(4 + 8 + payload.count))
        out.append(contentsOf: Array("WEBPVP8L".utf8))
        out.le32(UInt32(chunkSize))
        out.append(contentsOf: payload)
        return out
    }

    /// 熵编码图像：主图像多一个“元前缀码”标志位，子图像（预测模式图）没有
    static func writeImage(_ pixels: [UInt32], isMain: Bool, writer w: inout BitWriter) {
        w.write(0, 1) // 不用颜色缓存
        if isMain { w.write(0, 1) } // 不用元前缀码（整张图共用一组编码）
        var hg = [Int](repeating: 0, count: 280), hr = [Int](repeating: 0, count: 256)
        var hb = [Int](repeating: 0, count: 256), ha = [Int](repeating: 0, count: 256)
        for p in pixels {
            hg[Int(p >> 8 & 0xFF)] += 1
            hr[Int(p >> 16 & 0xFF)] += 1
            hb[Int(p & 0xFF)] += 1
            ha[Int(p >> 24)] += 1
        }
        let greenCode = PrefixCode(histogram: hg, writer: &w)
        let redCode = PrefixCode(histogram: hr, writer: &w)
        let blueCode = PrefixCode(histogram: hb, writer: &w)
        let alphaCode = PrefixCode(histogram: ha, writer: &w)
        _ = PrefixCode(histogram: [Int](repeating: 0, count: 40), writer: &w) // 距离码：不做回溯，用不到
        for p in pixels {
            greenCode.emit(Int(p >> 8 & 0xFF), &w)
            redCode.emit(Int(p >> 16 & 0xFF), &w)
            blueCode.emit(Int(p & 0xFF), &w)
            alphaCode.emit(Int(p >> 24), &w)
        }
    }

    /// 逐通道相减（模 256），与 libwebp 的 VP8LSubPixels 相同
    @inline(__always)
    static func sub(_ a: UInt32, _ b: UInt32) -> UInt32 {
        let ag = 0x00FF_00FF &+ (a & 0xFF00_FF00) &- (b & 0xFF00_FF00)
        let rb = 0xFF00_FF00 &+ (a & 0x00FF_00FF) &- (b & 0x00FF_00FF)
        return (ag & 0xFF00_FF00) | (rb & 0x00FF_00FF)
    }

    /// 残差越接近 0（或 256）代价越小
    @inline(__always)
    static func pixelCost(_ v: UInt32) -> Int {
        @inline(__always) func c(_ x: UInt32) -> Int { let b = Int(x & 0xFF); return b < 128 ? b : 256 - b }
        return c(v) + c(v >> 8) + c(v >> 16) + c(v >> 24)
    }

    @inline(__always)
    static func average2(_ a: UInt32, _ b: UInt32) -> UInt32 {
        (((a ^ b) & 0xFEFE_FEFE) >> 1) &+ (a & b)
    }

    /// 规范里的预测器：左上角固定预测为不透明黑，第一行用左像素，第一列用上像素
    @inline(__always)
    static func predict(_ mode: UInt32, _ x: Int, _ y: Int, _ width: Int, _ px: UnsafeBufferPointer<UInt32>) -> UInt32 {
        let i = y * width + x
        if y == 0 { return x == 0 ? 0xFF00_0000 : px[i - 1] }
        if x == 0 { return px[i - width] }
        let l = px[i - 1], t = px[i - width]
        switch mode {
        case 1: return l
        case 2: return t
        case 7: return average2(l, t)
        default: // 11 Select：选离 L+T-TL 更近的那个
            let tl = px[i - width - 1]
            var distL = 0, distT = 0
            for shift in stride(from: 0, to: 32, by: 8) {
                let lc = Int(l >> UInt32(shift) & 0xFF), tc = Int(t >> UInt32(shift) & 0xFF), tlc = Int(tl >> UInt32(shift) & 0xFF)
                let p = lc + tc - tlc
                distL += abs(p - lc)
                distT += abs(p - tc)
            }
            return distL < distT ? l : t
        }
    }

}

/// 低位在前的位写入器（VP8L 的位序）
struct BitWriter {
    private(set) var bytes: [UInt8] = []
    private var acc: UInt64 = 0
    private var used = 0

    mutating func reserve(_ n: Int) { bytes.reserveCapacity(n) }

    @inline(__always)
    mutating func write(_ value: UInt32, _ n: Int) {
        guard n > 0 else { return }
        acc |= UInt64(value) << UInt64(used)
        used += n
        while used >= 8 {
            bytes.append(UInt8(truncatingIfNeeded: acc))
            acc >>= 8
            used -= 8
        }
    }

    mutating func finish() -> [UInt8] {
        if used > 0 { bytes.append(UInt8(truncatingIfNeeded: acc)) }
        acc = 0
        used = 0
        return bytes
    }
}

/// 一个前缀码：生成时就把编码描述写进码流，之后用 emit 写符号
struct PrefixCode {
    private var codes: [UInt32]
    private var lengths: [Int]

    /// 码长码的写入顺序（规范 kCodeLengthCodeOrder）
    static let codeLengthOrder = [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]

    init(histogram: [Int], writer w: inout BitWriter) {
        let size = histogram.count
        let used = histogram.indices.filter { histogram[$0] > 0 }
        codes = [UInt32](repeating: 0, count: size)
        lengths = [Int](repeating: 0, count: size)

        // 不超过两个符号且都小于 256：用“简单码”，一个符号时不占位
        if used.count <= 2, used.allSatisfy({ $0 < 256 }) {
            let symbols = used.isEmpty ? [0] : used
            w.write(1, 1)
            w.write(UInt32(symbols.count - 1), 1)
            if symbols[0] < 2 {
                w.write(0, 1); w.write(UInt32(symbols[0]), 1)
            } else {
                w.write(1, 1); w.write(UInt32(symbols[0]), 8)
            }
            if symbols.count == 2 {
                w.write(UInt32(symbols[1]), 8)
                // 两个码长都是 1，按规范的规范码分配：较小的符号是 0
                lengths[symbols[0]] = 1; lengths[symbols[1]] = 1
                codes[symbols[0]] = 0; codes[symbols[1]] = 1
            }
            return
        }

        lengths = Huffman.lengths(histogram, maxBits: 15)
        codes = Huffman.canonicalCodes(lengths)

        w.write(0, 1) // 普通码
        var clHistogram = [Int](repeating: 0, count: 19)
        for l in lengths { clHistogram[l] += 1 }
        var clLengths = Huffman.lengths(clHistogram, maxBits: 7)
        let clUsed = clHistogram.indices.filter { clHistogram[$0] > 0 }
        let singleCL = clUsed.count == 1
        if singleCL { clLengths[clUsed[0]] = 1 }
        let clCodes = Huffman.canonicalCodes(clLengths)

        var numCodes = 4
        for (i, sym) in Self.codeLengthOrder.enumerated() where clLengths[sym] != 0 { numCodes = max(numCodes, i + 1) }
        w.write(UInt32(numCodes - 4), 4)
        for i in 0..<numCodes { w.write(UInt32(clLengths[Self.codeLengthOrder[i]]), 3) }
        w.write(0, 1) // 不限制 max_symbol，逐个写出全部符号的码长
        for l in lengths where !singleCL {
            // 码长码只有一个符号时解码器不读任何位
            w.write(clCodes[l], clLengths[l])
        }
    }

    @inline(__always)
    func emit(_ symbol: Int, _ w: inout BitWriter) {
        w.write(codes[symbol], lengths[symbol])
    }
}

enum Huffman {
    /// 限长哈夫曼码长。超长时把频次减半（保持非零）重算，直到满足上限
    static func lengths(_ histogram: [Int], maxBits: Int) -> [Int] {
        var counts = histogram
        while true {
            let l = plain(counts)
            if (l.max() ?? 0) <= maxBits { return l }
            counts = counts.map { $0 == 0 ? 0 : ($0 >> 1) | 1 }
        }
    }

    static func plain(_ counts: [Int]) -> [Int] {
        var lengths = [Int](repeating: 0, count: counts.count)
        let used = counts.indices.filter { counts[$0] > 0 }
        if used.isEmpty { return lengths }
        if used.count == 1 { lengths[used[0]] = 1; return lengths }
        // 节点：weight、parent；叶子在前，内部节点追加在后
        var weight = used.map { counts[$0] }
        var parent = [Int](repeating: -1, count: used.count)
        var active = Array(0..<used.count)
        while active.count > 1 {
            active.sort { weight[$0] != weight[$1] ? weight[$0] < weight[$1] : $0 < $1 }
            let x = active.removeFirst(), y = active.removeFirst()
            let node = weight.count
            weight.append(weight[x] + weight[y])
            parent.append(-1)
            parent[x] = node
            parent[y] = node
            active.append(node)
        }
        for (leaf, symbol) in used.enumerated() {
            var depth = 0, n = leaf
            while parent[n] != -1 { n = parent[n]; depth += 1 }
            lengths[symbol] = depth
        }
        return lengths
    }

    /// 规范哈夫曼码（与 DEFLATE 相同的分配方式），再把位序反转以便低位在前写入
    static func canonicalCodes(_ lengths: [Int]) -> [UInt32] {
        let maxLen = lengths.max() ?? 0
        guard maxLen > 0 else { return [UInt32](repeating: 0, count: lengths.count) }
        var blCount = [Int](repeating: 0, count: maxLen + 1)
        for l in lengths where l > 0 { blCount[l] += 1 }
        var next = [UInt32](repeating: 0, count: maxLen + 1)
        var code: UInt32 = 0
        for bits in 1...maxLen {
            code = (code + UInt32(blCount[bits - 1])) << 1
            next[bits] = code
        }
        var codes = [UInt32](repeating: 0, count: lengths.count)
        for (i, l) in lengths.enumerated() where l > 0 {
            codes[i] = reverse(next[l], l)
            next[l] += 1
        }
        return codes
    }

    static func reverse(_ v: UInt32, _ n: Int) -> UInt32 {
        var r: UInt32 = 0, x = v
        for _ in 0..<n { r = (r << 1) | (x & 1); x >>= 1 }
        return r
    }
}
