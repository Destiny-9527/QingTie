import AppKit
import Darwin
import Security

enum ToolChannel {
    static let offline = ToolFailure.offline
    static let interrupted = ToolFailure.interrupted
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

    static func verify(_ fd: Int32, expected: pid_t? = nil, action: LinkAction? = nil) throws -> LocalTool {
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
        if let action {
            // 运行中的对端必须实际声明该动作。不能借用磁盘上另一份应用的能力。
            var metadata: CFDictionary?
            var code: SecStaticCode?
            guard tool == action.provider,
                  SecCodeCopyStaticCode(peer, [], &code) == errSecSuccess, let code,
                  SecCodeCopySigningInformation(code, [], &metadata) == errSecSuccess,
                  let info = (metadata as? [String: Any])?[kSecCodeInfoPList as String] as? [String: Any],
                  tool.actions(in: info).contains(action) else { throw ToolFailure.changed }
        }
        return tool
    }

    static func exchange(_ request: ToolRequest, pid: pid_t) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw offline }
        defer { close(fd) }
        try address(path(pid)) { address, length in
            guard Darwin.connect(fd, address, length) == 0 else { throw offline }
        }
        guard try verify(fd, expected: pid, action: request.action) == request.destination else { throw offline }
        try write(request, fd)
        let message: String
        do { message = try read(String.self, fd) } catch { throw interrupted }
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
        guard let value = try? PropertyListDecoder().decode([T].self, from: data).first else { throw interrupted }
        return value
    }
}
