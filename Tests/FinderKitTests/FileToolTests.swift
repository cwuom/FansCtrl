import AppKit
import Foundation
import ImageIO
import Testing
@testable import FinderKit
@testable import FinderTools

/// 每个测试一个临时目录，结束时删除
final class TempDir {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("finderkit-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ name: String, _ content: String = "x") throws -> URL {
        let u = url.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: u)
        return u
    }

    func dir(_ name: String) throws -> URL {
        let u = url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func names(_ sub: String = "") throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent(sub).path).filter { $0 != ".DS_Store" }.sorted()
    }
}

@Suite struct FileNamingTests {
    @Test func splitsCompoundExtensions() {
        #expect(FileNaming.split("a.tar.gz") == ("a", "tar.gz"))
        #expect(FileNaming.split("report.final.docx") == ("report.final", "docx"))
        #expect(FileNaming.split(".zshrc") == (".zshrc", ""))
        #expect(FileNaming.split("README") == ("README", ""))
    }

    @Test func uniqueNamesFollowFinder() throws {
        let t = try TempDir()
        #expect(FileNaming.uniqueURL(in: t.url, name: "a.txt").lastPathComponent == "a.txt")
        try t.file("a.txt")
        #expect(FileNaming.uniqueURL(in: t.url, name: "a.txt").lastPathComponent == "a 2.txt")
        try t.file("a 2.txt")
        #expect(FileNaming.uniqueURL(in: t.url, name: "a.txt").lastPathComponent == "a 3.txt")
        #expect(FileNaming.uniqueURL(in: t.url, name: "a 2.txt").lastPathComponent == "a 3.txt", "不会变成 a 2 2")
        try t.file("x.tar.gz")
        #expect(FileNaming.uniqueURL(in: t.url, name: "x.tar.gz").lastPathComponent == "x 2.tar.gz")
    }

    @Test func sanitizesSeparators() {
        #expect(FileNaming.sanitized("a/b:c") == "a-b-c")
        #expect(FileNaming.sanitized("   ") == String(localized: "未命名"))
    }
}

@Suite struct MojibakeTests {
    static func garble(_ s: String, from: String.Encoding, as wrong: String.Encoding) -> String {
        String(data: s.data(using: from)!, encoding: wrong)!
    }

    static let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    static let cp437 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))

    @Test(arguments: ["中文报告.docx", "2024年度总结（终稿）.pptx", "照片 001.jpg", "新建文件夹"])
    func repairsGBKReadAsCP437(_ name: String) {
        #expect(MojibakeFixer.repaired(Self.garble(name, from: Self.gbk, as: Self.cp437)) == name)
    }

    @Test func repairsGBKReadAsLatin1() {
        let name = "项目资料.zip"
        #expect(MojibakeFixer.repaired(Self.garble(name, from: Self.gbk, as: .isoLatin1)) == name)
    }

    @Test func repairsUTF8ReadAsCP437() {
        let name = "中文目录"
        #expect(MojibakeFixer.repaired(Self.garble(name, from: .utf8, as: Self.cp437)) == name)
    }

    @Test(arguments: ["readme.md", "中文.txt", "Renée.pdf", "Crème brûlée.txt", "Zoë Söder", "naïve café"])
    func leavesNormalNamesAlone(_ name: String) {
        #expect(MojibakeFixer.repaired(name) == nil)
    }

    @Test func fixesTreeDeepestFirst() throws {
        let t = try TempDir()
        let garbledDir = Self.garble("资料", from: Self.gbk, as: Self.cp437)
        try t.file("\(garbledDir)/\(Self.garble("说明.txt", from: Self.gbk, as: Self.cp437))")
        let renamed = try MojibakeFixer.fix(urls: [t.url.appendingPathComponent(garbledDir)])
        #expect(renamed.count == 2)
        #expect(try t.names() == ["资料"])
        #expect(try t.names("资料") == ["说明.txt"])
    }
}

@Suite struct ZipWriterTests {
    @Test func writesUTF8NamesReadableByUnzip() async throws {
        let t = try TempDir()
        try t.file("项目/说明.txt", String(repeating: "压缩测试 ", count: 2000))
        try t.file("项目/sub/空.txt", "")
        try t.file("项目/.DS_Store", "junk")
        let zip = try Archiver.zip([t.url.appendingPathComponent("项目")])
        #expect(zip.lastPathComponent == "项目.zip")
        let test = try await ProcessRunner.run("/usr/bin/unzip", ["-t", zip.path], timeout: 30)
        #expect(test.succeeded, "\(test.stdout)\(test.stderr)")
        // zipinfo 会把 0x80–0x9F 的字节显示成问号，用遵守 UTF-8 标记的 libarchive 读文件名
        let list = try await ProcessRunner.run("/usr/bin/tar", ["-tf", zip.path], timeout: 30)
        let names = Set(list.stdout.split(separator: "\n").map { String($0).precomposedStringWithCanonicalMapping })
        #expect(names.contains("项目/说明.txt"), "\(names)")
        #expect(names.contains("项目/sub/空.txt"))
        #expect(!names.contains { $0.contains(".DS_Store") })
        // 通用标志位第 11 位（UTF-8）必须置位，Windows 才能正确显示中文
        let data = try Data(contentsOf: zip)
        let flags = UInt16(data[6]) | UInt16(data[7]) << 8
        #expect(flags & 0x0800 != 0)
    }

    @Test func multipleItemsGoIntoArchiveZip() throws {
        let t = try TempDir()
        let a = try t.file("a.txt"), b = try t.file("b.txt")
        let zip = try Archiver.zip([a, b])
        #expect(zip.lastPathComponent == String(localized: "归档") + ".zip")
    }
}

@Suite struct ArchiverTests {
    @Test func zipRoundTripPlacesSingleFolder() async throws {
        let t = try TempDir()
        try t.file("src/文档/a.txt", "hello")
        let zip = try Archiver.zip([t.url.appendingPathComponent("src/文档")])
        let out = try await Archiver.extract(zip)
        #expect(out.lastPathComponent == "文档 2", "已有同名文件夹时自动改名")
        #expect(try String(contentsOf: out.appendingPathComponent("a.txt"), encoding: .utf8) == "hello")
    }

    @Test func multipleTopLevelItemsGetAFolder() async throws {
        let t = try TempDir()
        let a = try t.file("a.txt"), b = try t.file("b.txt")
        let zip = try Archiver.zip([a, b])
        try FileManager.default.removeItem(at: a)
        try FileManager.default.removeItem(at: b)
        let out = try await Archiver.extract(zip)
        #expect(out.lastPathComponent == String(localized: "归档"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() == ["a.txt", "b.txt"])
        #expect(try t.names().filter { $0.hasPrefix(".") }.isEmpty, "临时目录已清理")
    }

    @Test func sevenZipRoundTrip() async throws {
        let t = try TempDir()
        try t.file("pack/x.txt", "seven")
        let archive = try await Archiver.sevenZip([t.url.appendingPathComponent("pack")])
        #expect(archive.pathExtension == "7z")
        try FileManager.default.removeItem(at: t.url.appendingPathComponent("pack"))
        let out = try await Archiver.extract(archive)
        #expect(try String(contentsOf: out.appendingPathComponent("x.txt"), encoding: .utf8) == "seven")
    }

    @Test func singleFileGzip() async throws {
        let t = try TempDir()
        let f = try t.file("log.txt", "plain gzip")
        _ = try await ProcessRunner.run("/usr/bin/gzip", [f.path], timeout: 30)
        let out = try await Archiver.extract(t.url.appendingPathComponent("log.txt.gz"))
        #expect(out.lastPathComponent == "log.txt")
        #expect(try String(contentsOf: out, encoding: .utf8) == "plain gzip")
    }

    @Test func tarGz() async throws {
        let t = try TempDir()
        try t.file("p/q.txt", "tgz")
        _ = try await ProcessRunner.run("/usr/bin/tar", ["-czf", "p.tar.gz", "p"], cwd: t.url, timeout: 30)
        try FileManager.default.removeItem(at: t.url.appendingPathComponent("p"))
        let out = try await Archiver.extract(t.url.appendingPathComponent("p.tar.gz"))
        #expect(out.lastPathComponent == "p")
    }
}

@Suite struct FileOperationTests {
    @Test func copyAndMoveNeverOverwrite() throws {
        let t = try TempDir()
        let a = try t.file("a.txt", "1")
        let dest = try t.dir("dest")
        try t.file("dest/a.txt", "old")
        let copied = try FileOperations.copy([a], to: dest)
        #expect(copied.map(\.lastPathComponent) == ["a 2.txt"])
        #expect(try String(contentsOf: dest.appendingPathComponent("a.txt"), encoding: .utf8) == "old")
        let moved = try FileOperations.move([a], to: dest)
        #expect(moved.map(\.lastPathComponent) == ["a 3.txt"])
        #expect(!FileManager.default.fileExists(atPath: a.path))
    }

    @Test func refusesMovingIntoItself() throws {
        let t = try TempDir()
        let d = try t.dir("d")
        let inner = try t.dir("d/inner")
        #expect(throws: FileOperationError.self) { try FileOperations.move([d], to: inner) }
        #expect(throws: FileOperationError.self) { try FileOperations.copy([d], to: inner) }
        #expect(try FileOperations.move([inner], to: d).isEmpty, "已经在目标里的跳过")
    }

    @Test func dissolveMovesContentsUp() throws {
        let t = try TempDir()
        try t.file("box/a.txt")
        try t.file("box/b.txt")
        try t.file("a.txt", "existing")
        let moved = try FileOperations.dissolve(t.url.appendingPathComponent("box"))
        #expect(moved.count == 2)
        #expect(try t.names() == ["a 2.txt", "a.txt", "b.txt"])
    }

    @Test func newFolderWithName() throws {
        let t = try TempDir()
        let f = try t.file("photo.jpg")
        let folders = try FileOperations.newFolderWithName([f])
        #expect(folders.map(\.lastPathComponent) == ["photo"])
        #expect(try t.names("photo") == ["photo.jpg"])
    }

    @Test func hideLockAndExtension() throws {
        let t = try TempDir()
        let f = try t.file("s.txt")
        try FileOperations.setHidden([f], hidden: true)
        #expect(try f.resourceValues(forKeys: [.isHiddenKey]).isHidden == true)
        try FileOperations.setLocked([f], locked: true)
        #expect((try FileManager.default.attributesOfItem(atPath: f.path)[.immutable] as? Bool) == true)
        try FileOperations.setLocked([f], locked: false)
        try FileOperations.toggleExtensionHidden([f])
        var fresh = URL(fileURLWithPath: f.path)
        fresh.removeAllCachedResourceValues()
        #expect(try fresh.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension == true)
    }

    @Test func permanentDeleteRemovesLockedFiles() throws {
        let t = try TempDir()
        let f = try t.file("gone.txt")
        try FileOperations.setLocked([f], locked: true)
        try FileOperations.deletePermanently([f])
        #expect(!FileManager.default.fileExists(atPath: f.path))
    }

    @Test func grantWriteFixesOwnFiles() throws {
        let t = try TempDir()
        let f = try t.file("ro.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: f.path)
        #expect(FileOperations.grantWrite([f]).isEmpty)
        #expect(FileManager.default.isWritableFile(atPath: f.path))
    }

    @Test func aliasPointsToOriginal() throws {
        let t = try TempDir()
        let f = try t.file("target.txt")
        let alias = try FileOperations.makeAlias(to: f, in: try t.dir("desk"))
        let resolved = try URL(resolvingAliasFileAt: alias)
        #expect(resolved.resolvingSymlinksInPath().path == f.resolvingSymlinksInPath().path)
    }
}

@Suite struct TemplateTests {
    @MainActor
    @Test(arguments: ["docx", "xlsx", "pptx"])
    func officeDocumentsAreValidPackages(_ ext: String) async throws {
        let t = try TempDir()
        let item = TemplateItem(id: ext, enabled: true, fileExtension: ext)
        let url = try await TemplateFactory.create(template: item, in: t.url)
        #expect(url.lastPathComponent == String(localized: "未命名") + ".\(ext)")
        let r = try await ProcessRunner.run("/usr/bin/unzip", ["-t", url.path], timeout: 30)
        #expect(r.succeeded)
        let list = try await ProcessRunner.run("/usr/bin/zipinfo", ["-1", url.path], timeout: 30)
        #expect(list.stdout.hasPrefix("[Content_Types].xml"), "内容类型清单放在第一个")
        // 每个 XML 部件都必须是格式良好的 XML
        let dir = try t.dir("x-\(ext)")
        _ = try await ProcessRunner.run("/usr/bin/ditto", ["-x", "-k", url.path, dir.path], timeout: 30)
        let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        while let f = e?.nextObject() as? URL {
            guard ["xml", "rels"].contains(f.pathExtension) else { continue }
            #expect((try? XMLDocument(contentsOf: f)) != nil, "\(f.lastPathComponent) 不是合法 XML")
        }
    }

    @MainActor
    @Test func customNameKeepsItsExtension() async throws {
        let t = try TempDir()
        let custom = TemplateItem(id: BuiltinTemplate.customID, enabled: true, fileExtension: "")
        #expect(try await TemplateFactory.create(template: custom, named: "notes.md", in: t.url).lastPathComponent == "notes.md")
        let txt = TemplateItem(id: "txt", enabled: true, fileExtension: "txt")
        #expect(try await TemplateFactory.create(template: txt, named: "todo", in: t.url).lastPathComponent == "todo.txt")
        let again = try await TemplateFactory.create(template: txt, named: "todo", in: t.url)
        #expect(again.lastPathComponent == "todo 2.txt")
    }

    @MainActor
    @Test func scriptsAreExecutableAndImagesReadable() async throws {
        let t = try TempDir()
        let sh = try await TemplateFactory.create(template: TemplateItem(id: "sh", enabled: true, fileExtension: "sh"), in: t.url)
        #expect(FileManager.default.isExecutableFile(atPath: sh.path))
        let psd = try await TemplateFactory.create(template: TemplateItem(id: "psd", enabled: true, fileExtension: "psd"), in: t.url)
        #expect(CGImageSourceCreateWithURL(psd as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } != nil)
        let ai = try await TemplateFactory.create(template: TemplateItem(id: "ai", enabled: true, fileExtension: "ai"), in: t.url)
        #expect(CGPDFDocument(ai as CFURL)?.numberOfPages == 1)
    }
}

@Suite struct ImageTests {
    /// 带透明渐变的测试图
    static func makePNG(in dir: URL, width: Int = 37, height: Int = 23, alpha: Bool = true) throws -> URL {
        var px = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let o = (y * width + x) * 4
                px[o] = UInt8((x * 7) & 0xFF)
                px[o + 1] = UInt8((y * 11) & 0xFF)
                px[o + 2] = UInt8((x * y) & 0xFF)
                px[o + 3] = alpha ? (x % 3 == 0 ? 0 : 255) : 255
            }
        }
        let provider = CGDataProvider(data: Data(px) as CFData)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
                            decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let url = dir.appendingPathComponent("pic.png")
        try ImageConverter.write(image, type: .png, to: url, quality: nil, metadataFrom: nil)
        return url
    }

    @Test func webpIsLosslessAndDecodable() throws {
        let t = try TempDir()
        let png = try Self.makePNG(in: t.url)
        let source = try ImageConverter.loadOriented(png)
        let (w, h, px) = ImageConverter.rgbaPixels(source)
        let data = try WebPEncoder.encodeLossless(width: w, height: h, rgba: px)
        let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil), "ImageIO 能解码")
        let (dw, dh, dpx) = ImageConverter.rgbaPixels(decoded)
        #expect(dw == w && dh == h)
        // 不透明像素逐字节相同；全透明像素颜色没有意义，只比较 alpha
        var mismatches = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            if px[i + 3] == 255 {
                if px[i..<i + 4] != dpx[i..<i + 4] { mismatches += 1 }
            } else if dpx[i + 3] != px[i + 3] {
                mismatches += 1
            }
        }
        #expect(mismatches == 0)
    }

    @Test func webpHandlesFlatAndNoisyImages() throws {
        // 纯色图（全部简单码）和噪声图（码长接近上限）都要能解码
        for kind in 0..<2 {
            let w = 64, h = 48
            var px = [UInt8](repeating: 0, count: w * h * 4)
            var seed: UInt32 = 12345
            for i in 0..<(w * h) {
                seed = seed &* 1_103_515_245 &+ 12345
                px[i * 4] = kind == 0 ? 10 : UInt8(truncatingIfNeeded: seed >> 16)
                px[i * 4 + 1] = kind == 0 ? 200 : UInt8(truncatingIfNeeded: seed >> 8)
                px[i * 4 + 2] = kind == 0 ? 30 : UInt8(truncatingIfNeeded: seed >> 24)
                px[i * 4 + 3] = 255
            }
            let data = try WebPEncoder.encodeLossless(width: w, height: h, rgba: px)
            let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
            #expect(ImageConverter.rgbaPixels(img).2 == px)
        }
    }

    @Test func convertsToEveryTarget() async throws {
        let t = try TempDir()
        let png = try Self.makePNG(in: t.url, width: 300, height: 200)
        for target in ImageTarget.allCases where target != .png {
            let out = try await ImageConverter.convert(png, to: target)
            #expect(FileManager.default.fileExists(atPath: out.path), "\(target)")
        }
        #expect(try t.names("pic.iconset").count == 10)
        let ios = try t.names("pic.appiconset")
        #expect(ios.contains("Contents.json") && ios.contains("Icon-ios-marketing-1024x1024@1x.png"))
        let jpgSrc = CGImageSourceCreateWithURL(t.url.appendingPathComponent("pic.jpg") as CFURL, nil)
        #expect(jpgSrc.flatMap { CGImageSourceGetType($0) as String? } == "public.jpeg")
        let again = try await ImageConverter.convert(png, to: .jpeg)
        #expect(again.lastPathComponent == "pic 2.jpg", "不覆盖已有结果")
    }
}

@Suite struct InfoTests {
    @Test func permissionsAndHashes() async throws {
        #expect(FileInfoReader.permissionString(0o755, isDirectory: true) == "drwxr-xr-x (755)")
        let t = try TempDir()
        let f = try t.file("h.txt", "abc")
        let h = try await FileInfoReader.hashes(f)
        #expect(h.md5 == "900150983cd24fb0d6963f7d28e17f72")
        #expect(h.sha256 == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func diskScanSortsBySize() async throws {
        let t = try TempDir()
        try t.file("big/a.bin", String(repeating: "x", count: 200_000))
        try t.file("small.txt", "y")
        let items = await DiskScanner.scan(t.url)
        #expect(items.first?.name == "big")
        #expect(items.first?.fileCount == 1)
    }
}
