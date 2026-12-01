import Foundation
import Testing
@testable import FinderKit

@Suite struct FinderConfigTests {
    @Test func roundTripKeepsEverything() throws {
        var c = FinderConfig()
        c.groupTools = true
        c.newFile.templates[1].inMainMenu = true
        c.tools[0].title = "简介"
        let data = try JSONEncoder().encode(c)
        #expect(try JSONDecoder().decode(FinderConfig.self, from: data) == c)
    }

    @Test func unknownAndMissingItemsAreMerged() throws {
        let json = """
        {"defaultsRevision":4,"tools":[{"id":"copyPath","enabled":false},{"id":"fromTheFuture","enabled":true}],
         "openers":[{"id":"vscode","enabled":false,"mode":"newTab"}],
         "newFile":{"templates":[{"id":"md","enabled":false,"inMainMenu":true,"fileExtension":"md"}]}}
        """
        let c = try JSONDecoder().decode(FinderConfig.self, from: Data(json.utf8))
        #expect(c.tools.first?.id == "copyPath", "用户的顺序保留")
        #expect(c.tools.first?.enabled == false)
        #expect(!c.tools.contains { $0.id == "fromTheFuture" }, "不认识的动作丢掉")
        #expect(Set(c.tools.map(\.id)) == Set(ToolID.allCases.map(\.rawValue)), "新动作补齐")
        #expect(c.openers.first { $0.id == "vscode" }?.mode == .standard, "不支持的模式回到默认")
        #expect(c.newFile.templates.first?.id == "md")
        #expect(c.newFile.templates.count == BuiltinTemplate.all.count)
    }

    @Test func corruptFieldFallsBackAlone() throws {
        let json = #"{"showIcons":"yes","groupTools":true,"scope":"nowhere"}"#
        let c = try JSONDecoder().decode(FinderConfig.self, from: Data(json.utf8))
        #expect(c.showIcons, "类型不对的字段回到默认")
        #expect(c.groupTools, "其他字段不受影响")
        #expect(c.scope == .everywhere)
    }

    @Test func toolOptionsAreValidated() throws {
        let json = #"{"tools":[{"id":"copyPath","enabled":true,"option":"deleteDirectly"}]}"#
        let c = try JSONDecoder().decode(FinderConfig.self, from: Data(json.utf8))
        #expect(c.tool(.copyPath)?.option == .pathPOSIX)
        #expect(c.tool(.permanentDelete)?.option == .confirmFirst)
    }

    @Test func oldConfigsGetTheLeanDefaults() throws {
        let json = #"{"tools":[{"id":"lock","enabled":true},{"id":"copyPath","enabled":true,"title":"路径"}],"groupOpeners":false,"copyToEnabled":true}"#
        let c = try JSONDecoder().decode(FinderConfig.self, from: Data(json.utf8))
        #expect(c.defaultsRevision == FinderConfig.currentDefaultsRevision)
        #expect(c.tool(.lock)?.enabled == false)
        #expect(c.tool(.copyPath)?.title == "路径", "改名保留")
        #expect(c.groupOpeners && c.groupTools && !c.copyToEnabled && !c.favoritesEnabled)
        // 新版本保存过的配置不再被重置
        var mine = c
        mine.groupOpeners = false
        let again = try JSONDecoder().decode(FinderConfig.self, from: JSONEncoder().encode(mine))
        #expect(!again.groupOpeners)
    }

    @Test func defaultFileMenuIsShort() {
        var r = RuntimeState()
        r.openerPaths = Dictionary(uniqueKeysWithValues: BuiltinOpener.all.map { ($0.id, "/Applications/\($0.id).app") })
        let ctx = MenuContext(kind: .items, items: [MenuItemInfo(path: "/a/b.txt", isDirectory: false)], container: "/a", runtime: r)
        let top = MenuBuilder.build(config: FinderConfig(), context: ctx, strings: MenuStrings.localized()).filter { $0 != .separator }
        #expect(top.count <= 4, "选中普通文件时第一层不超过 4 项，实际 \(top.count)")
    }

    @Test func monitoredPathsFollowScope() {
        var c = FinderConfig()
        #expect(c.monitoredPaths(home: "/Users/me") == ["/", "/Volumes"])
        c.scope = .home
        #expect(c.monitoredPaths(home: "/Users/me") == ["/Users/me"])
        c.scope = .custom
        c.customScopePaths = ["~/Code", "/opt"]
        #expect(c.monitoredPaths(home: "/Users/me") == ["/Users/me/Code", "/opt"])
        c.customScopePaths = []
        #expect(c.monitoredPaths(home: "/Users/me") == ["/Users/me"], "自定义为空时不至于整个菜单消失")
    }

    @Test func pathFormatting() {
        #expect(PathFormat.abbreviateTilde("/Users/me/a b", home: "/Users/me") == "~/a b")
        #expect(PathFormat.abbreviateTilde("/Users/meow", home: "/Users/me") == "/Users/meow")
        #expect(PathFormat.shellQuoted("it's") == #"'it'\''s'"#)
    }

    @Test func ipcPayloadRoundTrip() throws {
        let p = FinderPayload(config: FinderConfig(), strings: MenuStrings.localized(), runtime: RuntimeState())
        let json = try #require(FinderIPC.encode(p))
        #expect(FinderIPC.decode(FinderPayload.self, from: json) == p)
        let r = FinderRequest(action: .copyTo("x"), items: ["/a"], container: "/", kind: .items)
        #expect(FinderIPC.decode(FinderRequest.self, from: FinderIPC.encode(r)) == r)
        #expect(json.utf8.count < 60_000, "分布式通知不适合传太大的内容")
    }
}

@Suite struct MenuBuilderTests {
    let strings = MenuStrings.localized()

    func runtime(cut: Int = 0, hidden: Bool? = nil) -> RuntimeState {
        var r = RuntimeState()
        r.openerPaths = ["terminal": "/System/Applications/Utilities/Terminal.app", "vscode": "/Applications/VSCode.app"]
        r.cutCount = cut
        r.showsHiddenFiles = hidden
        return r
    }

    func titles(_ nodes: [MenuNode]) -> [String] { nodes.flatMap(\.outline) }

    func actions(_ nodes: [MenuNode]) -> [ActionRef] {
        nodes.flatMap { node -> [ActionRef] in
            switch node {
            case .item(let e): return [e.action]
            case .separator: return []
            case .submenu(_, _, let children): return actions(children)
            }
        }
    }

    @Test func containerMenuOffersCreationAndOpeners() {
        let ctx = MenuContext(kind: .container, items: [], container: "/Users/me/Desktop", runtime: runtime())
        let nodes = MenuBuilder.build(config: FinderConfig(), context: ctx, strings: strings)
        let a = actions(nodes)
        #expect(a.contains(.newFile("docx")))
        #expect(a.contains(.open("terminal")), "收进子菜单后仍然可用")
        #expect(!a.contains(.open("iterm")), "没装的 App 不显示")
        #expect(a.contains(.tool(.showHiddenFiles)))
        #expect(!a.contains(.tool(.cut)), "空白处没有选中项，不显示剪切")
        #expect(!a.contains { if case .copyTo = $0 { return true }; return false })
        #expect(nodes.first != .separator && nodes.last != .separator)
    }

    @Test func imageSelectionGroupsConversions() {
        let ctx = MenuContext(kind: .items, items: [MenuItemInfo(path: "/a/b.PNG", isDirectory: false)], container: "/a",
                              runtime: runtime())
        let nodes = MenuBuilder.build(config: FinderConfig(), context: ctx, strings: strings)
        #expect(titles(nodes).contains(strings["menu.imageConversion"] + " ▸"), "图片转换在第一层，不套进“更多操作”")
        #expect(actions(nodes).contains(.tool(.toWebP)))
        #expect(!actions(nodes).contains(.tool(.dissolveFolder)))
        #expect(!actions(nodes).contains { if case .newFile = $0 { return true }; return false }, "选中文件时不显示新建")
    }

    @Test func folderSelectionShowsFolderTools() {
        var config = FinderConfig()
        config.tools = config.tools.map { var t = $0; t.enabled = true; return t }
        let ctx = MenuContext(kind: .items, items: [MenuItemInfo(path: "/a/dir", isDirectory: true)], container: "/a",
                              runtime: runtime())
        let a = actions(MenuBuilder.build(config: config, context: ctx, strings: strings))
        #expect(a.contains(.tool(.dissolveFolder)))
        #expect(a.contains(.folderIcon("red")))
        #expect(a.contains(.resetFolderIcon))
        #expect(a.contains(.newFile("txt")), "单个文件夹：新建到它里面")
        #expect(!a.contains(.tool(.newFolderWithName)))
    }

    @Test func appBundlesAreNotTreatedAsFolders() {
        var config = FinderConfig()
        config.tools = config.tools.map { var t = $0; t.enabled = true; return t }
        let app = MenuItemInfo(path: "/Applications/X.app", isDirectory: true, isPackage: true)
        let ctx = MenuContext(kind: .items, items: [app], container: "/Applications", runtime: runtime())
        let a = actions(MenuBuilder.build(config: config, context: ctx, strings: strings))
        #expect(!a.contains(.tool(.dissolveFolder)), "解散 App 包会毁掉它")
        #expect(!a.contains(.folderIcon("red")))
        #expect(a.contains(.tool(.newFolderWithName)))
    }

    @Test func groupingOptions() {
        let config = FinderConfig()
        let ctx = MenuContext(kind: .items, items: [MenuItemInfo(path: "/a/b.txt", isDirectory: false)], container: "/a",
                              runtime: runtime())
        let top = MenuBuilder.build(config: config, context: ctx, strings: strings)
        let topTitles = top.compactMap { node -> String? in
            switch node {
            case .item(let e): return e.title
            case .submenu(let t, _, _): return t
            case .separator: return nil
            }
        }
        #expect(topTitles.contains(strings["menu.tools"]))
        #expect(topTitles.contains(strings["menu.openWith"]))
        #expect(!topTitles.contains(strings.tool(config.tool(.copyPath)!)), "工具都收进子菜单")
    }

    @Test func singleItemSubmenusAreFlattened() {
        var config = FinderConfig()
        config.tools = config.tools.map { var t = $0; t.enabled = $0.id == ToolID.copyPath.rawValue; return t }
        let ctx = MenuContext(kind: .items, items: [MenuItemInfo(path: "/a/b.txt", isDirectory: false)], container: "/a",
                              runtime: runtime())
        let a = MenuBuilder.build(config: config, context: ctx, strings: strings)
        #expect(a.contains(.item(MenuEntry(title: strings.tool(config.tool(.copyPath)!), icon: .symbol(ToolID.copyPath.symbol),
                                           action: .tool(.copyPath)))))
    }

    @Test func runtimeStateDrivesDynamicItems() {
        let ctx = MenuContext(kind: .container, items: [], container: "/a", runtime: runtime(cut: 3, hidden: true))
        let a = actions(MenuBuilder.build(config: FinderConfig(), context: ctx, strings: strings))
        #expect(a.contains(.paste))
        #expect(a.contains(.tool(.hideHiddenFiles)))
        #expect(!a.contains(.tool(.showHiddenFiles)))
    }

    @Test func disabledConfigProducesNothing() {
        var config = FinderConfig()
        config.enabled = false
        let ctx = MenuContext(kind: .container, items: [], container: "/a", runtime: runtime())
        #expect(MenuBuilder.build(config: config, context: ctx, strings: strings).isEmpty)
    }

    @Test func iconsCanBeTurnedOff() {
        var config = FinderConfig()
        config.showIcons = false
        let ctx = MenuContext(kind: .container, items: [], container: "/a", runtime: runtime())
        func icons(_ nodes: [MenuNode]) -> [MenuIcon] {
            nodes.flatMap { n -> [MenuIcon] in
                switch n {
                case .item(let e): return [e.icon]
                case .separator: return []
                case .submenu(_, let i, let c): return [i] + icons(c)
                }
            }
        }
        #expect(icons(MenuBuilder.build(config: config, context: ctx, strings: strings)).allSatisfy { $0 == .none })
    }

    @Test func iWorkTemplatesNeedTheirApp() {
        var config = FinderConfig()
        config.newFile.templates = config.newFile.templates.map { var t = $0; t.enabled = true; return t }
        var r = runtime()
        let ctx = MenuContext(kind: .container, items: [], container: "/a", runtime: r)
        #expect(!actions(MenuBuilder.build(config: config, context: ctx, strings: strings)).contains(.newFile("pages")))
        r.availableTemplates = ["pages"]
        let ctx2 = MenuContext(kind: .container, items: [], container: "/a", runtime: r)
        #expect(actions(MenuBuilder.build(config: config, context: ctx2, strings: strings)).contains(.newFile("pages")))
    }

    @Test func everyToolHasTitleAndSymbol() {
        for tool in ToolID.allCases {
            #expect(!tool.defaultTitle.isEmpty)
            #expect(!tool.detail.isEmpty)
            #expect(!tool.symbol.isEmpty)
        }
        for b in BuiltinTemplate.all { #expect(strings["template.\(b.id)"] != "template.\(b.id)") }
        for p in FolderIconPreset.builtins { #expect(strings["icon.\(p.id)"] != "icon.\(p.id)") }
    }
}
