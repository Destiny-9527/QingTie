import AppKit
import ServiceManagement
import SwiftUI

#if !TESTING
    @main
    enum Main {
        static func main() {
            let app = NSApplication.shared
            let delegate = App()
            app.setActivationPolicy(.accessory)
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        }
    }
#endif

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let prefs = UserDefaults.standard
    let shortcut = Shortcut()
    let library = Library(folder: RecoveryState.root)
    lazy var recorder = Recorder(library, board: .general, settings: prefs)
    lazy var picker = Picker(folder: library.folder)
    lazy var ui = PanelUI(picker)
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var target: PasteTarget?
    private var rows = [Row]()
    var lastCaptured: Date?
    private var observers = [Any]()
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var pressure: DispatchSourceMemoryPressure?
    private var noticeID = 0
    private var sessionActive = true
    private var sleeping = false
    private var locked = false
    private var handling = false
    private var firstShown = false
    private var undoID: String?
    private var undoExpiry: DispatchWorkItem?
    private var opening = false
    var recovery: SMAppService { .agent(plistName: RecoveryState.service) }
    var panel: DeckPanel { ui.panel }

    func applicationDidFinishLaunching(_ note: Notification) {
        applyTheme()
        Assets.thumbnails.totalCostLimit = 12_000_000
        Assets.thumbnails.countLimit = 48
        item.button?.imagePosition = .imageOnly
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        picker.enabled = recorder.enabled
        picker.act = { [weak self] a in self?.action(a) }
        shortcut.onPress = { [weak self] in self?.toggle() }
        shortcut.bind(shortcut.index)
        updateStatus()
        recorder.changed = { [weak self] id in self?.picker.current = id }
        recorder.captured = { [weak self] in self?.lastCaptured = Date() }
        recorder.denied = { [weak self] in
            self?.updateStatus()
            self?.notice("剪贴板访问受限。请在系统设置中允许轻贴读取，然后重新开始记录。", sticky: true)
        }
        library.didChange = { [weak self] rows, restored in
            guard let self else { return }
            self.rows = rows
            if self.panel.isVisible {
                self.picker.sync(
                    rows,
                    preserve: !self.picker.snapshot.isEmpty || !self.picker.query.isEmpty
                        || self.picker.category != .all || self.picker.multi, restored: restored)
            }
        }
        library.failure = { [weak self] text in self?.notice(text, sticky: true) }
        library.submit { try $0.prune() }
        if !RecoveryState.preview && recovery.status == .enabled { armRecovery() }
        if CommandLine.arguments.contains("--recovered") {
            notice("轻贴已恢复，中断期间可能有漏记。", sticky: true)
        } else if !shortcut.active {
            notice("唤出快捷键冲突，请通过菜单栏重新选择。", sticky: true)
        }
        observe()
        let signal = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        signal.setEventHandler {
            Assets.thumbnails.removeAllObjects()
            Assets.icons.removeAll()
        }
        signal.resume()
        pressure = signal
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.library.submit { try $0.prune() }
        }.tolerance = 90
        if !prefs.bool(forKey: "welcomed") && !CommandLine.arguments.contains("--recovered") {
            DispatchQueue.main.async { [weak self] in self?.show() }
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        RecoveryState.disarm()
        return .terminateNow
    }
    func applicationWillTerminate(_ note: Notification) {
        RecoveryState.disarm()
        timer?.invalidate()
        library.flush()
    }

    func notice(_ message: String, sticky: Bool = false) {
        noticeID += 1
        let id = noticeID
        picker.problem = message
        updateStatus()
        if !sticky {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, self.noticeID == id else { return }
                self.picker.problem = ""
                self.updateStatus()
            }
        }
    }
    func updateStatus() {
        picker.enabled = recorder.enabled
        monitor()
        let symbol =
            picker.problem.isEmpty
            ? (recorder.enabled ? "clipboard" : "pause.circle") : "exclamationmark.circle"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "轻贴")
        let state = recorder.enabled ? "记录中" : "记录已暂停"
        item.button?.toolTip = "轻贴 · " + (picker.problem.isEmpty ? state : picker.problem)
    }
    private func monitor() {
        if recorder.enabled && !recorder.blocked {
            guard timer == nil else { return }
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "记录用户复制的新内容")
            let t = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in self?.poll() }
            t.tolerance = 0.05
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
            if let activity {
                ProcessInfo.processInfo.endActivity(activity)
                self.activity = nil
            }
        }
    }
    func poll() {
        recorder.poll {
            guard let app = NSWorkspace.shared.frontmostApplication else { return .unknown }
            return Source(id: app.bundleIdentifier ?? "", name: app.localizedName ?? "未知来源")
        }
    }
    func setRecording(_ on: Bool) {
        prefs.set(true, forKey: "welcomed")
        recorder.set(on)
        notice(on ? "从下一次复制开始记录" : "记录已暂停")
    }
    func observe() {
        let ws = NSWorkspace.shared.notificationCenter
        func listen(_ name: NSNotification.Name, _ body: @escaping (App) -> Void) {
            observers.append(
                ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    if let self { body(self) }
                })
        }
        listen(NSWorkspace.willSleepNotification) {
            $0.sleeping = true
            $0.suspend()
        }
        listen(NSWorkspace.didWakeNotification) {
            $0.sleeping = false
            $0.suspend()
        }
        listen(NSWorkspace.sessionDidResignActiveNotification) {
            $0.sessionActive = false
            $0.suspend()
        }
        listen(NSWorkspace.sessionDidBecomeActiveNotification) {
            $0.sessionActive = true
            $0.suspend()
        }
        listen(NSWorkspace.willPowerOffNotification) { _ in RecoveryState.disarm() }
        listen(NSWorkspace.didActivateApplicationNotification) { app in
            if !app.panel.isVisible || app.handling { return }
            if app.picker.pinned && !app.panel.isKeyWindow { app.setTarget(PasteTarget()) }
        }
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self, self.panel.isVisible, let screen = self.screen else { return }
                self.ui.position(on: screen)
            })
        for (name, value) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(
                DistributedNotificationCenter.default().addObserver(
                    forName: Notification.Name(name), object: nil, queue: .main
                ) { [weak self] _ in
                    self?.locked = value
                    self?.suspend()
                })
        }
        for window in [panel, ui.preview] {
            observers.append(
                center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) {
                    [weak self] _ in
                    DispatchQueue.main.async {
                        guard let self, !self.handling, !self.picker.pinned, !self.panel.isKeyWindow,
                            !self.ui.preview.isKeyWindow
                        else { return }
                        self.hide()
                    }
                })
        }
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown],
            handler: { [weak self] e in
                guard let self, self.panel.isVisible, !self.handling else { return e }
                if e.type == .keyDown {
                    guard e.window == self.panel || e.window == self.ui.preview else { return e }
                    if e.window == self.ui.preview, e.modifierFlags.contains(.command), e.keyCode == 8 {
                        return e
                    }
                    if self.picker.key(e, editor: self.panel.firstResponder as? NSTextView) { return nil }
                } else if e.window == self.panel && !self.panel.isKeyWindow && self.picker.pinned {
                    self.setTarget(PasteTarget())
                }
                return e
            })
        {
            observers.append(local)
        }
    }
    private func suspend() {
        recorder.blocked = sleeping || !sessionActive || locked
        recorder.reset()
        monitor()
        if recorder.blocked {
            hide()
            Assets.thumbnails.removeAllObjects()
        } else if !shortcut.active {
            shortcut.bind(shortcut.index)
        }
    }
    var screen: NSScreen? {
        target?.screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }
    func setTarget(_ t: PasteTarget?) {
        target = t
        picker.targetName = t?.app.localizedName ?? "未知窗口"
        picker.canPaste = AXIsProcessTrusted() && t?.window != nil
    }
    func toggle() {
        if handling { return }
        if opening {
            hide()
            return
        }
        if panel.isVisible {
            if picker.pinned && !panel.isKeyWindow {
                setTarget(PasteTarget())
                panel.makeKeyAndOrderFront(nil)
                panel.focusSearch()
            } else {
                hide()
            }
        } else {
            show()
        }
    }
    func show() {
        guard !recorder.blocked, !handling, !opening else { return }
        poll()
        setTarget(PasteTarget())
        opening = true
        library.settled { [weak self] in
            guard let self, self.opening else { return }
            self.opening = false
            guard !self.recorder.blocked, let screen = self.screen else { return }
            if self.firstShown { self.prefs.set(true, forKey: "welcomed") }
            self.firstShown = true
            self.picker.start(self.rows)
            self.ui.show(on: screen)
        }
    }
    func hide() {
        opening = false
        if panel.isVisible { ui.hide() }
        picker.cancelSearch()
    }
    func action(_ command: Action) {
        switch command {
        case .close: hide()
        case .preview:
            if picker.chosen != nil {
                picker.previewing.toggle()
                ui.layoutPreview()
                panel.makeKey()
                panel.focusSearch()
            }
        case .pin:
            picker.pinned.toggle()
            panel.focusSearch()
        case .pause: setRecording(!recorder.enabled)
        case .enable: setRecording(true)
        case .favorite(let id): library.submit { try $0.toggle(id) }
        case .remove(let id):
            picker.ids.removeAll { $0 == id }
            library.submit { [weak self] store in
                try store.delete(id)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.undoID = id
                    self.picker.undoAvailable = true
                    Assets.thumbnails.removeObject(forKey: id as NSString)
                    self.undoExpiry?.cancel()
                    let expiry = DispatchWorkItem { [weak self] in self?.expireUndo() }
                    self.undoExpiry = expiry
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: expiry)
                }
            }
        case .undo:
            guard let undoID, picker.undoAvailable else { return }
            undoExpiry?.cancel()
            picker.undoAvailable = false
            library.submit(restoring: undoID) { try $0.undo() }
        case .paste, .copy, .plain: commit(command)
        case .focus: panel.focusSearch(select: true)
        case .options: showOptions()
        case .refresh:
            picker.start(rows)
            panel.focusSearch()
        case .inspect: showSequence()
        }
    }
    func expireUndo() {
        picker.undoAvailable = false
        library.finishUndo()
    }

    private func commit(_ command: Action) {
        guard !handling, !picker.waiting, !recorder.blocked else { return }
        let copy: Bool
        let plain: Bool
        switch command {
        case .copy:
            copy = true
            plain = false
        case .plain:
            plain = true
            copy = false
        default:
            copy = false
            plain = false
        }
        do {
            let entries = try picker.commitClips()
            guard !entries.isEmpty else { return }
            poll()
            let board = NSPasteboard.general
            let before = board.changeCount
            // 只复制模式从不向其他应用发送按键。
            let send = !copy && picker.canPaste
            if send && !AXIsProcessTrusted() { throw PasteFailure.noAccess }
            let objects = try Clipboard.prepare(entries, folder: library.folder, plain: plain)
            if send && target?.matches() != true { throw PasteFailure.target }
            let count = try Clipboard.write(objects, to: board, expected: before)
            let representsOriginal = entries.count == 1 && !(plain && entries[0].hasBlob)
            recorder.wrote(count, id: representsOriginal ? entries[0].id : nil)
            let stay = picker.pinned
            handling = true
            if picker.previewing {
                picker.previewing = false
                ui.layoutPreview()
            }
            if stay {
                // 非激活面板先交还按键焦点，再仅以浮窗展示。
                panel.orderOut(nil)
                panel.orderFront(nil)
            } else {
                hide()
            }
            let dest = target
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
                guard let self else { return }
                defer { self.handling = false }
                do {
                    if send {
                        guard !self.recorder.blocked, let dest else { throw PasteFailure.sent }
                        try dest.sendPaste(board: board, version: count)
                    }
                    self.picker.multi = false
                    self.picker.ids = []
                    if entries.count == 1 { self.library.submit { try $0.touch(entries[0].id) } }
                    if !send { self.notice("已复制，请在目标位置按 ⌘V。") }
                } catch {
                    self.notice(error.localizedDescription)
                    if !self.recorder.blocked && !self.panel.isVisible, let screen = self.screen {
                        self.ui.show(on: screen)
                    }
                }
            }
        } catch { notice(error.localizedDescription) }
    }
}
