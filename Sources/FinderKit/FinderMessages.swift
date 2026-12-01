import Foundation

/// 菜单项触发的动作。扩展只负责把它连同选中项发给 App，具体执行都在 App 里。
public enum ActionRef: Codable, Hashable, Sendable {
    case tool(ToolID)
    /// TemplateItem.id
    case newFile(String)
    /// OpenerItem.id
    case open(String)
    /// FolderEntry.id；空字符串表示弹出面板选择其他位置
    case copyTo(String)
    case moveTo(String)
    /// 打开常用目录
    case favorite(String)
    /// FolderIconPreset.id
    case folderIcon(String)
    case resetFolderIcon
    /// 把剪切的项目移动到这里
    case paste
    case openSettings
}

public enum MenuKind: String, Codable, Sendable {
    /// 选中了文件/文件夹
    case items
    /// 在窗口或桌面空白处
    case container
    /// 边栏
    case sidebar
    /// 访达工具栏按钮
    case toolbar
}

public struct FinderRequest: Codable, Equatable, Sendable {
    public var id: String
    public var action: ActionRef
    public var items: [String]
    /// 当前所在的文件夹
    public var container: String?
    public var kind: MenuKind

    public init(id: String = UUID().uuidString, action: ActionRef, items: [String], container: String?, kind: MenuKind) {
        self.id = id
        self.action = action
        self.items = items
        self.container = container
        self.kind = kind
    }
}

/// App 侧的实时状态，菜单显示时要用（例如有没有剪切中的文件）。
public struct RuntimeState: Codable, Equatable, Sendable {
    public var cutCount = 0
    /// 访达当前是否显示隐藏文件；未知时两项都显示
    public var showsHiddenFiles: Bool?
    /// 打开方式 id → 已安装 App 的路径，没装的不在表里
    public var openerPaths: [String: String] = [:]
    /// 可用的需要特定 App 的模板（iWork）
    public var availableTemplates: [String] = []

    public init() {}
}

/// App 发给扩展的完整数据：设置、界面文案（跟随 App 的语言）和实时状态。
public struct FinderPayload: Codable, Equatable, Sendable {
    public var config: FinderConfig
    public var strings: MenuStrings
    public var runtime: RuntimeState

    public init(config: FinderConfig, strings: MenuStrings, runtime: RuntimeState) {
        self.config = config
        self.strings = strings
        self.runtime = runtime
    }
}

/// 扩展与 App 之间传设置用的分布式通知（只传设置，动作请求走 FinderMessagePort）。
/// 沙盒扩展发通知时不能带 userInfo，内容一律用 JSON 字符串放在 object 里。
public enum FinderIPC {
    /// App → 扩展：最新设置，object 为 FinderPayload JSON
    public static let payload = Notification.Name("com.macsteward.finder.payload")
    /// 扩展 → App：扩展刚启动，请求发送设置
    public static let hello = Notification.Name("com.macsteward.finder.hello")

    public static let appBundleID = "com.macsteward.app"
    public static let extensionBundleID = "com.macsteward.app.FinderExtension"

    public static func encode<T: Encodable>(_ value: T) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from object: Any?) -> T? {
        guard let s = object as? String, let data = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
