import Darwin
import Foundation
import Testing
@testable import FanCore

@Suite struct ProcessClassifierTests {
    private func kind(_ name: String, bundleID: String? = nil, bundlePath: String? = nil, path: String = "",
                      isApp: Bool = false, accessory: Bool = false, appCategory: String? = nil, listening: Bool = false,
                      protection: ProcessProtection? = nil, devHost: Bool = false, launchd: Bool = false) -> ProcessKind {
        ProcessClassifier.classify(ClassifierInput(
            name: name, bundleID: bundleID, bundlePath: bundlePath, executableNames: [name], executablePaths: [path],
            isApp: isApp, isAccessory: accessory, appCategoryType: appCategory, isListening: listening,
            protection: protection, startedFromDevHost: devHost, isLaunchdChild: launchd
        ))
    }

    @Test func knownAppsByBundleID() {
        #expect(kind("Xcode", bundleID: "com.apple.dt.Xcode", isApp: true) == .ide)
        #expect(kind("IntelliJ IDEA", bundleID: "com.jetbrains.intellij", isApp: true) == .ide)
        #expect(kind("Google Chrome", bundleID: "com.google.Chrome", isApp: true) == .browser)
        #expect(kind("微信", bundleID: "com.tencent.xinWeChat", isApp: true) == .communication)
        #expect(kind("Acrobat", bundleID: "com.adobe.Acrobat.Pro", isApp: true) == .office, "Acrobat 要先于 com.adobe. 前缀匹配")
        #expect(kind("Photoshop", bundleID: "com.adobe.Photoshop", isApp: true) == .design)
        #expect(kind("Notes", bundleID: "com.apple.Notes", isApp: true, protection: .system) == .office,
                "系统目录里的 Apple 应用按用途归类，而不是一律算系统")
    }

    @Test func developmentExecutables() {
        #expect(kind("node", path: "/opt/homebrew/bin/node") == .runtime)
        #expect(kind("node", path: "/opt/homebrew/bin/node", listening: true) == .devServer)
        #expect(kind("python3.12", listening: true) == .devServer)
        #expect(kind("git", path: "/usr/bin/git", protection: .system) == .versionControl)
        #expect(kind("zsh", path: "/bin/zsh", protection: .system) == .terminal)
        #expect(kind("sourcekit-lsp") == .languageServer)
        #expect(kind("claude") == .aiCoding)
        #expect(kind("qemu-system-aarch64") == .container)
        #expect(kind("Code Helper", path: "/Users/me/.vscode/extensions/x/bin/server") == .languageServer)
        #expect(kind("swift-frontend", path: "/Applications/Xcode.app/Contents/Developer/Toolchains/x/swift-frontend") == .buildTool)
    }

    @Test func servicesAndBackground() {
        #expect(kind("postgres", launchd: true) == .database)
        #expect(kind("redis-server", listening: true) == .database)
        #expect(kind("nginx") == .webServer)
        #expect(kind("ollama", listening: true) == .aiModel)
        #expect(kind("mihomo") == .proxy)
        #expect(kind("GoogleUpdater", launchd: true) == .updater)
        #expect(kind("mystery-daemon", listening: true) == .networkService)
        #expect(kind("mystery-agent", launchd: true) == .backgroundAgent)
        #expect(kind("mystery") == .unknown)
    }

    @Test func startedFromTerminalCountsAsDevelopment() {
        #expect(kind("mytool", devHost: true) == .commandLine)
        #expect(kind("mytool", listening: true, devHost: true) == .devServer)
    }

    @Test func appFallbacks() {
        #expect(kind("Bar", bundleID: "x.bar", isApp: false, accessory: true) == .menuBarTool)
        #expect(kind("Shot", bundleID: "x.shot", isApp: true, appCategory: "public.app-category.photography") == .media)
        #expect(kind("Chess", bundleID: "x.chess", isApp: true, appCategory: "public.app-category.board-games") == .game)
        #expect(kind("Dev", bundleID: "x.dev", isApp: true, appCategory: "public.app-category.developer-tools") == .devUtility)
        #expect(kind("Thing", bundleID: "x.thing", isApp: true) == .app)
        #expect(kind("Finder", protection: .critical) == .systemComponent)
        #expect(kind("MacSteward", protection: .selfApp) == .menuBarTool)
        #expect(kind("cfprefsd", path: "/usr/sbin/cfprefsd", protection: .system, launchd: true) == .systemComponent)
        #expect(kind("Helper", bundlePath: "/Applications/Cursor.app") == .editor, "主程序已退出的辅助进程按包名识别")
    }

    @Test func everyKindHasCategoryAndTitle() {
        for k in ProcessKind.allCases {
            #expect(!k.title.isEmpty)
            #expect(ProcessCategory.allCases.contains(k.category))
        }
    }

    @Test func devHosts() {
        #expect(ProcessClassifier.isDevHost(executableName: "Terminal",
                                            path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"))
        #expect(ProcessClassifier.isDevHost(executableName: "Code Helper",
                                            path: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper"))
        #expect(ProcessClassifier.isDevHost(executableName: "tmux", path: "/opt/homebrew/bin/tmux"))
        #expect(!ProcessClassifier.isDevHost(executableName: "Safari", path: "/Applications/Safari.app/Contents/MacOS/Safari"))
    }
}

@Suite struct AnalyzerClassificationTests {
    private func proc(_ pid: Int32, _ path: String, ppid: Int32, start: Double = 1000) -> ProcessSample {
        ProcessSample(pid: pid, ppid: ppid, uid: 501, name: (path as NSString).lastPathComponent, path: path,
                      cpuTimeNs: 0, footprint: 10 * 1_048_576, startTime: start)
    }

    @Test func classifiesViaAncestryAndListening() throws {
        let terminal = "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"
        let samples = [
            proc(100, terminal, ppid: 1),
            proc(101, "/bin/zsh", ppid: 100),
            proc(102, "/Users/me/bin/mytool", ppid: 101, start: 2000),
            proc(103, "/opt/homebrew/bin/node", ppid: 101, start: 1500),
            proc(104, "/Users/me/bin/agent", ppid: 1),
        ]
        var a = ProcessAnalyzer()
        let groups = a.update(samples: samples, apps: [], frontmostPID: nil, selfPID: 999, totalMemory: 16 << 30,
                              now: 0, listeningPIDs: [103])
        func group(_ pid: Int32) throws -> ProcessGroup { try #require(groups.first { $0.pids.contains(pid) }) }
        #expect(try group(102).kind == .commandLine)
        #expect(try group(102).category == .development)
        #expect(try group(103).kind == .devServer)
        #expect(try group(103).isListening)
        #expect(try group(103).startedAt == 1500)
        #expect(try group(104).kind == .backgroundAgent)
        #expect(try group(101).kind == .terminal)
    }

    @Test func ancestryWalkIsBoundedOnCycles() {
        let samples = [
            ProcessSample(pid: 10, ppid: 11, uid: 501, name: "a", path: "/x/a", cpuTimeNs: 0, footprint: 0, startTime: 1),
            ProcessSample(pid: 11, ppid: 10, uid: 501, name: "b", path: "/x/b", cpuTimeNs: 0, footprint: 0, startTime: 1),
        ]
        let byPID = Dictionary(uniqueKeysWithValues: samples.map { ($0.pid, $0) })
        #expect(!ProcessAnalyzer.startedFromDevHost([samples[0]], inGroup: [10], byPID: byPID))
    }
}

@Suite struct ProcessInspectorTests {
    @Test func parsesProcArgs2Layout() {
        var data = withUnsafeBytes(of: Int32(3)) { Array($0) }
        data += Array("/usr/local/bin/node".utf8) + [0, 0, 0, 0]
        for a in ["node", "server.js", "--port=3000"] { data += Array(a.utf8) + [0] }
        data += Array("SECRET=1".utf8) + [0]
        #expect(ProcessInspector.parseProcArgs2(data) == ["node", "server.js", "--port=3000"])
        #expect(ProcessInspector.parseProcArgs2([1, 0]) == nil)
        #expect(ProcessInspector.parseProcArgs2(withUnsafeBytes(of: Int32(2)) { Array($0) } + Array("x".utf8) + [0, 0] + Array("a".utf8)) == nil,
                "参数不完整时返回 nil")
    }

    @Test func readsOwnProcess() throws {
        let args = try #require(ProcessInspector.arguments(pid: getpid()))
        #expect(!args.isEmpty)
        let cwd = try #require(ProcessInspector.workingDirectory(pid: getpid()))
        #expect(URL(fileURLWithPath: cwd).standardizedFileURL == URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL)
        #expect(ProcessInspector.displayCommand(["/opt/homebrew/bin/node", "my app.js"]) == "node \"my app.js\"")
    }
}
