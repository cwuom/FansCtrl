import AppKit
import FinderKit
import FinderTools
import UniformTypeIdentifiers

/// 执行右键菜单里的动作。所有修改文件的操作都不覆盖已有文件，删除类操作默认先确认。
@MainActor
final class FinderActionRunner {
    unowned let assistant: FinderAssistant

    init(assistant: FinderAssistant) {
        self.assistant = assistant
    }

    private var config: FinderConfig { assistant.config }

    func perform(_ request: FinderRequest) async {
        let items = request.items.map { URL(fileURLWithPath: $0) }
        let container = request.container.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let targets = items.isEmpty ? container.map { [$0] } ?? [] : items
        do {
            switch request.action {
            case .tool(let tool): try await run(tool, items: items, targets: targets, container: container)
            case .newFile(let id): try await newFile(id, folder: creationFolder(items: items, container: container))
            case .open(let id): try await open(with: id, targets: targets)
            case .copyTo(let id): try await send(items, to: id, move: false)
            case .moveTo(let id): try await send(items, to: id, move: true)
            case .favorite(let id):
                if let f = config.favorites.first(where: { $0.id == id }) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: f.expandedPath, isDirectory: true))
                }
            case .folderIcon(let id): try setFolderIcon(id, folders: items)
            case .resetFolderIcon:
                for f in items { NSWorkspace.shared.setIcon(nil, forFile: f.path, options: []) }
                FinderHUD.show(.success, String(localized: "已恢复默认图标"), symbol: "folder")
            case .paste: try paste(into: creationFolder(items: items, container: container))
            case .openSettings: AppNavigation.shared.show(.finder)
            }
        } catch {
            report(error)
        }
    }

    /// 新建/粘贴的目标：选中单个文件夹时放进它，否则放在当前文件夹，都没有时放桌面
    private func creationFolder(items: [URL], container: URL?) -> URL {
        if items.count == 1, let v = try? items[0].resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
           v.isDirectory == true, v.isPackage != true {
            return items[0]
        }
        return container ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    private func report(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        FinderHUD.show(.failure, message)
    }

    // MARK: - 工具

    private func run(_ tool: ToolID, items: [URL], targets: [URL], container: URL?) async throws {
        let option = config.tool(tool)?.option
        switch tool {
        case .fileInfo:
            if targets.count == 1, let url = targets.first {
                AuxWindows.present(FileInfoView(url: url), title: url.lastPathComponent, size: NSSize(width: 460, height: 560))
            } else if !targets.isEmpty {
                AuxWindows.present(MultiFileInfoView(urls: targets), title: String(localized: "\(targets.count) 个项目的信息"),
                                   size: NSSize(width: 560, height: 600))
            }
        case .copyPath:
            let home = PathFormat.realHome
            let lines = targets.map { url -> String in
                switch option {
                case .pathTilde: return PathFormat.abbreviateTilde(url.path, home: home)
                case .pathQuoted: return PathFormat.shellQuoted(url.path)
                default: return url.path
                }
            }
            copyToPasteboard(lines.joined(separator: "\n"))
            FinderHUD.show(.success, targets.count == 1 ? String(localized: "已拷贝路径") : String(localized: "已拷贝 \(targets.count) 个路径"),
                           symbol: "doc.on.clipboard")
        case .copyName:
            copyToPasteboard(targets.map(\.lastPathComponent).joined(separator: "\n"))
            FinderHUD.show(.success, String(localized: "已拷贝名称"), symbol: "doc.on.clipboard")
        case .cut:
            assistant.setCut(items)
            // 同时放进剪贴板：在访达里按 ⌥⌘V 也能移动过去
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects(items as [NSURL])
            FinderHUD.show(.success, String(localized: "已剪切 \(items.count) 个项目，在目标文件夹右键选择“移到这里”"), symbol: "scissors")
        case .newFolderWithName:
            let folders = try FileOperations.newFolderWithName(items)
            FinderHUD.show(.success, String(localized: "已新建 \(folders.count) 个文件夹"), symbol: "folder.badge.plus")
        case .aliasToDesktop:
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
            for item in items { _ = try FileOperations.makeAlias(to: item, in: desktop) }
            FinderHUD.show(.success, String(localized: "已在桌面创建替身"), symbol: "arrowshape.turn.up.right")
        case .airDrop:
            guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: items) else {
                throw ActionError.message(String(localized: "隔空投送当前不可用，请检查无线局域网和蓝牙"))
            }
            NSApp.activate()
            service.perform(withItems: items)
        case .print:
            try printWithFinder(targets)
        case .addToFavorites:
            var added = 0
            for url in targets {
                let folder = isPlainFolder(url) ? url : url.deletingLastPathComponent()
                let path = PathFormat.abbreviateTilde(folder.path, home: PathFormat.realHome)
                guard !assistant.config.favorites.contains(where: { $0.expandedPath == folder.path }) else { continue }
                assistant.config.favorites.append(FolderEntry(path: path))
                added += 1
            }
            FinderHUD.show(.success, added == 0 ? String(localized: "已经在常用目录里了") : String(localized: "已添加到常用目录"),
                           symbol: "star.fill")
        case .dissolveFolder:
            var count = 0
            for folder in items { count += try FileOperations.dissolve(folder).count }
            FinderHUD.show(.success, String(localized: "已解散，移出 \(count) 个项目"), symbol: "rectangle.stack.badge.minus")
        case .setWallpaper:
            guard let image = items.first else { return }
            for screen in NSScreen.screens { try NSWorkspace.shared.setDesktopImageURL(image, for: screen, options: [:]) }
            FinderHUD.show(.success, String(localized: "已设为桌面墙纸"), symbol: "photo.on.rectangle")
        case .pinImage:
            if let image = items.first { try PinnedImageWindow.show(image) }
        case .screenshotHere:
            guard let folder = container else { return }
            try await screenshot(into: folder)
        case .hideSelected, .unhideSelected:
            try FileOperations.setHidden(items, hidden: tool == .hideSelected)
            FinderHUD.show(.success, tool == .hideSelected ? String(localized: "已隐藏") : String(localized: "已取消隐藏"),
                           symbol: tool.symbol)
        case .toggleExtension:
            try FileOperations.toggleExtensionHidden(items)
        case .showHiddenFiles, .hideHiddenFiles:
            try await setFinderShowsHidden(tool == .showHiddenFiles)
        case .lock, .unlock:
            try FileOperations.setLocked(targets, locked: tool == .lock)
            FinderHUD.show(.success, tool == .lock ? String(localized: "已锁定") : String(localized: "已取消锁定"), symbol: tool.symbol)
        case .grantWriteAccess:
            try await grantWrite(targets)
        case .fixGarbledNames:
            let renamed = try MojibakeFixer.fix(urls: targets)
            FinderHUD.show(renamed.isEmpty ? .info : .success,
                           renamed.isEmpty ? String(localized: "没有发现乱码文件名") : String(localized: "已修复 \(renamed.count) 个文件名"),
                           symbol: tool.symbol)
        case .toJPEG, .toPNG, .toHEIC, .toWebP, .toICNS, .toMacIconset, .toIOSIconset:
            guard let target = tool.imageTarget else { return }
            try await convert(items, to: target)
        case .compressZip:
            FinderHUD.show(.progress, String(localized: "正在压缩…"), progress: 0)
            let result = try await Task.detached {
                try Archiver.zip(items) { p in Task { @MainActor in FinderHUD.update(progress: p) } }
            }.value
            FinderHUD.show(.success, String(localized: "已压缩为“\(result.lastPathComponent)”"), symbol: "archivebox.fill")
        case .compress7z:
            FinderHUD.show(.progress, String(localized: "正在压缩为 7z…"))
            let result = try await Archiver.sevenZip(items)
            FinderHUD.show(.success, String(localized: "已压缩为“\(result.lastPathComponent)”"), symbol: "archivebox.fill")
        case .extractHere:
            for archive in items { try await extract(archive) }
        case .scanDisk:
            let folder = targets.first { isPlainFolder($0) } ?? container ?? targets.first?.deletingLastPathComponent()
            if let folder {
                AuxWindows.present(DiskUsageView(root: folder), title: String(localized: "磁盘占用"), size: NSSize(width: 620, height: 640))
            }
        case .permanentDelete:
            let identities = items.map(FileIdentity.init)
            if option != .deleteDirectly {
                let names = items.prefix(3).map { "“\($0.lastPathComponent)”" }.joined(separator: String(localized: "、"))
                let more = items.count > 3 ? String(localized: " 等 \(items.count) 个项目") : ""
                guard confirm(title: String(localized: "立即删除\(names)\(more)？"),
                              message: String(localized: "此操作不经过废纸篓，删除后无法恢复。"),
                              action: String(localized: "删除"), destructive: true,
                              icon: AlertIcon.symbol("trash.fill", color: .systemRed)) else { return }
            }
            // 确认框开着的时候文件可能被同步工具替换，只删除用户确认时看到的那些
            let unchanged = zip(items, identities).filter { url, id in id != nil && FileIdentity(url) == id }.map(\.0)
            try FileOperations.deletePermanently(unchanged)
            FinderHUD.show(.success, String(localized: "已删除 \(unchanged.count) 个项目"), symbol: "trash.fill")
        }
    }

    private func isPlainFolder(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func printWithFinder(_ urls: [URL]) throws {
        let list = urls.map { "POSIX file \(appleScriptString($0.path))" }.joined(separator: ", ")
        try runAppleScript("tell application id \"com.apple.finder\" to print {\(list)}")
    }

    private func screenshot(into folder: URL) async throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = String(localized: "截屏 \(formatter.string(from: Date())).png")
        // -i 交互式框选（按空格切换窗口截图），Esc 取消时不会生成文件，此时临时文件不存在，直接结束
        do {
            _ = try await FileOperations.writeThenPublish(name: name, in: folder) { tmp in
                _ = try await ProcessRunner.run("/usr/sbin/screencapture", ["-i", "-o", tmp.path], timeout: 600)
            }
            FinderHUD.show(.success, String(localized: "截图已保存"), symbol: "camera.viewfinder")
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }

    private func setFinderShowsHidden(_ show: Bool) async throws {
        let r = try await ProcessRunner.run("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", show ? "YES" : "NO"],
                                            timeout: 10)
        guard r.succeeded else { throw ActionError.message(r.errorSummary) }
        // 访达只在启动时读取这个设置，重新打开后窗口会自动恢复
        _ = try await ProcessRunner.run("/usr/bin/killall", ["Finder"], timeout: 10)
        assistant.refreshRuntime()
        FinderHUD.show(.success, show ? String(localized: "已显示隐藏文件") : String(localized: "已不再显示隐藏文件"),
                       symbol: show ? "eye" : "eye.slash")
    }

    private func grantWrite(_ urls: [URL]) async throws {
        let denied = FileOperations.grantWrite(urls)
        guard !denied.isEmpty else {
            FinderHUD.show(.success, String(localized: "已授予写入权限"), symbol: "checkmark.shield")
            return
        }
        guard confirm(title: String(localized: "有 \(denied.count) 个项目属于其他用户"),
                      message: String(localized: "需要管理员授权，为当前用户添加读写权限（访问控制列表），不会改变文件的所有者。"),
                      action: String(localized: "授权…"), destructive: false,
                      icon: AlertIcon.symbol("lock.open.fill", color: .systemOrange)) else { return }
        let user = NSUserName()
        let rule = "user:\(user) allow read,write,append,delete,add_file,add_subdirectory,delete_child,readattr,writeattr,readextattr,writeextattr,file_inherit,directory_inherit"
        // 只对含有失败项目的那几个选中项提权，按路径层级判断，避免 /a/b 把 /a/bc 也算进去
        let paths = Set(urls.filter { u in
            denied.contains { $0.path == u.path || $0.path.hasPrefix(u.path + "/") }
        }.map(\.path))
        let command = paths.map { "/bin/chmod -R +a \(PathFormat.shellQuoted(rule)) \(PathFormat.shellQuoted($0))" }.joined(separator: " && ")
        guard try runAppleScript("do shell script \(appleScriptString(command)) with administrator privileges") else { return }
        FinderHUD.show(.success, String(localized: "已授予写入权限"), symbol: "checkmark.shield")
    }

    private func convert(_ images: [URL], to target: ImageTarget) async throws {
        FinderHUD.show(.progress, String(localized: "正在转换 \(images.count) 张图片…"), progress: images.count > 1 ? 0 : nil)
        var outputs: [URL] = []
        var failures: [String] = []
        for (i, image) in images.enumerated() {
            do {
                outputs.append(try await Task.detached { try await ImageConverter.convert(image, to: target) }.value)
            } catch {
                failures.append("\(image.lastPathComponent)：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
            }
            if images.count > 1 { FinderHUD.update(progress: Double(i + 1) / Double(images.count)) }
        }
        if !failures.isEmpty { throw ActionError.message(failures.joined(separator: "\n")) }
        FinderHUD.show(.success, outputs.count == 1 ? String(localized: "已生成“\(outputs[0].lastPathComponent)”")
                           : String(localized: "已生成 \(outputs.count) 个文件"), symbol: "photo")
    }

    private func extract(_ archive: URL, password: String? = nil) async throws {
        FinderHUD.show(.progress, String(localized: "正在解压“\(archive.lastPathComponent)”…"))
        do {
            let result = try await Archiver.extract(archive, password: password)
            FinderHUD.show(.success, String(localized: "已解压到“\(result.lastPathComponent)”"), symbol: "shippingbox")
        } catch ArchiverError.passwordRequired {
            FinderHUD.hide()
            guard let pw = askPassword(for: archive) else { return }
            try await extract(archive, password: pw)
        }
    }

    // MARK: - 新建文件

    private func newFile(_ id: String, folder: URL) async throws {
        guard let template = config.newFile.templates.first(where: { $0.id == id }) else { return }
        var name: String?
        if template.fileExtension.isEmpty {
            guard let input = askText(title: String(localized: "新建文件"), message: String(localized: "输入文件名，包括后缀，例如 notes.md"),
                                      placeholder: String(localized: "未命名.txt"),
                                      icon: AlertIcon.symbol("doc.badge.plus", color: .systemBlue)) else { return }
            name = input
        }
        let url = try await TemplateFactory.create(template: template, named: name, in: folder)
        if config.newFile.playSound { NSSound(named: "Pop")?.play() }
        if config.newFile.autoOpen {
            NSWorkspace.shared.open(url)
        } else if config.newFile.autoRename {
            startRename(url)
        }
    }

    /// 在访达里选中新文件并按回车进入重命名。发送按键需要辅助功能权限，没有时只选中
    private func startRename(_ url: URL) {
        // 没选中新文件就不能按回车，否则会对访达里原本选中的别的项目开始重命名
        let selected = (try? runAppleScript("tell application id \"com.apple.finder\" to select (POSIX file \(appleScriptString(url.path)) as alias)")) ?? false
        guard selected, AXIsProcessTrusted(), let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            let src = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] {
                CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: down)?.postToPid(finder.processIdentifier)
            }
        }
    }

    // MARK: - 打开方式

    private func open(with id: String, targets: [URL]) async throws {
        guard let opener = config.openers.first(where: { $0.id == id }), let path = assistant.appPath(for: opener) else {
            throw ActionError.message(String(localized: "找不到这个 App，可能已被删除"))
        }
        let app = URL(fileURLWithPath: path)
        let isTerminal = opener.builtin?.isTerminal ?? false
        // 终端打开的是文件夹：选中文件时进入它所在的文件夹
        let folders = targets.map { isPlainFolder($0) ? $0 : $0.deletingLastPathComponent() }
        let urls = isTerminal ? Array(Set(folders)).sorted { $0.path < $1.path } : targets
        guard let first = urls.first else { return }

        switch opener.id {
        case "terminal", "iterm":
            // 终端和 iTerm2 自带“在此文件夹开新窗口/新标签页”的系统服务：shell 直接在目标文件夹启动，
            // 不用先开一个默认目录的 shell 再执行 cd，也不依赖 AppleScript 里的“当前窗口”
            let service = Self.terminalService(opener.id, tab: opener.mode == .newTab)
            let failed = urls.filter { !Self.performService(service, path: $0.path) }
            if failed.count < urls.count, let bundle = Bundle(url: app)?.bundleIdentifier {
                NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.activate()
            }
            guard !failed.isEmpty else { return }
            // 服务被用户在“键盘 > 服务”里关掉时回退：只把没打开的文件夹交给 App 直接打开（新窗口）
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            _ = try await NSWorkspace.shared.open(failed, withApplicationAt: app, configuration: config)
        case "warp":
            let action = opener.mode == .newTab ? "new_tab" : "new_window"
            var c = URLComponents(string: "warp://action/\(action)")!
            c.queryItems = [URLQueryItem(name: "path", value: first.path)]
            if let url = c.url { NSWorkspace.shared.open(url) }
        default:
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            _ = try await NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: config)
        }
    }

    /// 服务名就是对方 Info.plist 里 NSServices 的英文默认名
    nonisolated static func terminalService(_ opener: String, tab: Bool) -> String {
        switch (opener, tab) {
        case ("iterm", true): return "New iTerm2 Tab Here"
        case ("iterm", false): return "New iTerm2 Window Here"
        case (_, true): return "New Terminal Tab at Folder"
        default: return "New Terminal at Folder"
        }
    }

    /// 通过系统服务把文件夹交给终端。用独立的剪贴板，不影响用户的剪贴板内容。
    /// 只放服务声明的那一种类型：iTerm2 收到文件名和文本两种时会各开一个标签页
    static func performService(_ name: String, path: String) -> Bool {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        if name.contains("iTerm2") {
            let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")
            pb.declareTypes([filenames], owner: nil)
            pb.setPropertyList([path], forType: filenames)
        } else {
            pb.declareTypes([.string], owner: nil)
            pb.setString(path, forType: .string)
        }
        return NSPerformService(name, pb)
    }

    // MARK: - 拷贝 / 移动

    private func send(_ items: [URL], to id: String, move: Bool) async throws {
        let folder: URL
        if id.isEmpty {
            guard let picked = pickFolder(prompt: move ? String(localized: "移动到这里") : String(localized: "拷贝到这里")) else { return }
            folder = picked
        } else {
            guard let entry = config.sendToFolders.first(where: { $0.id == id }) else { return }
            folder = URL(fileURLWithPath: entry.expandedPath, isDirectory: true)
        }
        FinderHUD.show(.progress, move ? String(localized: "正在移动…") : String(localized: "正在拷贝…"))
        let result = try await Task.detached {
            move ? try FileOperations.move(items, to: folder) : try FileOperations.copy(items, to: folder)
        }.value
        let name = FileManager.default.displayName(atPath: folder.path)
        FinderHUD.show(.success, move ? String(localized: "已移动 \(result.count) 个项目到“\(name)”")
                           : String(localized: "已拷贝 \(result.count) 个项目到“\(name)”"), symbol: move ? "folder" : "doc.on.doc")
    }

    private func paste(into folder: URL) throws {
        // 只移动剪切时的那个文件；原位置已经换成别的文件（同名新文件）就不动它
        let items = assistant.cutItems.filter { url in
            guard let recorded = assistant.cutIdentities[url] else { return false }
            return FileIdentity(url) == recorded
        }
        guard !items.isEmpty else {
            assistant.setCut([])
            throw ActionError.message(String(localized: "剪切的项目已经不在原来的位置"))
        }
        // 逐个移动：中途失败时已移走的从剪切列表去掉，没移走的留着可以重试
        var failed: [URL] = []
        var errors: [String] = []
        var moved = 0
        for item in items {
            do {
                moved += try FileOperations.move([item], to: folder).count
            } catch {
                failed.append(item)
                errors.append("\(item.lastPathComponent)：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
            }
        }
        assistant.setCut(failed)
        if !errors.isEmpty { throw ActionError.message(errors.joined(separator: "\n")) }
        FinderHUD.show(.success, String(localized: "已移动 \(moved) 个项目"), symbol: "doc.on.clipboard")
    }


    // MARK: - 文件夹图标

    private func setFolderIcon(_ id: String, folders: [URL]) throws {
        guard let preset = config.folderIcons.first(where: { $0.id == id }) else { return }
        let image = FolderIconRenderer.image(for: preset, size: 1024)
        var failed: [String] = []
        for f in folders where !NSWorkspace.shared.setIcon(image, forFile: f.path, options: []) {
            failed.append(f.lastPathComponent)
        }
        if !failed.isEmpty {
            throw ActionError.message(String(localized: "无法修改图标：\(failed.joined(separator: String(localized: "、")))"))
        }
        FinderHUD.show(.success, String(localized: "已更换文件夹图标"), symbol: "paintpalette")
    }

    // MARK: - 对话框

    private func confirm(title: String, message: String, action: String, destructive: Bool, icon: NSImage) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.icon = icon
        alert.messageText = title
        alert.informativeText = message
        // 不用 .critical：它会画系统的黄色警告三角，再把自定义图标叠在角上；危险操作靠红色按钮和红色图标表达
        alert.alertStyle = .warning
        let button = alert.addButton(withTitle: action)
        button.hasDestructiveAction = destructive
        alert.addButton(withTitle: String(localized: "取消"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func askText(title: String, message: String, placeholder: String, icon: NSImage) -> String? {
        NSApp.activate()
        let alert = NSAlert()
        alert.icon = icon
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = placeholder
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "新建"))
        alert.addButton(withTitle: String(localized: "取消"))
        alert.window.initialFirstResponder = field
        // 默认选中主体部分，直接输入就能替换名字而保留后缀
        DispatchQueue.main.async {
            let base = (placeholder as NSString).deletingPathExtension
            field.currentEditor()?.selectedRange = NSRange(location: 0, length: (base as NSString).length)
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private func askPassword(for archive: URL) -> String? {
        NSApp.activate()
        let alert = NSAlert()
        alert.icon = AlertIcon.symbol("key.fill", color: .systemIndigo)
        alert.messageText = String(localized: "“\(archive.lastPathComponent)”需要密码")
        alert.informativeText = String(localized: "输入解压密码")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "解压"))
        alert.addButton(withTitle: String(localized: "取消"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }
        return field.stringValue
    }

    private func pickFolder(prompt: String) -> URL? {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}

enum ActionError: Error, LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

/// 拼进 AppleScript 的字符串字面量
func appleScriptString(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

/// 执行 AppleScript。用户在授权框里点了取消返回 false（不算错误，但调用方不能当成成功）
@MainActor
@discardableResult
func runAppleScript(_ source: String) throws -> Bool {
    var error: NSDictionary?
    NSAppleScript(source: source)?.executeAndReturnError(&error)
    if let error {
        if (error[NSAppleScript.errorNumber] as? Int) == -128 { return false }
        throw ActionError.message(error[NSAppleScript.errorMessage] as? String ?? String(localized: "脚本执行失败"))
    }
    return true
}
