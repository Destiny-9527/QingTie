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
        app.notice(ClipError.disk.rawValue, sticky: true)
        let burst = (1...20).map { "连续复制 \($0)" }
        for text in burst {
            board.clearContents()
            board.setString(text, forType: .string)
            spin(0.10)
        }
        spin(0.25)
        app.library.flush()
        spin(0.1)
        let recent = app.rows.prefix(burst.count).map(\.clip.text)
        guard recent.elementsEqual(burst.reversed()) else {
            print("连续复制缺失或乱序，实际收录 \(app.rows.count - 12)/\(burst.count)")
            exit(4)
        }
        print("通过  每 100 毫秒连续复制，按顺序收录 20/20")
        guard app.picker.problem == ClipError.disk.rawValue else { exit(5) }
        let png = try Data(contentsOf: URL(fileURLWithPath: "docs/images/icon.png"))
        board.clearContents()
        board.setData(png, forType: .png)
        spin(0.4)
        guard app.picker.problem == "图片保存已恢复", app.rows.first?.clip.kind == .image else { exit(6) }
        print("通过  跳过图片的提示在新图保存后恢复，文字不会提前解除提示")
        app.setRecording(false)
        board.clearContents()
        board.setString("暂停时的示例", forType: .string)
        spin(0.5)
        app.setRecording(true)
        spin(0.6)
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        let history = try History(folder: root)
        guard history.items.count == 13 + burst.count,
            history.items.dropFirst().prefix(burst.count).map(\.text).elementsEqual(burst.reversed()),
            !history.items.contains(where: { $0.text == "暂停时的示例" })
        else {
            exit(7)
        }
        print("通过  暂停与恢复后重新打开数据库，历史仍为 33 条")
    }
}
