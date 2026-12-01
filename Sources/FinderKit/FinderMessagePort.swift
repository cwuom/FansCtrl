import Foundation

/// 扩展 → 主程序的动作请求通道（Mach 消息端口）。
///
/// 分布式通知谁都能发，不适合用来传“删除这些文件”之类的请求。端口名只有在签名里带着
/// mach-lookup 例外权限的沙盒进程才能查到，所以其他沙盒 App 无法冒充扩展发请求。
public enum FinderMessagePort {
    public static let name = "com.macsteward.app.finder-request"

    /// 主程序这一侧：注册端口，把收到的请求交给 handler（在主线程调用）
    public final class Server {
        private var port: CFMessagePort?
        private var source: CFRunLoopSource?
        fileprivate let handler: (FinderRequest) -> Void

        public init?(name: String = FinderMessagePort.name, handler: @escaping (FinderRequest) -> Void) {
            self.handler = handler
            var context = CFMessagePortContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
            context.info = Unmanaged.passUnretained(self).toOpaque()
            let callback: CFMessagePortCallBack = { _, _, data, info in
                guard let info, let data = data as Data?,
                      let request = try? JSONDecoder().decode(FinderRequest.self, from: data) else { return nil }
                Unmanaged<Server>.fromOpaque(info).takeUnretainedValue().handler(request)
                return nil
            }
            var shouldFree: DarwinBoolean = false
            guard let port = CFMessagePortCreateLocal(nil, name as CFString, callback, &context, &shouldFree) else { return nil }
            self.port = port
            source = CFMessagePortCreateRunLoopSource(nil, port, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        deinit { invalidate() }

        public func invalidate() {
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            if let port { CFMessagePortInvalidate(port) }
            port = nil
            source = nil
        }
    }

    /// 扩展这一侧：发送一条请求。主程序没运行（端口不存在）或发送失败时返回 false
    public static func send(_ request: FinderRequest, name: String = FinderMessagePort.name) -> Bool {
        guard let data = try? JSONEncoder().encode(request),
              let port = CFMessagePortCreateRemote(nil, name as CFString) else { return false }
        defer { CFMessagePortInvalidate(port) }
        // 单向发送，不等回复；主程序处理动作可能要弹窗，不能让访达的菜单等着
        let status = CFMessagePortSendRequest(port, 0, data as CFData, 2, 0, nil, nil)
        return status == kCFMessagePortSuccess
    }
}
