import AppKit
import FinderKit
import ImageIO
import UniformTypeIdentifiers

public enum TemplateError: Error, LocalizedError {
    case appMissing(String)
    case scriptFailed(String)
    case sourceMissing(String)

    public var errorDescription: String? {
        switch self {
        case .appMissing(let app): return String(localized: "需要先安装 \(app)")
        case .scriptFailed(let m): return String(localized: "生成文档失败：\(m)")
        case .sourceMissing(let p): return String(localized: "模板文件不存在：\(p)")
        }
    }
}

/// 生成新文件的内容。办公文档生成真正可打开的空白文档，而不是改个后缀的空文件。
public enum TemplateFactory {
    /// 在 directory 里新建文件，返回实际路径（自动避开重名）
    @MainActor
    public static func create(template: TemplateItem, named name: String? = nil, in directory: URL) async throws -> URL {
        let ext = template.fileExtension
        let finalName: String
        if let name {
            // 用户输入的名字自带后缀时尊重它，并按它的后缀生成内容
            let clean = FileNaming.sanitized(name)
            finalName = ext.isEmpty || !FileNaming.split(clean).ext.isEmpty ? clean : FileNaming.join(clean, ext)
        } else {
            finalName = FileNaming.join(String(localized: "未命名"), ext.isEmpty ? "txt" : ext)
        }
        if let source = template.sourcePath, !FileManager.default.fileExists(atPath: source) {
            throw TemplateError.sourceMissing(source)
        }
        let contentType = FileNaming.split(finalName).ext.lowercased()
        // 先生成到隐藏的临时文件，完成后再改成正式名字，不会覆盖期间被别人占用的同名文件
        return try await FileOperations.writeThenPublish(name: finalName, in: directory) { tmp in
            if let source = template.sourcePath {
                try FileManager.default.copyItem(at: URL(fileURLWithPath: source), to: tmp)
            } else {
                try write(extension: contentType, to: tmp)
            }
        }
    }

    @MainActor
    public static func write(extension ext: String, to url: URL) throws {
        switch ext {
        case "docx", "wps", "docm", "dotx": try OfficeTemplates.docx().write(to: url)
        case "xlsx", "et", "xlsm": try OfficeTemplates.xlsx().write(to: url)
        case "pptx", "dps": try OfficeTemplates.pptx().write(to: url)
        case "pages": try iWork("com.apple.iWork.Pages", name: "Pages", to: url)
        case "numbers": try iWork("com.apple.iWork.Numbers", name: "Numbers", to: url)
        case "key": try iWork("com.apple.iWork.Keynote", name: "Keynote", to: url)
        case "psd": try blankImage(type: UTType("com.adobe.photoshop-image")!, to: url)
        case "ai", "pdf": try blankPDF(to: url)
        case "rtf": try Data(#"{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0\fswiss Helvetica;}}\f0\fs24 }"#.utf8).write(to: url)
        default:
            try Data(textContent(for: ext, name: FileNaming.split(url.lastPathComponent).base).utf8).write(to: url)
            if ext == "sh" || ext == "command" {
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
        }
    }

    static func textContent(for ext: String, name: String) -> String {
        switch ext {
        case "html", "htm":
            let escaped = name.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            return """
            <!doctype html>
            <html lang="\(Locale.current.language.languageCode?.identifier ?? "en")">
            <head>
              <meta charset="utf-8">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <title>\(escaped)</title>
            </head>
            <body>

            </body>
            </html>

            """
        case "json": return "{}\n"
        case "xml": return #"<?xml version="1.0" encoding="UTF-8"?>"# + "\n"
        case "sh", "command": return "#!/bin/bash\n\n"
        case "py": return "#!/usr/bin/env python3\n\n"
        default: return ""
        }
    }

    /// iWork 文档格式没有公开规范，交给对应 App 新建并保存（首次会请求自动化授权）
    @MainActor
    static func iWork(_ bundleID: String, name: String, to url: URL) throws {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil else {
            throw TemplateError.appMissing(name)
        }
        let path = url.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = """
        tell application id "\(bundleID)"
            set newDoc to make new document
            save newDoc in POSIX file "\(path)"
            close newDoc saving no
        end tell
        """
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            throw TemplateError.scriptFailed(error[NSAppleScript.errorMessage] as? String ?? "\(error)")
        }
    }

    /// 1920×1080 白色画布，ImageIO 会用 RLE 压缩，文件很小
    static func blankImage(type: UTType, to url: URL) throws {
        let w = 1920, h = 1080
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw TemplateError.scriptFailed("CGContext")
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        guard let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw TemplateError.scriptFailed("ImageIO")
        }
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: 72, kCGImagePropertyDPIHeight: 72] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw TemplateError.scriptFailed("ImageIO") }
    }

    /// Illustrator 能直接打开 PDF 兼容的 .ai，用一页空白 PDF 作为画板
    static func blankPDF(to url: URL) throws {
        var box = OfficeTemplates.usesLetter ? CGRect(x: 0, y: 0, width: 612, height: 792) : CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw TemplateError.scriptFailed("PDF") }
        ctx.beginPDFPage(nil)
        ctx.endPDFPage()
        ctx.closePDF()
    }
}
