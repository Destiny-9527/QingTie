import AppKit
import Carbon.HIToolbox

// 用独立目录、偏好与剪贴板运行实际应用委托，不打开面板、不发送系统按键。
@main
enum Smoke {
    static func main() throws {
        let root = RecoveryState.root
        let board = NSPasteboard.withUniqueName()
        let suite = "qt.probe." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer {
            board.releaseGlobally()
            prefs.removePersistentDomain(forName: suite)
        }
        prefs.set(true, forKey: "welcomed")
        prefs.set(true, forKey: "record")
        prefs.set([], forKey: "exclude")
        let key = Chord(code: 64, flags: UInt32(optionKey | controlKey | shiftKey | cmdKey), symbol: "F17")
        prefs.set(try JSONEncoder().encode(key), forKey: HotKeyRole.panel.key)
        prefs.set(Data(), forKey: HotKeyRole.next.key)
        let mac = NSApplication.shared
        mac.setActivationPolicy(.prohibited)
        let app = App(prefs: prefs, folder: root, board: board)
        app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        app.item?.isVisible = false
        guard let menu = app.item?.menu else { exit(1) }
        app.menuNeedsUpdate(menu)
        guard !app.panel.isVisible, menu.items.contains(where: { $0.title == "设置…" }), app.recorder.enabled
        else { exit(2) }
        print("通过  独立应用委托启动、菜单构建及记录开关")
        func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        for n in 1...12 {
            board.clearContents()
            board.setString("测试记录 \(n)", forType: .string)
            spin(0.50)
        }
        app.library.flush()
        spin(0.3)
        guard app.rows.count == 12, app.rows.first?.clip.text == "测试记录 12" else {
            print("连续复制收录 \(app.rows.count)/12")
            exit(3)
        }
        print("通过  实际轮询，每 500 毫秒写入 1 次，连续收录 12/12")
        app.setRecording(false)
        board.clearContents()
        board.setString("暂停时的示例", forType: .string)
        spin(0.5)
        app.setRecording(true)
        spin(0.6)
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        let history = try History(folder: root)
        guard history.items.count == 12, !history.items.contains(where: { $0.text == "暂停时的示例" }) else {
            exit(4)
        }
        print("通过  暂停与恢复后重新打开数据库，历史仍为 12 条")
    }
}
