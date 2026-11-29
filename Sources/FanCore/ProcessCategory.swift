import Foundation

/// 进程大类，资源页按它筛选
public enum ProcessCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case development, service, daily, utility, system, other

    public var id: Self { self }

    public var title: String {
        switch self {
        case .development: return String(localized: "开发")
        case .service: return String(localized: "服务")
        case .daily: return String(localized: "日常")
        case .utility: return String(localized: "工具")
        case .system: return String(localized: "系统")
        case .other: return String(localized: "其他")
        }
    }

    public var symbol: String {
        switch self {
        case .development: return "hammer"
        case .service: return "server.rack"
        case .daily: return "sun.max"
        case .utility: return "wrench.and.screwdriver"
        case .system: return "gearshape.2"
        case .other: return "questionmark.circle"
        }
    }
}

/// 进程的具体用途，每个用途属于一个大类
public enum ProcessKind: String, CaseIterable, Codable, Sendable {
    // 开发
    case ide, editor, terminal, runtime, buildTool, languageServer, versionControl, aiCoding, container,
         simulator, devServer, devUtility, debugger, commandLine
    // 服务
    case database, webServer, aiModel, proxy, networkService, backgroundAgent, updater
    // 日常
    case browser, communication, office, media, design, cloudSync, game, reading, aiChat, app
    // 工具
    case menuBarTool, security, utilityApp
    // 系统
    case systemComponent
    case unknown

    public var category: ProcessCategory {
        switch self {
        case .ide, .editor, .terminal, .runtime, .buildTool, .languageServer, .versionControl, .aiCoding, .container,
             .simulator, .devServer, .devUtility, .debugger, .commandLine:
            return .development
        case .database, .webServer, .aiModel, .proxy, .networkService, .backgroundAgent, .updater:
            return .service
        case .browser, .communication, .office, .media, .design, .cloudSync, .game, .reading, .aiChat, .app:
            return .daily
        case .menuBarTool, .security, .utilityApp:
            return .utility
        case .systemComponent:
            return .system
        case .unknown:
            return .other
        }
    }

    public var title: String {
        switch self {
        case .ide: return String(localized: "集成开发环境")
        case .editor: return String(localized: "代码编辑器")
        case .terminal: return String(localized: "终端与 Shell")
        case .runtime: return String(localized: "语言运行时")
        case .buildTool: return String(localized: "构建工具")
        case .languageServer: return String(localized: "语言服务")
        case .versionControl: return String(localized: "版本控制")
        case .aiCoding: return String(localized: "AI 编程助手")
        case .container: return String(localized: "容器与虚拟机")
        case .simulator: return String(localized: "模拟器")
        case .devServer: return String(localized: "开发服务器")
        case .devUtility: return String(localized: "开发辅助")
        case .debugger: return String(localized: "调试器")
        case .commandLine: return String(localized: "终端里启动")
        case .database: return String(localized: "数据库")
        case .webServer: return String(localized: "Web 服务器")
        case .aiModel: return String(localized: "本地 AI 模型")
        case .proxy: return String(localized: "代理与 VPN")
        case .networkService: return String(localized: "网络服务")
        case .backgroundAgent: return String(localized: "后台常驻")
        case .updater: return String(localized: "自动更新")
        case .browser: return String(localized: "浏览器")
        case .communication: return String(localized: "通讯")
        case .office: return String(localized: "办公")
        case .media: return String(localized: "影音")
        case .design: return String(localized: "设计")
        case .cloudSync: return String(localized: "云盘同步")
        case .game: return String(localized: "游戏")
        case .reading: return String(localized: "阅读与学习")
        case .aiChat: return String(localized: "AI 助手")
        case .app: return String(localized: "应用")
        case .menuBarTool: return String(localized: "菜单栏工具")
        case .security: return String(localized: "安全与密码")
        case .utilityApp: return String(localized: "实用工具")
        case .systemComponent: return String(localized: "系统组件")
        case .unknown: return String(localized: "未分类")
        }
    }
}

/// 分类所需的进程组信息，由 ProcessAnalyzer 或端口扫描填充
public struct ClassifierInput: Sendable {
    public var name: String
    public var bundleID: String?
    public var bundlePath: String?
    /// 组内各进程的可执行文件名与路径
    public var executableNames: [String]
    public var executablePaths: [String]
    public var isApp: Bool
    /// 只在菜单栏显示的 App（activationPolicy == .accessory）
    public var isAccessory: Bool
    /// Info.plist 里的 LSApplicationCategoryType
    public var appCategoryType: String?
    public var isListening: Bool
    public var protection: ProcessProtection?
    /// 祖先进程里有终端或 IDE，说明是开发者手动启动的
    public var startedFromDevHost: Bool
    /// 由 launchd 直接拉起（ppid == 1）
    public var isLaunchdChild: Bool

    public init(name: String, bundleID: String? = nil, bundlePath: String? = nil, executableNames: [String] = [],
                executablePaths: [String] = [], isApp: Bool = false, isAccessory: Bool = false,
                appCategoryType: String? = nil, isListening: Bool = false, protection: ProcessProtection? = nil,
                startedFromDevHost: Bool = false, isLaunchdChild: Bool = false) {
        self.name = name
        self.bundleID = bundleID
        self.bundlePath = bundlePath
        self.executableNames = executableNames
        self.executablePaths = executablePaths
        self.isApp = isApp
        self.isAccessory = isAccessory
        self.appCategoryType = appCategoryType
        self.isListening = isListening
        self.protection = protection
        self.startedFromDevHost = startedFromDevHost
        self.isLaunchdChild = isLaunchdChild
    }
}

/// 按 Bundle ID、可执行文件名、路径、启动来源和监听端口推断进程用途。纯逻辑，可测试。
public enum ProcessClassifier {
    public static func classify(_ input: ClassifierInput) -> ProcessKind {
        if input.protection == .selfApp { return .menuBarTool }
        if input.protection == .critical { return .systemComponent }

        if let id = input.bundleID, let kind = kind(forBundleID: id) { return kind }

        let names = ([input.name] + input.executableNames).map { $0.lowercased() }
        if let kind = names.lazy.compactMap({ kind(forExecutable: $0) }).first {
            // 运行时在监听端口，多半是正在跑的开发服务器
            if kind == .runtime, input.isListening { return .devServer }
            return kind
        }

        let paths = input.executablePaths + [input.bundlePath].compactMap { $0 }
        if paths.contains(where: { $0.contains("/Xcode.app/Contents/Developer/") || $0.contains("/Library/Developer/") }) {
            return .buildTool
        }
        if paths.contains(where: { $0.contains("/.vscode/extensions/") || $0.contains("/.cursor/extensions/") }) {
            return .languageServer
        }
        if let appName = input.bundlePath.map({ (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }),
           let kind = kind(forAppName: appName) {
            return kind
        }

        if input.startedFromDevHost { return input.isListening ? .devServer : .commandLine }

        if input.protection == .system { return .systemComponent }

        if input.isApp || input.isAccessory, let type = input.appCategoryType, let kind = kind(forAppCategory: type) {
            return kind
        }
        if input.isAccessory { return .menuBarTool }
        if input.isApp { return .app }

        if names.contains(where: { $0.contains("update") }) { return .updater }
        if input.isListening { return .networkService }
        if input.bundlePath != nil || input.isLaunchdChild { return .backgroundAgent }
        return .unknown
    }

    /// 终端、IDE 和终端复用器：它们的子进程视为开发者手动启动
    public static func isDevHost(executableName: String, path: String) -> Bool {
        let lower = executableName.lowercased()
        if devHostExecutables.contains(lower) { return true }
        guard let root = ProcessAnalyzer.bundleRoot(of: path) else { return false }
        let app = ((root as NSString).lastPathComponent as NSString).deletingPathExtension
        if let kind = kind(forAppName: app) { return [.terminal, .editor, .ide].contains(kind) }
        return devHostApps.contains(app)
    }

    // MARK: - 规则表

    private static let devHostExecutables: Set<String> = ["tmux", "screen", "zellij", "mosh-server"]
    private static let devHostApps: Set<String> = [
        "Terminal", "iTerm", "iTerm2", "Warp", "Ghostty", "kitty", "Alacritty", "WezTerm", "Hyper", "Tabby",
        "Visual Studio Code", "Visual Studio Code - Insiders", "Cursor", "Zed", "Windsurf", "VSCodium", "Nova",
        "Sublime Text", "Xcode",
    ]

    static func kind(forBundleID id: String) -> ProcessKind? {
        if let k = bundleIDs[id] { return k }
        for (prefix, k) in bundlePrefixes where id.hasPrefix(prefix) { return k }
        return nil
    }

    private static let bundlePrefixes: [(String, ProcessKind)] = [
        ("com.jetbrains.", .ide), ("com.google.Chrome", .browser), ("com.microsoft.edgemac", .browser),
        ("com.apple.iWork.", .office), ("com.omnigroup.", .office), ("com.adobe.Acrobat", .office),
        ("com.adobe.", .design), ("com.seriflabs.", .design), ("com.blizzard.", .game), ("com.riotgames.", .game),
        ("com.bjango.istatmenus", .menuBarTool), ("com.macpaw.CleanMyMac", .utilityApp), ("at.obdev.littlesnitch", .security),
        ("com.synology.", .cloudSync), ("com.sublimetext.", .editor), ("io.tailscale.ipn", .proxy),
        ("com.apple.dt.", .devUtility),
    ]

    private static let bundleIDs: [String: ProcessKind] = [
        // 开发
        "com.apple.dt.Xcode": .ide, "com.google.android.studio": .ide, "com.microsoft.visual-studio": .ide,
        "com.microsoft.VSCode": .editor, "com.microsoft.VSCodeInsiders": .editor, "com.vscodium": .editor,
        "com.todesktop.230313mzl4w4u92": .editor, "dev.zed.Zed": .editor, "com.exafunction.windsurf": .editor,
        "com.panic.Nova": .editor, "com.barebones.bbedit": .editor, "com.coteditor.CotEditor": .editor,
        "org.vim.MacVim": .editor, "com.qvacua.VimR": .editor,
        "com.apple.Terminal": .terminal, "com.googlecode.iterm2": .terminal, "dev.warp.Warp-Stable": .terminal,
        "com.mitchellh.ghostty": .terminal, "net.kovidgoyal.kitty": .terminal, "org.alacritty": .terminal,
        "com.github.wez.wezterm": .terminal, "co.zeit.hyper": .terminal, "org.tabby": .terminal,
        "com.fournova.Tower3": .versionControl, "com.DanPristupov.Fork": .versionControl,
        "com.github.GitHubClient": .versionControl, "com.torusknot.SourceTreeNotMAS": .versionControl,
        "com.sublimemerge": .versionControl,
        "com.docker.docker": .container, "dev.kdrag0n.MacVirt": .container, "com.utmapp.UTM": .container,
        "com.parallels.desktop.console": .container, "org.virtualbox.app.VirtualBox": .container,
        "com.vmware.fusion": .container,
        "com.apple.iphonesimulator": .simulator, "com.apple.CoreSimulator.SimulatorTrampoline": .simulator,
        "com.postmanlabs.mac": .devUtility, "com.charlesproxy.charles": .devUtility, "com.proxyman.NSProxy": .devUtility,
        "com.luckymarmot.Paw": .devUtility, "com.insomnia.app": .devUtility, "io.httpie.desktop": .devUtility,
        "com.tinyapp.TablePlus": .devUtility, "org.jkiss.dbeaver.core.product": .devUtility,
        "com.sequel-ace.sequel-ace": .devUtility, "com.kapeli.dashdoc": .devUtility, "com.apple.SFSymbols": .devUtility,
        "com.ridiculousfish.HexFiend": .devUtility, "com.openai.codex": .aiCoding,
        // 服务
        "com.electron.ollama": .aiModel, "ai.elementlabs.lmstudio": .aiModel,
        "com.west2online.ClashXPro": .proxy, "com.metacubex.ClashX.meta": .proxy,
        "io.github.clash-verge-rev.clash-verge-rev": .proxy, "com.nssurge.surge-mac": .proxy,
        "com.wireguard.macos": .proxy, "com.yanue.V2rayU": .proxy, "net.openvpn.connect.app": .proxy,
        "com.cloudflare.1dot1dot1dot1.macos": .proxy,
        // 日常
        "com.apple.Safari": .browser, "org.mozilla.firefox": .browser, "com.brave.Browser": .browser,
        "company.thebrowser.Browser": .browser, "com.operasoftware.Opera": .browser, "com.vivaldi.Vivaldi": .browser,
        "org.chromium.Chromium": .browser, "app.zen-browser.zen": .browser, "com.kagi.kagimacOS": .browser,
        "ai.perplexity.comet": .browser, "com.openai.atlas": .browser,
        "com.tencent.xinWeChat": .communication, "com.tencent.qq": .communication, "com.tinyspeck.slackmacgap": .communication,
        "com.hnc.Discord": .communication, "ru.keepcoder.Telegram": .communication, "org.telegram.desktop": .communication,
        "com.apple.MobileSMS": .communication, "com.apple.mail": .communication, "com.apple.FaceTime": .communication,
        "us.zoom.xos": .communication, "com.microsoft.teams2": .communication, "com.microsoft.teams": .communication,
        "com.microsoft.Outlook": .communication, "com.alibaba.DingTalkMac": .communication,
        "com.electron.lark": .communication, "com.bytedance.macos.feishu": .communication,
        "com.tencent.WeWorkMac": .communication, "com.tencent.meeting": .communication,
        "net.whatsapp.WhatsApp": .communication, "desktop.WhatsApp": .communication,
        "com.readdle.smartemail-Mac": .communication, "jp.naver.line.mac": .communication, "com.skype.skype": .communication,
        "com.microsoft.Word": .office, "com.microsoft.Excel": .office, "com.microsoft.Powerpoint": .office,
        "com.microsoft.onenote.mac": .office, "com.microsoft.to-do-mac": .office, "com.apple.Notes": .office,
        "com.apple.reminders": .office, "com.apple.iCal": .office, "com.apple.Preview": .office,
        "com.apple.TextEdit": .office, "com.apple.freeform": .office, "notion.id": .office, "md.obsidian": .office,
        "com.kingsoft.wpsoffice.mac": .office, "com.culturedcode.ThingsMac": .office, "abnerworks.Typora": .office,
        "com.evernote.Evernote": .office, "com.flexibits.fantastical2.mac": .office, "net.shinyfrog.bear": .office,
        "com.readdle.PDFExpert-Mac": .office, "com.lukilabs.lukiapp": .office, "com.linear": .office,
        "com.apple.Music": .media, "com.spotify.client": .media, "com.apple.TV": .media, "com.apple.podcasts": .media,
        "com.apple.Podcasts": .media, "com.colliderli.iina": .media, "org.videolan.vlc": .media,
        "com.netease.163music": .media, "com.tencent.QQMusicMac": .media, "com.apple.QuickTimePlayerX": .media,
        "com.apple.Photos": .media, "com.apple.FinalCut": .media, "com.apple.logic10": .media,
        "com.apple.garageband10": .media,
        "com.figma.Desktop": .design, "com.bohemiancoding.sketch3": .design, "com.pixelmatorteam.pixelmator.x": .design,
        "com.blackmagic-design.DaVinciResolve": .design, "org.blenderfoundation.blender": .design,
        "com.getdropbox.dropbox": .cloudSync, "com.google.drivefs": .cloudSync, "com.microsoft.OneDrive": .cloudSync,
        "com.baidu.BaiduNetdisk-mac": .cloudSync, "com.alicloud.smartdrive": .cloudSync,
        "com.valvesoftware.steam": .game, "com.epicgames.EpicGamesLauncher": .game,
        "com.apple.iBooksX": .reading, "com.apple.news": .reading, "com.apple.Dictionary": .reading,
        "com.eusoft.eudic": .reading, "com.ranchero.NetNewsWire-Evergreen": .reading, "org.zotero.zotero": .reading,
        "com.anthropic.claudefordesktop": .aiChat, "com.openai.chat": .aiChat, "ai.perplexity.mac": .aiChat,
        // 工具
        "com.surteesstudios.Bartender": .menuBarTool, "com.raycast.macos": .menuBarTool,
        "com.runningwithcrayons.Alfred": .menuBarTool, "com.lwouis.alt-tab-macos": .menuBarTool,
        "com.knollsoft.Rectangle": .menuBarTool, "com.hegenberg.BetterTouchTool": .menuBarTool,
        "cc.ffitch.shottr": .menuBarTool, "com.pasteapp.Paste": .menuBarTool, "net.matthewpalmer.Vanilla": .menuBarTool,
        "com.1password.1password": .security, "com.agilebits.onepassword7": .security, "com.bitwarden.desktop": .security,
        "com.objective-see.lulu.app": .security, "com.apple.Passwords": .security,
    ]

    /// 可执行文件名（小写）
    static func kind(forExecutable name: String) -> ProcessKind? {
        if let k = executables[name] { return k }
        if name.hasPrefix("python") || name.hasPrefix("ruby") || name.hasPrefix("php") && name != "php-fpm" { return .runtime }
        if name.hasPrefix("qemu-system") { return .container }
        if name.hasPrefix("git-") { return .versionControl }
        return nil
    }

    private static let executables: [String: ProcessKind] = {
        var m: [String: ProcessKind] = [:]
        func add(_ kind: ProcessKind, _ names: [String]) { for n in names { m[n] = kind } }
        add(.terminal, ["zsh", "-zsh", "bash", "-bash", "fish", "-fish", "sh", "nu", "tmux", "screen", "zellij"])
        add(.runtime, ["node", "nodejs", "deno", "bun", "java", "perl", "dotnet", "beam.smp", "erl", "elixir", "lua",
                       "luajit", "julia", "r", "rscript", "osascript"])
        add(.buildTool, ["make", "gmake", "cmake", "ninja", "cargo", "rustc", "swift", "swift-build", "swift-frontend",
                         "swiftc", "swift-driver", "clang", "clang++", "ld", "xcodebuild", "xcbbuildservice",
                         "swbbuildservice", "go", "npm", "npx", "pnpm", "yarn", "pip", "pip3", "uv", "poetry", "mvn",
                         "gradle", "bazel", "buck2", "esbuild", "turbo", "tsc", "ibtoold", "actool"])
        add(.languageServer, ["sourcekit-lsp", "sourcekitservice", "clangd", "rust-analyzer", "gopls", "pyright",
                              "pyright-langserver", "typescript-language-server", "tsserver", "jdtls",
                              "kotlin-language-server", "lua-language-server", "copilot-language-server", "ruff",
                              "basedpyright", "zls", "solargraph"])
        add(.versionControl, ["git", "gh", "hg", "svn", "lazygit", "git-lfs"])
        add(.aiCoding, ["claude", "codex", "aider", "gemini", "copilot", "cursor-agent", "opencode", "amp"])
        add(.container, ["docker", "com.docker.backend", "com.docker.vpnkit", "com.docker.virtualization", "vpnkit",
                         "limactl", "colima", "podman", "orbstack", "orbstack helper", "vboxheadless", "kubectl",
                         "minikube", "kind", "containerd", "dockerd", "container"])
        add(.simulator, ["simulator", "launchd_sim", "simulatortrampoline", "emulator", "qemu-system-aarch64-headless"])
        add(.debugger, ["lldb", "lldb-rpc-server", "debugserver", "gdb", "dtrace", "instruments"])
        add(.database, ["postgres", "postmaster", "mysqld", "mariadbd", "mongod", "mongos", "redis-server",
                        "valkey-server", "memcached", "clickhouse", "clickhouse-server", "influxd", "etcd", "cockroach",
                        "couchdb", "neo4j", "qdrant", "meilisearch", "typesense-server", "minio", "nats-server",
                        "mosquitto", "rabbitmq-server", "surreal", "dragonfly"])
        add(.webServer, ["nginx", "httpd", "caddy", "apache2", "traefik", "envoy", "haproxy", "lighttpd", "php-fpm"])
        add(.aiModel, ["ollama", "ollama_llama_server", "llama-server", "lms", "llamafile", "lm studio"])
        add(.proxy, ["mihomo", "clash", "clash-meta", "verge-mihomo", "sing-box", "v2ray", "xray", "trojan",
                     "ss-local", "sslocal", "tailscaled", "tailscale", "zerotier-one", "wireguard-go", "frpc", "frps",
                     "cloudflared", "ngrok", "privoxy", "openvpn"])
        return m
    }()

    /// 没有 Bundle ID 时按 .app 包名识别（例如主程序已退出的辅助进程）
    static func kind(forAppName name: String) -> ProcessKind? {
        switch name {
        case "Terminal", "iTerm", "iTerm2", "Warp", "Ghostty", "kitty", "Alacritty", "WezTerm", "Hyper", "Tabby":
            return .terminal
        case "Visual Studio Code", "Visual Studio Code - Insiders", "Cursor", "Zed", "Windsurf", "VSCodium", "Nova",
             "Sublime Text":
            return .editor
        case "Xcode", "Android Studio":
            return .ide
        case "Docker", "OrbStack":
            return .container
        default:
            let jetbrains = ["IntelliJ IDEA", "PyCharm", "WebStorm", "GoLand", "CLion", "PhpStorm", "RubyMine",
                             "DataGrip", "Rider", "RustRover", "Fleet", "Aqua", "DataSpell"]
            return jetbrains.contains(where: { name.hasPrefix($0) }) ? .ide : nil
        }
    }

    static func kind(forAppCategory type: String) -> ProcessKind? {
        let t = type.lowercased()
        if t.contains("games") { return .game }
        switch t.replacingOccurrences(of: "public.app-category.", with: "") {
        case "developer-tools": return .devUtility
        case "productivity", "business", "finance": return .office
        case "social-networking": return .communication
        case "music", "video", "photography", "entertainment": return .media
        case "graphics-design": return .design
        case "education", "reference", "news", "books": return .reading
        case "utilities": return .utilityApp
        default: return nil
        }
    }
}
