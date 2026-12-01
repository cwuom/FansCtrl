import Foundation

/// 新建文件的内置模板。内容由 App 端按扩展名生成，扩展只需要知道名字和后缀。
public struct BuiltinTemplate: Sendable, Equatable {
    public let id: String
    /// 空字符串表示“自定义”：新建时询问文件名
    public let fileExtension: String
    public let enabledByDefault: Bool
    /// 需要用对应 App 生成（iWork 文档），没装时不显示
    public let requiredBundleID: String?

    public static let customID = "custom"

    public static let all: [BuiltinTemplate] = [
        .init(id: customID, fileExtension: "", enabledByDefault: true, requiredBundleID: nil),
        .init(id: "txt", fileExtension: "txt", enabledByDefault: true, requiredBundleID: nil),
        .init(id: "md", fileExtension: "md", enabledByDefault: true, requiredBundleID: nil),
        .init(id: "rtf", fileExtension: "rtf", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "docx", fileExtension: "docx", enabledByDefault: true, requiredBundleID: nil),
        .init(id: "xlsx", fileExtension: "xlsx", enabledByDefault: true, requiredBundleID: nil),
        .init(id: "pptx", fileExtension: "pptx", enabledByDefault: true, requiredBundleID: nil),
        .init(id: "pages", fileExtension: "pages", enabledByDefault: false, requiredBundleID: "com.apple.iWork.Pages"),
        .init(id: "numbers", fileExtension: "numbers", enabledByDefault: false, requiredBundleID: "com.apple.iWork.Numbers"),
        .init(id: "key", fileExtension: "key", enabledByDefault: false, requiredBundleID: "com.apple.iWork.Keynote"),
        .init(id: "wps", fileExtension: "wps", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "et", fileExtension: "et", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "dps", fileExtension: "dps", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "html", fileExtension: "html", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "json", fileExtension: "json", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "xml", fileExtension: "xml", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "csv", fileExtension: "csv", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "py", fileExtension: "py", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "sh", fileExtension: "sh", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "swift", fileExtension: "swift", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "psd", fileExtension: "psd", enabledByDefault: false, requiredBundleID: nil),
        .init(id: "ai", fileExtension: "ai", enabledByDefault: false, requiredBundleID: nil),
    ]

    public static func find(_ id: String) -> BuiltinTemplate? { all.first { $0.id == id } }
}

public struct TemplateItem: Codable, Equatable, Sendable, Identifiable {
    /// 内置模板用 BuiltinTemplate.id，自定义模板为 "user.<UUID>"
    public var id: String
    public var enabled: Bool
    /// 直接显示在右键菜单第一层，否则放进“新建文件”子菜单
    public var inMainMenu: Bool
    /// 用户改过的显示名称
    public var title: String?
    /// 后缀，不含点
    public var fileExtension: String
    /// 自定义模板：复制这个文件作为新文件内容
    public var sourcePath: String?

    public init(id: String, enabled: Bool, inMainMenu: Bool = false, title: String? = nil, fileExtension: String,
                sourcePath: String? = nil) {
        self.id = id
        self.enabled = enabled
        self.inMainMenu = inMainMenu
        self.title = title
        self.fileExtension = fileExtension
        self.sourcePath = sourcePath
    }

    public var isUserTemplate: Bool { id.hasPrefix("user.") }
    public var builtin: BuiltinTemplate? { BuiltinTemplate.find(id) }
}

public struct ToolItem: Codable, Equatable, Sendable, Identifiable {
    /// ToolID.rawValue；用字符串存，降级到旧版本时未知动作不会让整个配置解码失败
    public var id: String
    public var enabled: Bool
    public var title: String?
    public var option: ToolOption?

    public init(id: String, enabled: Bool, title: String? = nil, option: ToolOption? = nil) {
        self.id = id
        self.enabled = enabled
        self.title = title
        self.option = option
    }

    public var tool: ToolID? { ToolID(rawValue: id) }

    /// 选项值不认识（比如新版本加的选项）时只丢掉选项，不让整个工具列表解码失败
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        option = try? c.decodeIfPresent(ToolOption.self, forKey: .option)
    }
}

public struct OpenerItem: Codable, Equatable, Sendable, Identifiable {
    /// 内置为 BuiltinOpener.id，用户添加的 App 为 "user.<UUID>"
    public var id: String
    public var enabled: Bool
    public var title: String?
    public var mode: OpenMode
    /// 用户添加的 App 路径；内置项由 App 端按 bundle id 查找
    public var appPath: String?

    public init(id: String, enabled: Bool, title: String? = nil, mode: OpenMode = .standard, appPath: String? = nil) {
        self.id = id
        self.enabled = enabled
        self.title = title
        self.mode = mode
        self.appPath = appPath
    }

    public var builtin: BuiltinOpener? { BuiltinOpener.find(id) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        mode = (try? c.decodeIfPresent(OpenMode.self, forKey: .mode)) ?? .standard
        appPath = try? c.decodeIfPresent(String.self, forKey: .appPath)
    }
}

/// 发送到 / 常用目录里的一个文件夹
public struct FolderEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var path: String
    public var title: String?

    public init(id: String = UUID().uuidString, path: String, title: String? = nil) {
        self.id = id
        self.path = path
        self.title = title
    }

    public var expandedPath: String { PathFormat.expandTilde(path, home: PathFormat.realHome) }

    /// 没改名时用访达的显示名（会本地化“下载”“文稿”等系统文件夹）
    public var displayTitle: String { title?.nilIfBlank ?? FileManager.default.displayName(atPath: expandedPath) }
}

/// 文件夹图标预设：颜色、符号或自定义图片
public struct FolderIconPreset: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var enabled: Bool
    public var title: String?
    /// 十六进制颜色，nil 保持系统文件夹颜色
    public var colorHex: String?
    public var symbol: String?
    /// 用户选的图片，直接作为文件夹图标
    public var imagePath: String?

    public init(id: String, enabled: Bool = true, title: String? = nil, colorHex: String? = nil, symbol: String? = nil,
                imagePath: String? = nil) {
        self.id = id
        self.enabled = enabled
        self.title = title
        self.colorHex = colorHex
        self.symbol = symbol
        self.imagePath = imagePath
    }

    public var isUserPreset: Bool { id.hasPrefix("user.") }

    /// 内置预设。符号放在文件夹正面，类似系统“下载”“文稿”文件夹的样式
    public static let builtins: [FolderIconPreset] = [
        .init(id: "red", colorHex: "#FF5F57"),
        .init(id: "orange", colorHex: "#FF9F0A"),
        .init(id: "yellow", colorHex: "#FFD60A"),
        .init(id: "green", colorHex: "#32D74B"),
        .init(id: "teal", colorHex: "#40C8E0"),
        .init(id: "purple", colorHex: "#BF5AF2"),
        .init(id: "pink", colorHex: "#FF6482"),
        .init(id: "graphite", colorHex: "#8E8E93"),
        .init(id: "code", symbol: "chevron.left.forwardslash.chevron.right"),
        .init(id: "terminal", enabled: false, symbol: "terminal"),
        .init(id: "apple", enabled: false, symbol: "apple.logo"),
        .init(id: "star", symbol: "star.fill"),
        .init(id: "heart", symbol: "heart.fill"),
        .init(id: "photo", symbol: "photo"),
        .init(id: "music", symbol: "music.note"),
        .init(id: "film", enabled: false, symbol: "film"),
        .init(id: "book", enabled: false, symbol: "book"),
        .init(id: "doc", enabled: false, symbol: "doc.text"),
        .init(id: "cloud", enabled: false, symbol: "cloud"),
        .init(id: "game", enabled: false, symbol: "gamecontroller"),
        .init(id: "work", symbol: "briefcase"),
        .init(id: "school", enabled: false, symbol: "graduationcap"),
        .init(id: "archive", enabled: false, symbol: "archivebox"),
        .init(id: "lock", enabled: false, symbol: "lock"),
    ]
}

public enum MenuScope: String, Codable, Sendable, CaseIterable {
    /// 所有磁盘（含外接磁盘）
    case everywhere
    /// 只在个人文件夹内
    case home
    /// 只在用户指定的文件夹内
    case custom
}

public enum HotModifier: String, Codable, Sendable, CaseIterable {
    case shift, option, command
}

/// 访达扩展覆盖不到的地方（iCloud 云盘、OneDrive 等文件提供程序目录）用的备用呼出方式
public struct HotMenuSettings: Codable, Equatable, Sendable {
    public var middleClick = false
    public var modifierClick = false
    public var modifier: HotModifier = .shift

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        middleClick = try c.decodeIfPresent(Bool.self, forKey: .middleClick) ?? false
        modifierClick = try c.decodeIfPresent(Bool.self, forKey: .modifierClick) ?? false
        modifier = (try? c.decodeIfPresent(HotModifier.self, forKey: .modifier)) ?? .shift
    }
}

public struct NewFileSettings: Codable, Equatable, Sendable {
    public var templates: [TemplateItem] = NewFileSettings.defaultTemplates
    public var autoOpen = false
    /// 新建后选中文件并进入重命名，需要辅助功能权限
    public var autoRename = false
    public var playSound = true

    public init() {}

    public static var defaultTemplates: [TemplateItem] {
        BuiltinTemplate.all.map { TemplateItem(id: $0.id, enabled: $0.enabledByDefault, fileExtension: $0.fileExtension) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let saved = (try? c.decodeIfPresent([TemplateItem].self, forKey: .templates)) ?? nil
        templates = Self.merge(saved: saved ?? [])
        autoOpen = try c.decodeIfPresent(Bool.self, forKey: .autoOpen) ?? false
        autoRename = try c.decodeIfPresent(Bool.self, forKey: .autoRename) ?? false
        playSound = try c.decodeIfPresent(Bool.self, forKey: .playSound) ?? true
    }

    /// 保留用户的顺序和设置，去掉不认识的内置项，补上新版本加入的内置模板
    static func merge(saved: [TemplateItem]) -> [TemplateItem] {
        var seen = Set<String>()
        var result: [TemplateItem] = []
        for item in saved where seen.insert(item.id).inserted {
            if item.isUserTemplate || item.builtin != nil { result.append(item) }
        }
        for b in BuiltinTemplate.all where !seen.contains(b.id) {
            result.append(TemplateItem(id: b.id, enabled: b.enabledByDefault, fileExtension: b.fileExtension))
        }
        return result
    }
}

/// 右键助手的全部设置。App 保存为 JSON，并广播给访达扩展。
public struct FinderConfig: Codable, Equatable, Sendable {
    /// 默认值的版本。默认菜单调整过时加一，旧配置会更新到新的默认开关
    public static let currentDefaultsRevision = 4
    public var defaultsRevision = FinderConfig.currentDefaultsRevision
    public var enabled = true
    public var showIcons = true
    public var scope: MenuScope = .everywhere
    public var customScopePaths: [String] = []

    public var newFile = NewFileSettings()

    public var tools: [ToolItem] = FinderConfig.defaultTools
    /// 工具全部收进“更多操作”子菜单
    public var groupTools = true
    /// 图片转换收进“图片转换”子菜单
    public var groupImageConversion = true

    public var openers: [OpenerItem] = FinderConfig.defaultOpeners
    /// 打开方式收进“在 App 中打开”子菜单
    public var groupOpeners = true

    public var sendToFolders: [FolderEntry] = FinderConfig.defaultSendTo
    public var copyToEnabled = false
    public var moveToEnabled = true

    public var favorites: [FolderEntry] = FinderConfig.defaultFavorites
    public var favoritesEnabled = false

    public var folderIcons: [FolderIconPreset] = FolderIconPreset.builtins
    public var folderIconsEnabled = true

    public var hotMenu = HotMenuSettings()

    public init() {}

    public static var defaultTools: [ToolItem] {
        ToolID.allCases.map { ToolItem(id: $0.rawValue, enabled: $0.enabledByDefault, option: $0.options.first) }
    }

    public static var defaultOpeners: [OpenerItem] {
        BuiltinOpener.all.map { OpenerItem(id: $0.id, enabled: $0.enabledByDefault, mode: $0.modes[0]) }
    }

    public static var defaultSendTo: [FolderEntry] {
        ["Desktop", "Downloads", "Documents", "Pictures", "Movies", "Music"].map {
            FolderEntry(id: "home.\($0.lowercased())", path: "~/\($0)")
        }
    }

    public static var defaultFavorites: [FolderEntry] {
        ["Downloads", "Documents", "Desktop"].map { FolderEntry(id: "home.\($0.lowercased())", path: "~/\($0)") }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            // 单个字段损坏只回退该字段，不影响其他设置
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        defaultsRevision = value(.defaultsRevision, 1)
        enabled = value(.enabled, true)
        showIcons = value(.showIcons, true)
        scope = value(.scope, .everywhere)
        customScopePaths = value(.customScopePaths, [])
        newFile = value(.newFile, NewFileSettings())
        tools = Self.mergeTools(value(.tools, [ToolItem]()))
        groupTools = value(.groupTools, true)
        groupImageConversion = value(.groupImageConversion, true)
        openers = Self.mergeOpeners(value(.openers, [OpenerItem]()))
        groupOpeners = value(.groupOpeners, true)
        sendToFolders = value(.sendToFolders, Self.defaultSendTo)
        copyToEnabled = value(.copyToEnabled, false)
        moveToEnabled = value(.moveToEnabled, true)
        favorites = value(.favorites, Self.defaultFavorites)
        favoritesEnabled = value(.favoritesEnabled, false)
        folderIcons = Self.mergeFolderIcons(value(.folderIcons, [FolderIconPreset]()))
        folderIconsEnabled = value(.folderIconsEnabled, true)
        hotMenu = value(.hotMenu, HotMenuSettings())
        if defaultsRevision < Self.currentDefaultsRevision { applyLeanDefaults(from: defaultsRevision) }
    }

    /// 默认菜单精简过两次。只改开关，用户的排序、改名和文件夹列表都保留
    mutating func applyLeanDefaults(from revision: Int) {
        if revision < 2 {
            for i in tools.indices {
                if let t = tools[i].tool { tools[i].enabled = t.enabledByDefault }
            }
            groupOpeners = true
            copyToEnabled = false
        }
        // 第 3 版：工具也默认收进子菜单，第一层只留几个入口
        if revision < 3 { groupTools = true }
        // 第 4 版：常用目录默认不显示
        if revision < 4 { favoritesEnabled = false }
        defaultsRevision = Self.currentDefaultsRevision
    }

    static func mergeTools(_ saved: [ToolItem]) -> [ToolItem] {
        var seen = Set<String>()
        var result = saved.filter { $0.tool != nil && seen.insert($0.id).inserted }
        for t in ToolID.allCases where !seen.contains(t.rawValue) {
            result.append(ToolItem(id: t.rawValue, enabled: t.enabledByDefault, option: t.options.first))
        }
        // 选项不属于该动作时（比如旧配置）回到默认值
        for i in result.indices {
            guard let tool = result[i].tool else { continue }
            if let o = result[i].option, !tool.options.contains(o) { result[i].option = tool.options.first }
            if result[i].option == nil { result[i].option = tool.options.first }
        }
        return result
    }

    static func mergeOpeners(_ saved: [OpenerItem]) -> [OpenerItem] {
        var seen = Set<String>()
        var result = saved.filter { ($0.builtin != nil || ($0.id.hasPrefix("user.") && $0.appPath != nil)) && seen.insert($0.id).inserted }
        for b in BuiltinOpener.all where !seen.contains(b.id) {
            result.append(OpenerItem(id: b.id, enabled: b.enabledByDefault, mode: b.modes[0]))
        }
        for i in result.indices {
            if let b = result[i].builtin, !b.modes.contains(result[i].mode) { result[i].mode = b.modes[0] }
        }
        return result
    }

    static func mergeFolderIcons(_ saved: [FolderIconPreset]) -> [FolderIconPreset] {
        var seen = Set<String>()
        let builtinIDs = Set(FolderIconPreset.builtins.map(\.id))
        var result = saved.filter { ($0.isUserPreset || builtinIDs.contains($0.id)) && seen.insert($0.id).inserted }
        for b in FolderIconPreset.builtins where !seen.contains(b.id) { result.append(b) }
        return result
    }

    public func tool(_ id: ToolID) -> ToolItem? { tools.first { $0.id == id.rawValue } }

    /// 当前设置是否允许执行这个动作。主程序收到请求时再核对一次：
    /// 关掉的功能、关掉的工具、已删除的模板或文件夹，即使旧菜单或别的进程发来请求也不执行
    public func allows(_ action: ActionRef) -> Bool {
        switch action {
        case .openSettings: return true
        case _ where !enabled: return false
        case .tool(let t): return isEnabled(t)
        case .newFile(let id): return newFile.templates.contains { $0.id == id && $0.enabled }
        case .open(let id): return openers.contains { $0.id == id && $0.enabled }
        case .copyTo(let id): return copyToEnabled && (id.isEmpty || sendToFolders.contains { $0.id == id })
        case .moveTo(let id): return moveToEnabled && (id.isEmpty || sendToFolders.contains { $0.id == id })
        case .favorite(let id): return favoritesEnabled && favorites.contains { $0.id == id }
        case .folderIcon(let id): return folderIconsEnabled && folderIcons.contains { $0.id == id }
        case .resetFolderIcon: return folderIconsEnabled
        case .paste: return isEnabled(.cut)
        }
    }

    public func isEnabled(_ id: ToolID) -> Bool { tool(id)?.enabled ?? false }

    /// 访达扩展要监视的目录
    public func monitoredPaths(home: String) -> [String] {
        switch scope {
        case .everywhere: return ["/", "/Volumes"]
        case .home: return [home]
        case .custom:
            let paths = customScopePaths.map { PathFormat.expandTilde($0, home: home) }
            return paths.isEmpty ? [home] : paths
        }
    }
}

extension String {
    var nilIfBlank: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}

public enum PathFormat {
    /// 真实的个人文件夹。沙盒里 NSHomeDirectory() 指向容器目录，不能用
    public static var realHome: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }

    public static func expandTilde(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }

    public static func abbreviateTilde(_ path: String, home: String) -> String {
        if path == home { return "~" }
        let prefix = home.hasSuffix("/") ? home : home + "/"
        return path.hasPrefix(prefix) ? "~/" + path.dropFirst(prefix.count) : path
    }

    /// 给 shell 用的单引号转义
    public static func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
