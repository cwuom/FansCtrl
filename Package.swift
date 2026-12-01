// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacSteward",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "stewardd", targets: ["stewardd"]),
        .executable(name: "steward", targets: ["steward"]),
        .executable(name: "MacStewardApp", targets: ["MacStewardApp"]),
        .executable(name: "MacStewardFinder", targets: ["MacStewardFinder"]),
    ],
    targets: [
        .target(name: "CSMC", linkerSettings: [.linkedFramework("IOKit")]),
        .target(
            name: "FanCore",
            dependencies: ["CSMC"],
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("SystemConfiguration")]
        ),
        .executableTarget(name: "stewardd", dependencies: ["FanCore"]),
        .executableTarget(name: "steward", dependencies: ["FanCore"]),
        // 右键助手：FinderKit 是扩展与 App 共用的设置和菜单模型，FinderTools 是只在 App 里运行的文件操作
        .target(name: "FinderKit", linkerSettings: [.linkedFramework("AppKit")]),
        .target(name: "FinderTools", dependencies: ["FinderKit"],
                linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("ImageIO")]),
        // 访达扩展的可执行文件，由 scripts/build-app.sh 组装成 .appex
        .executableTarget(name: "MacStewardFinder", dependencies: ["FinderKit"],
                          linkerSettings: [.linkedFramework("FinderSync")]),
        .executableTarget(name: "MacStewardApp", dependencies: ["FanCore", "FinderKit", "FinderTools"],
                          linkerSettings: [.linkedFramework("FinderSync")]),
        .testTarget(name: "FanCoreTests", dependencies: ["FanCore"]),
        .testTarget(name: "FinderKitTests", dependencies: ["FinderKit", "FinderTools"]),
        .testTarget(name: "MacStewardAppTests", dependencies: ["MacStewardApp"]),
    ]
)
