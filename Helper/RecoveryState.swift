import Foundation

enum RecoveryState {
    static let id = "local.qingtie.clipboard"
    static let preview = Bundle.main.bundleIdentifier == id + ".preview"
    static let service = "local.qingtie.recovery.plist"
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(preview ? "QingTiePreview" : "QingTie", isDirectory: true)
    }
    static var marker: URL { root.appendingPathComponent("session") }
    static var armed: Bool { FileManager.default.fileExists(atPath: marker.path) }
    static func arm() throws {
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data().write(to: marker, options: .atomic)
    }
    static func disarm() { try? FileManager.default.removeItem(at: marker) }
}

struct RecoveryPolicy {
    private var attempts = [Date]()
    private var missing: Date?
    private var observed = false
    // 仅恢复本登录会话中见过的主进程，旧标记不能触发开机启动。
    mutating func shouldLaunch(running: Bool, armed: Bool, now: Date) -> Bool {
        guard armed else {
            self = RecoveryPolicy()
            return false
        }
        if running {
            observed = true
            missing = nil
            return false
        }
        guard observed else { return false }
        if missing == nil { missing = now }
        attempts.removeAll { now.timeIntervalSince($0) >= 300 }
        guard attempts.count < 3 else {
            observed = false
            return false
        }
        let wait = [3.0, 10.0, 30.0][attempts.count]
        guard let missing, now.timeIntervalSince(missing) >= wait else { return false }
        self.missing = now
        attempts.append(now)
        return true
    }
}
