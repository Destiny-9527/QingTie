import AppKit
import Darwin
import Security

// 三个独立工程共用这份本机协议。内容只在用户主动操作后经已验证的连接发送。
enum LocalTool: String, CaseIterable, Sendable {
    case capture = "local.qingjie.capture"
    case clips = "local.qingtie.clipboard"
    case board = "local.glowboard.app"

    var name: String {
        switch self { case .capture: "轻截"; case .clips: "轻贴"; case .board: "GlowBoard" }
    }
    var identifier: String {
        rawValue + (Bundle.main.bundleIdentifier?.hasSuffix(".preview") == true ? ".preview" : "")
    }
    var location: URL? {
        let neighbor = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(name + ".app")
        let space = NSWorkspace.shared
        let candidates = [neighbor] + space.urlsForApplications(withBundleIdentifier: identifier)
        return candidates.first { url in
            guard let bundle = Bundle(url: url), bundle.bundleIdentifier == identifier else { return false }
            return bundle.object(forInfoDictionaryKey: "ToolHandoff") as? Bool == true
        }
    }
    var available: Bool { location != nil }
}

enum ToolPart: Codable, Equatable, Sendable {
    case text(String)
    case image(Data)
}

enum ToolRequest: Codable, Equatable, Sendable {
    enum Picture: String, Codable, Sendable { case edit, recognize, pin }
    case picture(Picture, Data, returnID: UUID? = nil)
    case resume(UUID)
    case note([ToolPart])
    case task(String)
    case queue([String])
    case take([ToolPart])

    var destination: LocalTool {
        switch self {
        case .picture: .capture
        case .task, .note: .board
        case .queue, .take, .resume: .clips
        }
    }

    func accepts(_ sender: LocalTool) -> Bool {
        switch self {
        case .picture(let action, _, _): sender == .clips || (sender == .board && action == .pin)
        case .note, .task: sender == .capture || sender == .clips
        case .queue, .resume: sender == .capture
        case .take: sender == .board
        }
    }
}

struct ToolFailure: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

@MainActor
final class ToolLink {
    private var listener: DispatchSourceRead?
    private let path = ToolChannel.path(getpid())

    func start(_ destination: LocalTool,
               receive: @escaping @MainActor @Sendable (ToolRequest, LocalTool) throws -> Void) throws {
        guard listener == nil else { return }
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
                let reply = DispatchQueue.main.sync {
                    do { try receive(packet, sender); return "" }
                    catch { return error.localizedDescription }
                }
                try ToolChannel.write(reply, client)
            } catch { /* 对端断开或身份不匹配，不广播内容。 */ }
        }
        listener = source
        source.resume()
    }

    func stop() {
        listener?.cancel()
        listener = nil
        unlink(path)
    }

    static func send(_ request: ToolRequest) async throws {
        let tool = request.destination
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: tool.identifier)
        let app: NSRunningApplication
        if let running = matches.first {
            guard matches.count == 1 else { throw ToolFailure("请只保留一个\(tool.name)实例。") }
            app = running
        } else {
            if case .resume = request { return }
            guard let url = tool.location else { throw ToolFailure("请安装支持联动的\(tool.name)。") }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.addsToRecentItems = false
            app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        }
        let pid = app.processIdentifier
        try await Task.detached(priority: .userInitiated) {
            // 只等待启动时套接字就绪。开始发送后不重放，避免重复建草稿或追加队列。
            for _ in 0..<60 {
                if FileManager.default.fileExists(atPath: ToolChannel.path(pid)) { break }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            try ToolChannel.exchange(request, pid: pid)
        }.value
    }
}

enum ToolChannel {
    static let offline = ToolFailure("联动应用未就绪，请确认已更新并打开对应应用。")
    static let interrupted = ToolFailure("联动中断，请先查看对方窗口。")
    static let limit = 132_000_000  // 轻贴 128 MB 附件加二进制封装

    static func path(_ pid: pid_t) -> String {
        FileManager.default.temporaryDirectory.appendingPathComponent("qt-link-1-\(pid)").path
    }

    static func address(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> Void) throws {
        var address = sockaddr_un()
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw offline }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            bytes.withUnsafeBytes { target.copyBytes(from: $0) }
        }
        let length = socklen_t(address.sun_len)
        try withUnsafePointer(to: &address) {
            try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { try body($0, length) }
        }
    }

    static func verify(_ fd: Int32, expected: pid_t? = nil) throws -> LocalTool {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout.size(ofValue: token))
        var uid: uid_t = 0, gid: gid_t = 0
        var timeout = timeval(tv_sec: 8, tv_usec: 0)
        var yes: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              getpeereid(fd, &uid, &gid) == 0, uid == geteuid(),
              getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == MemoryLayout.size(ofValue: token) else { throw offline }
        let pid = pid_t(token.val.5)
        let attributes = [kSecGuestAttributeAudit as String: withUnsafeBytes(of: token) { Data($0) }]
        var peer: SecCode?
        var requirement: SecRequirement?
        guard expected == nil || expected == pid,
              let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
              let tool = LocalTool.allCases.first(where: { $0.identifier == id }),
              SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &peer) == errSecSuccess,
              let peer,
              SecRequirementCreateWithString("identifier \"\(tool.identifier)\"" as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecCodeCheckValidity(peer, [], requirement) == errSecSuccess
        else { throw ToolFailure("无法确认本机应用身份。") }
        return tool
    }

    static func exchange(_ request: ToolRequest, pid: pid_t) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw offline }
        defer { close(fd) }
        try address(path(pid)) { address, length in
            guard Darwin.connect(fd, address, length) == 0 else { throw offline }
        }
        guard try verify(fd, expected: pid) == request.destination else { throw offline }
        try write(request, fd)
        let message = try read(String.self, fd)
        if !message.isEmpty { throw ToolFailure(message) }
    }

    static func write<T: Encodable>(_ value: T, _ fd: Int32) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode([value])
        guard data.count <= limit else { throw ToolFailure("内容过大，请分批发送。") }
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw interrupted }
                offset += count
            }
        }
        guard shutdown(fd, SHUT_WR) == 0 else { throw interrupted }
    }

    static func read<T: Decodable>(_ type: T.Type, _ fd: Int32) throws -> T {
        var bytes = [UInt8](repeating: 0, count: 65536)
        var data = Data()
        while true {
            let count = Darwin.read(fd, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0, count + data.count <= limit else { throw interrupted }
            if count == 0 { break }
            data.append(contentsOf: bytes.prefix(count))
        }
        guard let value = try PropertyListDecoder().decode([T].self, from: data).first else { throw interrupted }
        return value
    }
}
