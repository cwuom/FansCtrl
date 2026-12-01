import Foundation
import Testing
@testable import FinderTools

/// 交叉审查发现的问题，每条一个回归测试
@Suite struct ReviewRegressionTests {
    @Test func dissolveKeepsADirectoryNamedDSStore() throws {
        let t = try TempDir()
        try t.file("box/.DS_Store/data.txt", "user data")
        try t.file("box/a.txt")
        _ = try FileOperations.dissolve(t.url.appendingPathComponent("box"))
        #expect(FileManager.default.fileExists(atPath: t.url.appendingPathComponent(".DS_Store/data.txt").path),
                "名为 .DS_Store 的文件夹要移出来，不能被删")
    }

    @Test(arguments: ["Ação e Promoção.pdf", "ÉÈ.txt", "São Paulo ção.doc", "Ñoño.txt"])
    func latinNamesAreNotRepaired(_ name: String) {
        #expect(MojibakeFixer.repaired(name) == nil)
    }

    @Test func zip64IsReservedFromDeflateBound() {
        // 不可压缩的数据压缩后会略大于原始大小，阈值必须按最坏情况算
        #expect(ZipArchiveWriter.needsZip64(size: 4_294_901_759))
        #expect(!ZipArchiveWriter.needsZip64(size: 4_000_000_000))
    }

    @Test func zipWriterNeverOverwrites() throws {
        let t = try TempDir()
        let existing = try t.file("x.zip", "keep me")
        #expect(throws: ZipError.self) { _ = try ZipArchiveWriter(url: existing) }
        #expect(try String(contentsOf: existing, encoding: .utf8) == "keep me")
    }

    @Test func publishPicksANewNameWhenTaken() throws {
        let t = try TempDir()
        try t.file("a.txt", "old")
        var calls = 0
        let dest = try FileOperations.publish(name: "a.txt", in: t.url) { url in
            calls += 1
            // 模拟查重之后名字被别人抢先占用
            if calls == 1 {
                try Data("racer".utf8).write(to: url)
                throw CocoaError(.fileWriteFileExists)
            }
            try Data("mine".utf8).write(to: url)
        }
        #expect(dest.lastPathComponent == "a 3.txt")
        #expect(try String(contentsOf: t.url.appendingPathComponent("a 2.txt"), encoding: .utf8) == "racer")
    }

    @Test func extractingASymlinkDoesNotTouchItsTarget() async throws {
        let t = try TempDir()
        let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let cp437 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))
        let garbled = String(data: "外部文件.txt".data(using: gbk)!, encoding: cp437)!
        let outside = try t.dir("outside")
        try t.file("outside/\(garbled)")
        let src = try t.dir("src")
        try FileManager.default.createSymbolicLink(at: src.appendingPathComponent("link"), withDestinationURL: outside)
        _ = try await ProcessRunner.run("/usr/bin/tar", ["-cf", "l.tar", "-C", src.path, "link"], cwd: t.url, timeout: 30)
        try FileManager.default.removeItem(at: src)
        _ = try await Archiver.extract(t.url.appendingPathComponent("l.tar"))
        #expect(try t.names("outside") == [garbled], "链接指向的外部文件不能被改名")
    }

    @Test func sevenZipRejectsItemsFromDifferentFolders() async throws {
        let t = try TempDir()
        let a = try t.file("one/a.txt"), b = try t.file("two/b.txt")
        await #expect(throws: ArchiverError.self) { _ = try await Archiver.sevenZip([a, b]) }
    }

    @Test func zipGivesDuplicateRootNamesDistinctEntries() async throws {
        let t = try TempDir()
        let a = try t.file("one/same.txt", "1"), b = try t.file("two/same.txt", "2")
        let zip = try Archiver.zip([a, b])
        let list = try await ProcessRunner.run("/usr/bin/tar", ["-tf", zip.path], timeout: 30)
        #expect(Set(list.stdout.split(separator: "\n").map(String.init)) == ["same.txt", "same 2.txt"])
    }

    @Test func moveOfSymlinkIsNotSkipped() throws {
        let t = try TempDir()
        let target = try t.file("dest/real.txt")
        let link = t.url.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let moved = try FileOperations.move([link], to: t.url.appendingPathComponent("dest"))
        #expect(moved.map(\.lastPathComponent) == ["link.txt"], "链接本身不在目标文件夹，应当移动")
    }
}
