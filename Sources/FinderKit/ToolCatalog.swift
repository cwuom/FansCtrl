import Foundation

/// 工具箱里的每个动作。rawValue 会写进配置文件，改名要做迁移。
public enum ToolID: String, Codable, CaseIterable, Sendable {
    case fileInfo
    case copyPath
    case copyName
    case cut
    case newFolderWithName
    case aliasToDesktop
    case airDrop
    case print
    case addToFavorites
    case dissolveFolder
    case setWallpaper
    case pinImage
    case screenshotHere
    case hideSelected
    case unhideSelected
    case toggleExtension
    case showHiddenFiles
    case hideHiddenFiles
    case lock
    case unlock
    case grantWriteAccess
    case fixGarbledNames
    case toJPEG
    case toPNG
    case toHEIC
    case toWebP
    case toICNS
    case toMacIconset
    case toIOSIconset
    case compressZip
    case compress7z
    case extractHere
    case scanDisk
    case permanentDelete

    /// 菜单里的分组，相邻的不同分组之间插分隔线；图片转换可以合并成子菜单
    public enum Group: String, Sendable, CaseIterable {
        case info, organize, share, visibility, permission, image, archive, danger
    }

    /// 动作对选中内容的要求，不满足时菜单里不出现
    public enum Requirement: Sendable {
        /// 有选中项时作用于选中项，没有时作用于当前文件夹
        case itemsOrContainer
        /// 至少一个选中项
        case items
        /// 选中项全是普通文件（不含文件夹和 App 包）
        case files
        /// 选中项全是文件夹（不含 App 包）
        case folders
        /// 选中项全是可转换的图片
        case images
        /// 恰好一张图片
        case singleImage
        /// 选中项全是压缩包
        case archives
        /// 只在空白处（没有选中项）出现
        case containerOnly
    }

    public var group: Group {
        switch self {
        case .fileInfo, .copyPath, .copyName, .scanDisk: return .info
        case .cut, .newFolderWithName, .aliasToDesktop, .addToFavorites, .dissolveFolder, .fixGarbledNames: return .organize
        case .airDrop, .print, .setWallpaper, .pinImage, .screenshotHere: return .share
        case .hideSelected, .unhideSelected, .toggleExtension, .showHiddenFiles, .hideHiddenFiles: return .visibility
        case .lock, .unlock, .grantWriteAccess: return .permission
        case .toJPEG, .toPNG, .toHEIC, .toWebP, .toICNS, .toMacIconset, .toIOSIconset: return .image
        case .compressZip, .compress7z, .extractHere: return .archive
        case .permanentDelete: return .danger
        }
    }

    public var requirement: Requirement {
        switch self {
        case .fileInfo, .copyPath, .copyName, .print, .scanDisk, .lock, .unlock, .grantWriteAccess, .fixGarbledNames:
            return .itemsOrContainer
        case .cut, .aliasToDesktop, .airDrop, .addToFavorites, .hideSelected, .unhideSelected, .toggleExtension,
             .compressZip, .compress7z, .permanentDelete:
            return .items
        case .newFolderWithName: return .files
        case .dissolveFolder: return .folders
        case .setWallpaper, .pinImage: return .singleImage
        case .toJPEG, .toPNG, .toHEIC, .toWebP, .toICNS, .toMacIconset, .toIOSIconset: return .images
        case .extractHere: return .archives
        case .screenshotHere, .showHiddenFiles, .hideHiddenFiles: return .containerOnly
        }
    }

    /// 只对特定类型的选中项出现的动作（图片、压缩包、文件夹）。菜单收拢时它们仍留在第一层
    public var isContextual: Bool {
        switch requirement {
        case .images, .singleImage, .archives, .folders: return true
        default: return false
        }
    }

    /// SF Symbol 名称。菜单里统一用单色符号，和系统菜单的图标风格一致
    public var symbol: String {
        switch self {
        case .fileInfo: return "info.circle"
        case .copyPath: return "point.topleft.down.to.point.bottomright.curvepath"
        case .copyName: return "character.cursor.ibeam"
        case .cut: return "scissors"
        case .newFolderWithName: return "folder.badge.plus"
        case .aliasToDesktop: return "arrowshape.turn.up.right"
        case .airDrop: return "airplayaudio"
        case .print: return "printer"
        case .addToFavorites: return "star"
        case .dissolveFolder: return "rectangle.stack.badge.minus"
        case .setWallpaper: return "photo.on.rectangle"
        case .pinImage: return "pin"
        case .screenshotHere: return "camera.viewfinder"
        case .hideSelected: return "eye.slash"
        case .unhideSelected: return "eye"
        case .toggleExtension: return "textformat.characters.dottedunderline"
        case .showHiddenFiles: return "eye.circle"
        case .hideHiddenFiles: return "eye.slash.circle"
        case .lock: return "lock"
        case .unlock: return "lock.open"
        case .grantWriteAccess: return "pencil.and.list.clipboard"
        case .fixGarbledNames: return "character.textbox"
        case .toJPEG, .toPNG, .toHEIC, .toWebP: return "photo"
        case .toICNS, .toMacIconset: return "app.dashed"
        case .toIOSIconset: return "apps.iphone"
        case .compressZip, .compress7z: return "archivebox"
        case .extractHere: return "shippingbox.and.arrow.backward"
        case .scanDisk: return "chart.pie"
        case .permanentDelete: return "trash.slash"
        }
    }

    /// 首次使用时默认打开的动作。只开访达自己没有的常用项；
    /// 图片转换、解压、显示隐藏文件只在适用时出现，平时不占菜单
    public var enabledByDefault: Bool {
        switch self {
        case .copyPath, .cut, .scanDisk, .toJPEG, .toPNG, .toHEIC, .toWebP, .extractHere, .showHiddenFiles, .hideHiddenFiles:
            return true
        default:
            return false
        }
    }

    /// 输出图片格式，非图片转换动作为 nil
    public var imageTarget: ImageTarget? {
        switch self {
        case .toJPEG: return .jpeg
        case .toPNG: return .png
        case .toHEIC: return .heic
        case .toWebP: return .webp
        case .toICNS: return .icns
        case .toMacIconset: return .macIconset
        case .toIOSIconset: return .iosIconset
        default: return nil
        }
    }

    /// 动作的选项（下拉框），没有选项的动作为空
    public var options: [ToolOption] {
        switch self {
        case .copyPath: return [.pathPOSIX, .pathTilde, .pathQuoted]
        case .permanentDelete: return [.confirmFirst, .deleteDirectly]
        default: return []
        }
    }
}

public enum ImageTarget: String, Codable, Sendable, CaseIterable {
    case jpeg, png, heic, webp, icns, macIconset, iosIconset

    /// 输出扩展名（图标集是文件夹）
    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .webp: return "webp"
        case .icns: return "icns"
        case .macIconset: return "iconset"
        case .iosIconset: return "appiconset"
        }
    }
}

/// 动作选项。rawValue 写入配置
public enum ToolOption: String, Codable, Sendable, CaseIterable {
    case pathPOSIX, pathTilde, pathQuoted
    case confirmFirst, deleteDirectly
}

/// 文件类型判断，扩展和 App 共用，避免两边列表不一致
public enum FileKinds {
    public static let images: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tif", "tiff", "bmp", "avif", "jp2", "ico", "icns", "psd", "tga",
        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2",
    ]

    /// 能解的压缩包。按后缀匹配，tar.gz 这类双后缀另外处理
    public static let archives: Set<String> = [
        "zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "lzma", "iso", "cpio", "xar", "cab", "lha", "lzh",
    ]

    public static func isImage(path: String) -> Bool {
        images.contains((path as NSString).pathExtension.lowercased())
    }

    public static func isArchive(path: String) -> Bool {
        archives.contains((path as NSString).pathExtension.lowercased())
    }
}
