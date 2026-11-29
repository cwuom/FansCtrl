// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacSteward",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "stewardd", targets: ["stewardd"]),
        .executable(name: "steward", targets: ["steward"]),
        .executable(name: "MacStewardApp", targets: ["MacStewardApp"]),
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
        .executableTarget(name: "MacStewardApp", dependencies: ["FanCore"]),
        .testTarget(name: "FanCoreTests", dependencies: ["FanCore"]),
        .testTarget(name: "MacStewardAppTests", dependencies: ["MacStewardApp"]),
    ]
)
