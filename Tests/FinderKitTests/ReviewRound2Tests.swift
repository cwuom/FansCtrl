import AppKit
import Foundation
import Testing
@testable import FinderKit
@testable import FinderTools

/// 第二轮交叉审查的回归测试
@Suite struct ReviewRound2Tests {
    @Test func requestsAreCheckedAgainstCurrentSettings() {
        var c = FinderConfig()
        #expect(c.allows(.tool(.copyPath)))
        #expect(!c.allows(.tool(.permanentDelete)), "默认关闭的工具即使收到请求也不执行")
        c.tools = c.tools.map { var t = $0; if t.id == "copyPath" { t.enabled = false }; return t }
        #expect(!c.allows(.tool(.copyPath)))
        #expect(!c.allows(.newFile("user.gone")), "已删除的模板")
        #expect(!c.allows(.copyTo("")), "拷贝到默认关闭")
        #expect(c.allows(.moveTo("")))
        c.enabled = false
        #expect(!c.allows(.moveTo("")), "总开关关闭后什么都不执行")
        #expect(c.allows(.openSettings))
    }

    @Test func unknownOptionDoesNotResetTheWholeList() throws {
        let json = #"{"defaultsRevision":4,"tools":[{"id":"copyPath","enabled":false,"option":"fromTheFuture"}],"openers":[{"id":"iterm","enabled":false,"mode":"splitPane"}]}"#
        let c = try JSONDecoder().decode(FinderConfig.self, from: Data(json.utf8))
        #expect(c.tool(.copyPath)?.enabled == false, "用户的开关保留")
        #expect(c.tool(.copyPath)?.option == .pathPOSIX)
        #expect(c.openers.first { $0.id == "iterm" }?.enabled == false)
    }

    @MainActor
    @Test func tagsOfDifferentMenusDoNotOverlap() {
        let config = FinderConfig()
        let nodes: [MenuNode] = [.item(MenuEntry(title: "a", icon: .none, action: .tool(.copyPath))),
                                 .item(MenuEntry(title: "b", icon: .none, action: .tool(.cut)))]
        let first = MenuRenderer(config: config, firstTag: 1)
        _ = first.menu(for: nodes, target: nil, action: #selector(NSObject.description))
        let second = MenuRenderer(config: config, firstTag: 1 + first.actions.count)
        _ = second.menu(for: nodes.reversed(), target: nil, action: #selector(NSObject.description))
        #expect(first.action(forTag: 2) == .tool(.cut))
        #expect(second.action(forTag: 2) == nil, "旧菜单的 tag 不会对上新菜单")
        #expect(second.action(forTag: 3) == .tool(.cut))
    }

    @Test func otherFolderStaysWhenPresetsAreEmpty() {
        var c = FinderConfig()
        c.sendToFolders = []
        let ctx = MenuContext(kind: .items, items: [MenuItemInfo(path: "/a/b.txt", isDirectory: false)], container: "/a",
                              runtime: RuntimeState())
        let titles = MenuBuilder.build(config: c, context: ctx, strings: MenuStrings.localized()).flatMap(\.outline)
        #expect(titles.contains { $0.contains(MenuStrings.localized()["menu.otherFolder"]) })
    }

    @Test func writeThenPublishNeverOverwrites() async throws {
        let t = try TempDir()
        let target = t.url.appendingPathComponent("out.png")
        let result = try await FileOperations.writeThenPublish(name: "out.png", in: t.url) { tmp in
            // 生成过程中别人抢先占了这个名字
            try Data("racer".utf8).write(to: target)
            try Data("mine".utf8).write(to: tmp)
        }
        #expect(result.lastPathComponent == "out 2.png")
        #expect(try String(contentsOf: target, encoding: .utf8) == "racer")
        #expect(try t.names().allSatisfy { !$0.hasPrefix(".macsteward-") }, "临时文件已改名")
    }

    @Test func failedWritesLeaveNothingBehind() async throws {
        let t = try TempDir()
        await #expect(throws: Error.self) {
            _ = try await FileOperations.writeThenPublish(name: "x.txt", in: t.url) { tmp in
                try Data("partial".utf8).write(to: tmp)
                throw CocoaError(.fileWriteUnknown)
            }
        }
        #expect(try t.names().isEmpty)
    }

    @Test func fileIdentityChangesWhenReplaced() throws {
        let t = try TempDir()
        let f = try t.file("a.txt", "1")
        let before = FileIdentity(f)
        #expect(before != nil && FileIdentity(f) == before)
        try FileManager.default.removeItem(at: f)
        try t.file("a.txt", "2")
        #expect(FileIdentity(f) != before, "同名新文件不是原来那个")
    }
}
