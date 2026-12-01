import Foundation

// 应用扩展的入口由 Foundation 的 NSExtensionMain 接管：它负责和访达建立连接并实例化 Info.plist 里的主类。
// SwiftPM 没有 Xcode 那样的扩展模板，这里手动声明并调用。
@_silgen_name("NSExtensionMain")
private func NSExtensionMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32

exit(NSExtensionMain(CommandLine.argc, CommandLine.unsafeArgv))
