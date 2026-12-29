import AppKit

@main
enum RecoveryAgent {
    static var policy = RecoveryPolicy()
    static var quitting = false
    static func check() {
        guard !quitting else { return }
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: RecoveryState.id).isEmpty
        guard policy.shouldLaunch(running: running, armed: RecoveryState.armed, now: Date()) else { return }
        let app = Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        guard Bundle(url: app)?.bundleIdentifier == RecoveryState.id, RecoveryState.armed else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        cfg.createsNewApplicationInstance = false
        cfg.arguments = ["--recovered"]
        NSWorkspace.shared.openApplication(at: app, configuration: cfg) { _, _ in }
    }
    static func main() {
        let center = NSWorkspace.shared.notificationCenter
        _ = center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { _ in
            quitting = true
        }
        _ = center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main)
        { _ in check() }
        check()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in check() }.tolerance = 0.5
        RunLoop.main.run()
    }
}
