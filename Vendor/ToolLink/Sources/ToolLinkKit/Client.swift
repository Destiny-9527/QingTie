import AppKit
import Darwin

@MainActor
public final class ToolLink {
    public init() {}
    private var listener: DispatchSourceRead?
    private let path = ToolChannel.path(getpid())

    public func start(_ destination: LocalTool, actions: Set<LinkAction>,
               receive: @escaping @MainActor @Sendable (ToolRequest, LocalTool) throws -> Void) throws {
        guard listener == nil else { return }
        guard LocalTool.current == destination else { throw ToolFailure.changed }
        let declared = destination.actions(in: Bundle.main.infoDictionary ?? [:])
        let registered = actions.intersection(declared)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ToolChannel.offline }
        do {
            unlink(path)
            try ToolChannel.address(path) { address, size in
                guard Darwin.bind(fd, address, size) == 0, chmod(path, 0o600) == 0,
                      listen(fd, 4) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw ToolChannel.offline }
            }
        } catch {
            close(fd)
            throw error
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "tools.inbox"))
        source.setCancelHandler { @Sendable in close(fd) }
        source.setEventHandler { @Sendable in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            defer { close(client) }
            do {
                guard fcntl(client, F_SETFL, 0) == 0 else { return }
                let sender = try ToolChannel.verify(client)
                let packet = try ToolChannel.read(ToolRequest.self, client)
                guard packet.destination == destination, packet.accepts(sender) else { return }
                guard registered.contains(packet.action) else {
                    try ToolChannel.write("此版本暂不支持该操作。", client)
                    return
                }
                let reply = DispatchQueue.main.sync {
                    do { try receive(packet, sender); return "" }
                    catch let issue as ToolFailure { return issue.message }
                    catch { return "未能处理联动内容，请检查所选材料。" }
                }
                try ToolChannel.write(reply, client)
            } catch { /* 对端断开或身份不匹配，不广播内容。 */ }
        }
        listener = source
        source.resume()
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        unlink(path)
    }

    @discardableResult
    public static func send(_ request: ToolRequest) async throws -> LinkOutcome {
        let tool = request.destination
        guard let caller = LocalTool.current, request.accepts(caller) else { throw ToolFailure.changed }
        let (status, package) = tool.resolve()
        if case .resume = request, package?.running == nil { return .bestEffort }
        if status == .multipleInstances { throw ToolFailure("请只保留一个\(tool.name)实例。") }
        guard let package, package.actions.contains(request.action) else {
            throw ToolFailure("未找到支持此操作的\(tool.name)，请检查安装版本。")
        }

        let app: NSRunningApplication
        if let running = package.running {
            app = running
        } else {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.addsToRecentItems = false
            do { app = try await NSWorkspace.shared.openApplication(at: package.url, configuration: config) }
            catch { throw ToolFailure.offline }
        }
        let pid = app.processIdentifier
        guard app.bundleIdentifier == tool.identifier,
              app.bundleURL?.resolvingSymlinksInPath().path == package.url.resolvingSymlinksInPath().path
        else { throw ToolFailure.changed }
        // 仅等待对端启动，发送后不得重放写入操作。
        for _ in 0..<60 {
            if FileManager.default.fileExists(atPath: ToolChannel.path(pid)) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let (latest, match) = tool.resolve()
        guard latest == .ready, match?.running?.processIdentifier == pid,
              match?.actions.contains(request.action) == true else { throw ToolFailure.changed }
        try await Task.detached(priority: .userInitiated) {
            try ToolChannel.exchange(request, pid: pid)
        }.value
        return request.action.outcome
    }
}
