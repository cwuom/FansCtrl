import Foundation

/// 菜单文案表。由 App 按自己的界面语言生成后发给扩展，这样扩展的菜单语言和 App 设置一致。
public struct MenuStrings: Codable, Equatable, Sendable {
    public var table: [String: String]

    public init(table: [String: String]) {
        self.table = table
    }

    public subscript(key: String) -> String { table[key] ?? key }

    public func tool(_ item: ToolItem) -> String {
        item.title?.nilIfBlank ?? self["tool.\(item.id)"]
    }

    public func template(_ item: TemplateItem) -> String {
        if let t = item.title?.nilIfBlank { return t }
        if item.isUserTemplate { return item.fileExtension.isEmpty ? self["template.user"] : item.fileExtension.uppercased() }
        return self["template.\(item.id)"]
    }

    public func opener(_ item: OpenerItem) -> String {
        if let t = item.title?.nilIfBlank { return t }
        if let b = item.builtin { return b.name }
        guard let path = item.appPath else { return item.id }
        return ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    public func folderIcon(_ preset: FolderIconPreset) -> String {
        if let t = preset.title?.nilIfBlank { return t }
        if preset.isUserPreset, let path = preset.imagePath {
            return ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        }
        return self["icon.\(preset.id)"]
    }

    public func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: self[key], arguments: args)
    }

    /// 用当前进程的本地化资源生成整张表
    public static func localized() -> MenuStrings {
        var t: [String: String] = [
            "menu.newFile": String(localized: "新建文件"),
            "menu.newFormat": String(localized: "新建 %@"),
            "menu.openWith": String(localized: "在 App 中打开"),
            "menu.openIn": String(localized: "在 %@ 中打开"),
            "menu.copyTo": String(localized: "拷贝到"),
            "menu.moveTo": String(localized: "移动到"),
            "menu.otherFolder": String(localized: "其他位置…"),
            "menu.favorites": String(localized: "常用目录"),
            "menu.folderIcon": String(localized: "文件夹图标"),
            "menu.resetFolderIcon": String(localized: "恢复默认图标"),
            "menu.imageConversion": String(localized: "图片转换"),
            "menu.tools": String(localized: "更多操作"),
            "menu.pasteFormat": String(localized: "将 %lld 个项目移到这里"),
            "menu.settings": String(localized: "右键助手设置…"),
            "menu.toolbarTip": String(localized: "MacSteward 右键助手"),
            "template.user": String(localized: "自定义模板"),
        ]
        for tool in ToolID.allCases { t["tool.\(tool.rawValue)"] = tool.defaultTitle }
        for b in BuiltinTemplate.all { t["template.\(b.id)"] = BuiltinTemplate.defaultTitle(b.id) }
        for p in FolderIconPreset.builtins { t["icon.\(p.id)"] = FolderIconPreset.defaultTitle(p.id) }
        return MenuStrings(table: t)
    }
}

extension ToolID {
    public var defaultTitle: String {
        switch self {
        case .fileInfo: return String(localized: "文件信息")
        case .copyPath: return String(localized: "拷贝路径")
        case .copyName: return String(localized: "拷贝名称")
        case .cut: return String(localized: "剪切")
        case .newFolderWithName: return String(localized: "用文件名新建文件夹")
        case .aliasToDesktop: return String(localized: "在桌面创建替身")
        case .airDrop: return String(localized: "隔空投送")
        case .print: return String(localized: "打印")
        case .addToFavorites: return String(localized: "添加到常用目录")
        case .dissolveFolder: return String(localized: "解散文件夹")
        case .setWallpaper: return String(localized: "设为桌面墙纸")
        case .pinImage: return String(localized: "贴图到屏幕")
        case .screenshotHere: return String(localized: "截图到此文件夹")
        case .hideSelected: return String(localized: "隐藏所选项目")
        case .unhideSelected: return String(localized: "取消隐藏所选项目")
        case .toggleExtension: return String(localized: "显示/隐藏扩展名")
        case .showHiddenFiles: return String(localized: "显示隐藏文件")
        case .hideHiddenFiles: return String(localized: "不显示隐藏文件")
        case .lock: return String(localized: "锁定")
        case .unlock: return String(localized: "取消锁定")
        case .grantWriteAccess: return String(localized: "授予写入权限")
        case .fixGarbledNames: return String(localized: "修复乱码文件名")
        case .toJPEG: return String(localized: "转为 JPEG")
        case .toPNG: return String(localized: "转为 PNG")
        case .toHEIC: return String(localized: "转为 HEIC")
        case .toWebP: return String(localized: "转为 WebP")
        case .toICNS: return String(localized: "转为 ICNS 图标")
        case .toMacIconset: return String(localized: "生成 Mac 图标集")
        case .toIOSIconset: return String(localized: "生成 iOS 图标集")
        case .compressZip: return String(localized: "压缩为 ZIP")
        case .compress7z: return String(localized: "压缩为 7z")
        case .extractHere: return String(localized: "解压到当前文件夹")
        case .scanDisk: return String(localized: "分析磁盘占用")
        case .permanentDelete: return String(localized: "立即删除")
        }
    }

    /// 设置页里的一句话说明
    public var detail: String {
        switch self {
        case .fileInfo: return String(localized: "大小、日期、权限和校验值")
        case .copyPath: return String(localized: "多选时每行一个路径")
        case .copyName: return String(localized: "拷贝文件名，多选时每行一个")
        case .cut: return String(localized: "之后在目标文件夹右键“移到这里”，或在访达按 ⌥⌘V")
        case .newFolderWithName: return String(localized: "把文件放进与它同名的新文件夹")
        case .aliasToDesktop: return String(localized: "在桌面放一个指向原文件的替身")
        case .airDrop: return String(localized: "用隔空投送发给附近的设备")
        case .print: return String(localized: "用默认 App 打印")
        case .addToFavorites: return String(localized: "加入右键菜单的常用目录")
        case .dissolveFolder: return String(localized: "内容移到上一层，再把空文件夹移到废纸篓")
        case .setWallpaper: return String(localized: "应用到所有显示器")
        case .pinImage: return String(localized: "图片悬浮在所有窗口之上，双击关闭")
        case .screenshotHere: return String(localized: "框选截图并保存到当前文件夹")
        case .hideSelected: return String(localized: "设置隐藏标记，访达里不再显示")
        case .unhideSelected: return String(localized: "去掉隐藏标记")
        case .toggleExtension: return String(localized: "切换文件名后缀的显示")
        case .showHiddenFiles: return String(localized: "访达会重新打开以应用设置")
        case .hideHiddenFiles: return String(localized: "访达会重新打开以应用设置")
        case .lock: return String(localized: "防止误改和误删")
        case .unlock: return String(localized: "解除锁定")
        case .grantWriteAccess: return String(localized: "给当前用户加上读写权限，必要时请求管理员授权")
        case .fixGarbledNames: return String(localized: "修复 Windows 压缩包解压后的中文乱码")
        case .toJPEG, .toPNG, .toHEIC: return String(localized: "保存在原图旁边，不覆盖原文件")
        case .toWebP: return String(localized: "装了 cwebp 时用它压缩，否则生成无损 WebP")
        case .toICNS: return String(localized: "生成 macOS 图标文件")
        case .toMacIconset: return String(localized: "16 到 1024 像素的全套 PNG")
        case .toIOSIconset: return String(localized: "可直接拖进 Xcode 的 AppIcon.appiconset")
        case .compressZip: return String(localized: "不包含 .DS_Store 等系统文件")
        case .compress7z: return String(localized: "装了 7-Zip 时用它，否则用系统自带的 libarchive")
        case .extractHere: return String(localized: "支持 zip、7z、rar、tar 等格式，自动修复乱码")
        case .scanDisk: return String(localized: "找出占空间最多的文件夹和文件")
        case .permanentDelete: return String(localized: "不经过废纸篓，无法恢复")
        }
    }
}

extension ToolOption {
    public var title: String {
        switch self {
        case .pathPOSIX: return String(localized: "完整路径")
        case .pathTilde: return String(localized: "用 ~ 表示个人文件夹")
        case .pathQuoted: return String(localized: "加引号（适合终端）")
        case .confirmFirst: return String(localized: "删除前确认")
        case .deleteDirectly: return String(localized: "直接删除")
        }
    }
}

extension OpenMode {
    public var title: String {
        switch self {
        case .standard: return String(localized: "默认")
        case .newWindow: return String(localized: "新窗口")
        case .newTab: return String(localized: "新标签页")
        }
    }
}

extension BuiltinTemplate {
    public static func defaultTitle(_ id: String) -> String {
        switch id {
        case customID: return String(localized: "自定义文件…")
        case "txt": return String(localized: "文本文稿")
        case "md": return "Markdown"
        case "rtf": return String(localized: "RTF 文稿")
        case "docx": return String(localized: "Word 文档")
        case "xlsx": return String(localized: "Excel 工作簿")
        case "pptx": return String(localized: "PowerPoint 演示文稿")
        case "pages": return String(localized: "Pages 文稿")
        case "numbers": return String(localized: "Numbers 表格")
        case "key": return String(localized: "Keynote 演示文稿")
        case "wps": return String(localized: "WPS 文字")
        case "et": return String(localized: "WPS 表格")
        case "dps": return String(localized: "WPS 演示")
        case "html": return String(localized: "HTML 网页")
        case "json": return "JSON"
        case "xml": return "XML"
        case "csv": return String(localized: "CSV 表格")
        case "py": return String(localized: "Python 脚本")
        case "sh": return String(localized: "Shell 脚本")
        case "swift": return String(localized: "Swift 源文件")
        case "psd": return String(localized: "Photoshop 文档")
        case "ai": return String(localized: "Illustrator 文档")
        default: return id
        }
    }
}

extension FolderIconPreset {
    public static func defaultTitle(_ id: String) -> String {
        switch id {
        case "red": return String(localized: "红色")
        case "orange": return String(localized: "橙色")
        case "yellow": return String(localized: "黄色")
        case "green": return String(localized: "绿色")
        case "teal": return String(localized: "青色")
        case "purple": return String(localized: "紫色")
        case "pink": return String(localized: "粉色")
        case "graphite": return String(localized: "石墨色")
        case "code": return String(localized: "代码")
        case "terminal": return String(localized: "终端")
        case "apple": return "Apple"
        case "star": return String(localized: "星标")
        case "heart": return String(localized: "喜爱")
        case "photo": return String(localized: "图片")
        case "music": return String(localized: "音乐")
        case "film": return String(localized: "影片")
        case "book": return String(localized: "书籍")
        case "doc": return String(localized: "文稿")
        case "cloud": return String(localized: "云端")
        case "game": return String(localized: "游戏")
        case "work": return String(localized: "工作")
        case "school": return String(localized: "学习")
        case "archive": return String(localized: "归档")
        case "lock": return String(localized: "私密")
        default: return id
        }
    }
}
