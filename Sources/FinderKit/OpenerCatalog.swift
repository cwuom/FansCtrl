import Foundation

/// “在某个 App 中打开”的打开方式。终端类 App 支持选择新窗口或新标签页。
public enum OpenMode: String, Codable, Sendable, CaseIterable {
    /// 交给 App 自己处理（相当于把文件拖到 App 图标上）
    case standard
    case newWindow
    case newTab
}

/// 内置的打开方式。bundleIDs 按优先顺序排列，装了任一个就算可用。
public struct BuiltinOpener: Sendable, Equatable {
    public let id: String
    public let name: String
    public let bundleIDs: [String]
    /// 终端类：选中文件时打开它所在的文件夹
    public let isTerminal: Bool
    /// 支持的模式，第一个是默认值
    public let modes: [OpenMode]
    public let enabledByDefault: Bool

    public static let all: [BuiltinOpener] = [
        .init(id: "terminal", name: "Terminal", bundleIDs: ["com.apple.Terminal"], isTerminal: true,
              modes: [.newWindow, .newTab], enabledByDefault: true),
        .init(id: "iterm", name: "iTerm2", bundleIDs: ["com.googlecode.iterm2"], isTerminal: true,
              modes: [.newWindow, .newTab], enabledByDefault: true),
        .init(id: "ghostty", name: "Ghostty", bundleIDs: ["com.mitchellh.ghostty"], isTerminal: true,
              modes: [.standard], enabledByDefault: true),
        .init(id: "warp", name: "Warp", bundleIDs: ["dev.warp.Warp-Stable", "dev.warp.Warp"], isTerminal: true,
              modes: [.newWindow, .newTab], enabledByDefault: false),
        .init(id: "tabby", name: "Tabby", bundleIDs: ["org.tabby"], isTerminal: true, modes: [.standard], enabledByDefault: false),
        .init(id: "hyper", name: "Hyper", bundleIDs: ["co.zeit.hyper"], isTerminal: true, modes: [.standard], enabledByDefault: false),
        .init(id: "vscode", name: "VS Code", bundleIDs: ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"],
              isTerminal: false, modes: [.standard], enabledByDefault: true),
        .init(id: "cursor", name: "Cursor", bundleIDs: ["com.todesktop.230313mzl4w4u92"], isTerminal: false,
              modes: [.standard], enabledByDefault: true),
        .init(id: "zed", name: "Zed", bundleIDs: ["dev.zed.Zed", "dev.zed.Zed-Preview"], isTerminal: false,
              modes: [.standard], enabledByDefault: true),
        .init(id: "windsurf", name: "Windsurf", bundleIDs: ["com.exafunction.windsurf"], isTerminal: false,
              modes: [.standard], enabledByDefault: false),
        .init(id: "xcode", name: "Xcode", bundleIDs: ["com.apple.dt.Xcode"], isTerminal: false, modes: [.standard],
              enabledByDefault: false),
        .init(id: "sublimetext", name: "Sublime Text", bundleIDs: ["com.sublimetext.4", "com.sublimetext.3"],
              isTerminal: false, modes: [.standard], enabledByDefault: true),
        .init(id: "sublimemerge", name: "Sublime Merge", bundleIDs: ["com.sublimemerge"], isTerminal: false,
              modes: [.standard], enabledByDefault: false),
        .init(id: "idea", name: "IntelliJ IDEA", bundleIDs: ["com.jetbrains.intellij", "com.jetbrains.intellij.ce"],
              isTerminal: false, modes: [.standard], enabledByDefault: true),
        .init(id: "androidstudio", name: "Android Studio", bundleIDs: ["com.google.android.studio"], isTerminal: false,
              modes: [.standard], enabledByDefault: true),
        .init(id: "pycharm", name: "PyCharm", bundleIDs: ["com.jetbrains.pycharm", "com.jetbrains.pycharm.ce"],
              isTerminal: false, modes: [.standard], enabledByDefault: true),
        .init(id: "webstorm", name: "WebStorm", bundleIDs: ["com.jetbrains.WebStorm"], isTerminal: false,
              modes: [.standard], enabledByDefault: true),
        .init(id: "clion", name: "CLion", bundleIDs: ["com.jetbrains.CLion"], isTerminal: false, modes: [.standard],
              enabledByDefault: true),
        .init(id: "goland", name: "GoLand", bundleIDs: ["com.jetbrains.goland"], isTerminal: false, modes: [.standard],
              enabledByDefault: true),
        .init(id: "phpstorm", name: "PhpStorm", bundleIDs: ["com.jetbrains.PhpStorm"], isTerminal: false,
              modes: [.standard], enabledByDefault: true),
        .init(id: "rider", name: "Rider", bundleIDs: ["com.jetbrains.rider"], isTerminal: false, modes: [.standard],
              enabledByDefault: true),
        .init(id: "rubymine", name: "RubyMine", bundleIDs: ["com.jetbrains.rubymine"], isTerminal: false,
              modes: [.standard], enabledByDefault: true),
        .init(id: "rustrover", name: "RustRover", bundleIDs: ["com.jetbrains.rustrover"], isTerminal: false,
              modes: [.standard], enabledByDefault: true),
        .init(id: "datagrip", name: "DataGrip", bundleIDs: ["com.jetbrains.datagrip"], isTerminal: false,
              modes: [.standard], enabledByDefault: false),
        .init(id: "appcode", name: "AppCode", bundleIDs: ["com.jetbrains.AppCode"], isTerminal: false,
              modes: [.standard], enabledByDefault: false),
        .init(id: "visualstudio", name: "Visual Studio", bundleIDs: ["com.microsoft.visual-studio"], isTerminal: false,
              modes: [.standard], enabledByDefault: false),
        .init(id: "emacs", name: "Emacs", bundleIDs: ["org.gnu.Emacs"], isTerminal: false, modes: [.standard],
              enabledByDefault: false),
        .init(id: "coteditor", name: "CotEditor", bundleIDs: ["com.coteditor.CotEditor"], isTerminal: false,
              modes: [.standard], enabledByDefault: false),
        .init(id: "hbuilderx", name: "HBuilderX", bundleIDs: ["io.dcloud.HBuilderX"], isTerminal: false,
              modes: [.standard], enabledByDefault: false),
        .init(id: "typora", name: "Typora", bundleIDs: ["abnerworks.Typora"], isTerminal: false, modes: [.standard],
              enabledByDefault: false),
        .init(id: "marktext", name: "MarkText", bundleIDs: ["com.github.marktext"], isTerminal: false,
              modes: [.standard], enabledByDefault: false),
        .init(id: "obsidian", name: "Obsidian", bundleIDs: ["md.obsidian"], isTerminal: false, modes: [.standard],
              enabledByDefault: false),
    ]

    public static func find(_ id: String) -> BuiltinOpener? { all.first { $0.id == id } }
}
