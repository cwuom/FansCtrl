import Foundation

public enum MenuIcon: Equatable, Sendable {
    case none
    case symbol(String)
    /// App 包路径，显示 App 自己的图标（和访达“打开方式”一致）
    case app(String)
    /// 文件夹图标预设 id，显示渲染好的彩色文件夹
    case folderPreset(String)
    /// 文件或文件夹路径，显示它在访达里的图标
    case file(String)
}

public struct MenuEntry: Equatable, Sendable {
    public var title: String
    public var icon: MenuIcon
    public var action: ActionRef

    public init(title: String, icon: MenuIcon, action: ActionRef) {
        self.title = title
        self.icon = icon
        self.action = action
    }
}

public indirect enum MenuNode: Equatable, Sendable {
    case item(MenuEntry)
    case submenu(title: String, icon: MenuIcon, children: [MenuNode])
    case separator

    /// 测试和调试用：按层级展开成标题列表
    public var outline: [String] {
        switch self {
        case .item(let e): return [e.title]
        case .separator: return ["—"]
        case .submenu(let title, _, let children):
            return [title + " ▸"] + children.flatMap(\.outline).map { "  " + $0 }
        }
    }
}

public struct MenuItemInfo: Equatable, Sendable {
    public var path: String
    public var isDirectory: Bool
    /// App、.bundle 这类“看起来是文件”的文件夹
    public var isPackage: Bool

    public init(path: String, isDirectory: Bool, isPackage: Bool = false) {
        self.path = path
        self.isDirectory = isDirectory
        self.isPackage = isPackage
    }

    /// 从路径读取类型。沙盒扩展也能读元数据
    public init(url: URL) {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        self.init(path: url.path, isDirectory: values?.isDirectory ?? url.hasDirectoryPath,
                  isPackage: values?.isPackage ?? false)
    }

    var isPlainFolder: Bool { isDirectory && !isPackage }
    var isFileLike: Bool { !isDirectory || isPackage }
}

public struct MenuContext: Equatable, Sendable {
    public var kind: MenuKind
    public var items: [MenuItemInfo]
    public var container: String?
    public var runtime: RuntimeState

    public init(kind: MenuKind, items: [MenuItemInfo], container: String?, runtime: RuntimeState) {
        self.kind = kind
        self.items = items
        self.container = container
        self.runtime = runtime
    }

    /// 空白处的菜单不针对任何选中项
    var selection: [MenuItemInfo] { kind == .container ? [] : items }
}

/// 根据设置和右键位置生成菜单树。纯函数，扩展和 App 的备用菜单共用。
public enum MenuBuilder {
    public static func build(config: FinderConfig, context: MenuContext, strings: MenuStrings) -> [MenuNode] {
        guard config.enabled else { return [] }
        let selection = context.selection
        let icons = config.showIcons
        func icon(_ i: MenuIcon) -> MenuIcon { icons ? i : .none }

        var sections: [[MenuNode]] = []
        sections.append(creationSection(config: config, context: context, selection: selection, strings: strings, icon: icon))
        sections.append(openerSection(config: config, context: context, strings: strings, icon: icon))
        sections.append(toolSection(config: config, context: context, selection: selection, strings: strings, icon: icon))
        sections.append(folderSection(config: config, selection: selection, strings: strings, icon: icon))
        if context.kind == .toolbar {
            sections.append([.item(MenuEntry(title: strings["menu.settings"], icon: icon(.symbol("gearshape")),
                                             action: .openSettings))])
        }
        return joined(sections)
    }

    // MARK: - 各分区

    private static func creationSection(config: FinderConfig, context: MenuContext, selection: [MenuItemInfo],
                                        strings: MenuStrings, icon: (MenuIcon) -> MenuIcon) -> [MenuNode] {
        // 空白处，或只选中一个文件夹（新建在这个文件夹里）
        let targetsFolder = selection.isEmpty ? context.container != nil
            : selection.count == 1 && selection[0].isPlainFolder
        guard targetsFolder else { return [] }

        var nodes: [MenuNode] = []
        let available = Set(context.runtime.availableTemplates)
        let templates = config.newFile.templates.filter { t in
            guard t.enabled else { return false }
            if let required = t.builtin?.requiredBundleID { return required.isEmpty || available.contains(t.id) }
            return true
        }
        let sub = templates.filter { !$0.inMainMenu }.map { t in
            MenuNode.item(MenuEntry(title: strings.template(t), icon: icon(templateIcon(t)), action: .newFile(t.id)))
        }
        if !sub.isEmpty {
            nodes.append(.submenu(title: strings["menu.newFile"], icon: icon(.symbol("doc.badge.plus")), children: sub))
        }
        for t in templates where t.inMainMenu {
            nodes.append(.item(MenuEntry(title: strings.format("menu.newFormat", strings.template(t)),
                                         icon: icon(templateIcon(t)), action: .newFile(t.id))))
        }
        if context.runtime.cutCount > 0 {
            nodes.append(.item(MenuEntry(title: strings.format("menu.pasteFormat", context.runtime.cutCount),
                                         icon: icon(.symbol("doc.on.clipboard")), action: .paste)))
        }
        return nodes
    }

    private static func templateIcon(_ t: TemplateItem) -> MenuIcon {
        switch t.fileExtension {
        case "": return .symbol("square.and.pencil")
        case "docx", "wps", "pages", "rtf": return .symbol("doc.richtext")
        case "xlsx", "et", "numbers", "csv": return .symbol("tablecells")
        case "pptx", "dps", "key": return .symbol("rectangle.on.rectangle")
        case "py", "sh", "swift", "html", "json", "xml": return .symbol("chevron.left.forwardslash.chevron.right")
        case "psd", "ai": return .symbol("paintbrush")
        default: return .symbol("doc.text")
        }
    }

    private static func openerSection(config: FinderConfig, context: MenuContext, strings: MenuStrings,
                                      icon: (MenuIcon) -> MenuIcon) -> [MenuNode] {
        guard context.selection.isEmpty ? context.container != nil : true else { return [] }
        let entries: [MenuNode] = config.openers.compactMap { o in
            guard o.enabled, let path = o.appPath ?? context.runtime.openerPaths[o.id] else { return nil }
            let name = strings.opener(o)
            let title = config.groupOpeners ? name : strings.format("menu.openIn", name)
            return .item(MenuEntry(title: title, icon: icon(.app(path)), action: .open(o.id)))
        }
        guard !entries.isEmpty else { return [] }
        if config.groupOpeners {
            return [.submenu(title: strings["menu.openWith"], icon: icon(.symbol("arrow.up.forward.app")), children: entries)]
        }
        return entries
    }

    private static func toolSection(config: FinderConfig, context: MenuContext, selection: [MenuItemInfo],
                                    strings: MenuStrings, icon: (MenuIcon) -> MenuIcon) -> [MenuNode] {
        let hasContainer = context.container != nil
        var general: [MenuNode] = []
        // 只对特定文件出现的动作（图片、压缩包、文件夹）：出现时正是最可能用到的，收进子菜单时也留在第一层
        var contextual: [MenuNode] = []
        var imageNodes: [MenuNode] = []
        var danger: [MenuNode] = []

        for item in config.tools where item.enabled {
            guard let tool = item.tool, satisfies(tool.requirement, selection: selection, hasContainer: hasContainer) else {
                continue
            }
            if tool == .showHiddenFiles, context.runtime.showsHiddenFiles == true { continue }
            if tool == .hideHiddenFiles, context.runtime.showsHiddenFiles == false { continue }
            let node = MenuNode.item(MenuEntry(title: strings.tool(item), icon: icon(.symbol(tool.symbol)), action: .tool(tool)))
            if tool.group == .image {
                imageNodes.append(node)
            } else if tool.group == .danger {
                danger.append(node)
            } else if tool.isContextual {
                contextual.append(node)
            } else {
                general.append(node)
            }
        }
        if config.groupImageConversion, imageNodes.count > 1 {
            contextual.insert(.submenu(title: strings["menu.imageConversion"], icon: icon(.symbol("photo.stack")),
                                       children: imageNodes), at: 0)
        } else {
            contextual.insert(contentsOf: imageNodes, at: 0)
        }
        if !danger.isEmpty {
            if !general.isEmpty { general.append(.separator) }
            general += danger
        }
        // 子菜单里只有一项时没必要多点一层
        if config.groupTools, general.count > 1 {
            general = [.submenu(title: strings["menu.tools"], icon: icon(.symbol("ellipsis.circle")), children: general)]
        }
        return contextual + general
    }

    private static func folderSection(config: FinderConfig, selection: [MenuItemInfo], strings: MenuStrings,
                                      icon: (MenuIcon) -> MenuIcon) -> [MenuNode] {
        var nodes: [MenuNode] = []
        if !selection.isEmpty {
            // 文件夹列表清空了也保留“其他位置…”，只是不再加分隔线
            func targets(_ make: (String) -> ActionRef) -> [MenuNode] {
                let presets: [MenuNode] = config.sendToFolders.map {
                    .item(MenuEntry(title: $0.displayTitle, icon: icon(.file($0.expandedPath)), action: make($0.id)))
                }
                let other = MenuNode.item(MenuEntry(title: strings["menu.otherFolder"], icon: icon(.symbol("folder.badge.questionmark")),
                                                    action: make("")))
                return presets.isEmpty ? [other] : presets + [.separator, other]
            }
            if config.copyToEnabled {
                nodes.append(.submenu(title: strings["menu.copyTo"], icon: icon(.symbol("doc.on.doc")),
                                      children: targets { .copyTo($0) }))
            }
            if config.moveToEnabled {
                nodes.append(.submenu(title: strings["menu.moveTo"], icon: icon(.symbol("folder")),
                                      children: targets { .moveTo($0) }))
            }
        }
        if config.favoritesEnabled, !config.favorites.isEmpty {
            nodes.append(.submenu(title: strings["menu.favorites"], icon: icon(.symbol("star")), children: config.favorites.map {
                .item(MenuEntry(title: $0.displayTitle, icon: icon(.file($0.expandedPath)), action: .favorite($0.id)))
            }))
        }
        let presets = config.folderIcons.filter(\.enabled)
        if config.folderIconsEnabled, !presets.isEmpty, !selection.isEmpty, selection.allSatisfy(\.isPlainFolder) {
            let children = presets.map {
                MenuNode.item(MenuEntry(title: strings.folderIcon($0), icon: icon(.folderPreset($0.id)), action: .folderIcon($0.id)))
            } + [.separator, .item(MenuEntry(title: strings["menu.resetFolderIcon"], icon: icon(.symbol("arrow.uturn.backward")),
                                             action: .resetFolderIcon))]
            nodes.append(.submenu(title: strings["menu.folderIcon"], icon: icon(.symbol("paintpalette")), children: children))
        }
        return nodes
    }

    // MARK: - 工具

    public static func satisfies(_ requirement: ToolID.Requirement, selection: [MenuItemInfo], hasContainer: Bool) -> Bool {
        switch requirement {
        case .itemsOrContainer: return !selection.isEmpty || hasContainer
        case .items: return !selection.isEmpty
        case .files: return !selection.isEmpty && selection.allSatisfy(\.isFileLike)
        case .folders: return !selection.isEmpty && selection.allSatisfy(\.isPlainFolder)
        case .images: return !selection.isEmpty && selection.allSatisfy { !$0.isDirectory && FileKinds.isImage(path: $0.path) }
        case .singleImage: return selection.count == 1 && !selection[0].isDirectory && FileKinds.isImage(path: selection[0].path)
        case .archives: return !selection.isEmpty && selection.allSatisfy { !$0.isDirectory && FileKinds.isArchive(path: $0.path) }
        case .containerOnly: return selection.isEmpty && hasContainer
        }
    }

    /// 分区之间加分隔线，去掉空分区
    static func joined(_ sections: [[MenuNode]]) -> [MenuNode] {
        var result: [MenuNode] = []
        for s in sections where !s.isEmpty {
            if !result.isEmpty { result.append(.separator) }
            result += s
        }
        return result
    }
}
