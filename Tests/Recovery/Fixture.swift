import AppKit

@main enum Fixture {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        try RecoveryState.arm()
        let db = try History(folder: RecoveryState.root)
        let recovered = CommandLine.arguments.contains("--recovered")
        if !recovered { try db.add(Incoming(kind: .text, text: "手动测试内容"), source: .unknown) }
        guard db.items.count == 1, db.items[0].text == "手动测试内容" else { exit(2) }
        let name = recovered ? "recovered" : "initial"
        try String(getpid()).write(
            to: RecoveryState.root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        let cutoff = Date().addingTimeInterval(40)
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            if Date() > cutoff
                || FileManager.default.fileExists(
                    atPath: RecoveryState.root.appendingPathComponent("quit").path)
            {
                RecoveryState.disarm()
                app.terminate(nil)
            }
        }
        app.run()
    }
}
