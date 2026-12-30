import ToolLinkKit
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
    @MainActor private lazy var tools = ToolLink()
    let prefs: UserDefaults
    let shortcut: Shortcut
    let library: Library
    let recorder: Recorder
    let picker: Picker
    init(prefs: UserDefaults = .standard, folder: URL = RecoveryState.root, board: NSPasteboard = .general) {
        self.prefs = prefs
        shortcut = Shortcut(prefs: prefs)
        library = Library(folder: folder, preferences: prefs)
        recorder = Recorder(library, board: board, settings: prefs)
        picker = Picker(folder: folder, preferences: prefs)
        super.init()
    }
    lazy var ui = PanelUI(picker)
    var item: NSStatusItem?
    private var target: PasteTarget?
    var rows = [Row]()
    var settingsState: SettingsState?
    let auxiliary = DeckPanel(
        contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered,
        defer: false)
    var editingFavorite = false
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
    var resumeEditor: UUID?
    var sendingHandoff = false
    var recovery: SMAppService { .agent(plistName: RecoveryState.service) }
    var panel: DeckPanel { ui.panel }

    func applicationDidFinishLaunching(_ note: Notification) {
        applyTheme()
        Assets.thumbnails.totalCostLimit = 12_000_000
        Assets.thumbnails.countLimit = 48
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.button?.imagePosition = .imageOnly
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        picker.enabled = recorder.enabled
        picker.act = { [weak self] a in self?.action(a) }
        shortcut.onPress = { [weak self] role in self?.hotkey(role) }
        refreshKeys()
        updateStatus()
        recorder.changed = { [weak self] id in self?.picker.current = id }
        recorder.captured = { [weak self] kind in
            guard let self else { return }
            self.lastCaptured = Date()
            if kind == .image && self.picker.problem == ClipError.disk.rawValue {
                self.notice("图片保存已恢复")
            }
        }
        recorder.denied = { [weak self] in
            self?.updateStatus()
            self?.notice("剪贴板访问受限。请在系统设置中允许轻贴读取，然后重新开始记录。", sticky: true)
        }
        library.didChange = { [weak self] rows, restored in
            guard let self else { return }
            self.rows = rows
            if let settings = self.settingsState {
                settings.history = rows.map(\.clip)
                if settings.tab == 2 { settings.reload() }
            }
            if self.panel.isVisible && !self.picker.taking {
                self.picker.sync(
                    rows,
                    preserve: !self.picker.snapshot.isEmpty || !self.picker.query.isEmpty
                        || self.picker.category != .all || self.picker.multi, restored: restored)
            }
        }
        library.failure = { [weak self] text in
            self?.notice(text, sticky: true)
            if self?.settingsState?.saving == true { self?.settingsState?.complete(text) }
            if self?.editingFavorite == true { self?.alert("未能保存收藏", text) }
        }
        library.submit { try $0.prune() }
        if !RecoveryState.preview && recovery.status == .enabled { armRecovery() }
        if CommandLine.arguments.contains("--recovered") {
            notice("轻贴已恢复，中断期间可能有漏记。", sticky: true)
        } else if !shortcut.active {
            notice("唤出快捷键冲突，请通过菜单栏重新选择。", sticky: true)
        }
        observe()
        #if !TESTING
        do {
            try tools.start(.clips, actions: [.appendQueue, .prepareSelection, .resumeSelection]) { [weak self] request, source in
                guard let self else { throw ToolFailure.offline }
                if let screen = try self.receive(request, from: source) { self.ui.show(on: screen) }
            }
        } catch { notice("联动暂不可用。") }
        #endif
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
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.picker.taking else { return }
                self.show()
            }
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        RecoveryState.disarm()
        return .terminateNow
    }
    func applicationWillTerminate(_ note: Notification) {
        RecoveryState.disarm()
        tools.stop()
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
        guard let item else { return }
        let symbol =
            picker.problem.isEmpty
            ? (recorder.enabled ? "clipboard" : "pause.circle") : "exclamationmark.circle"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "轻贴")
        let state = recorder.enabled ? "记录中" : "记录已暂停"
        let queue = picker.queue.active ? " · 逐条贴 " + picker.queue.progress : ""
        item.button?.toolTip = "轻贴 · " + (picker.problem.isEmpty ? state + queue : picker.problem)
        item.button?.imagePosition = picker.queue.active ? .imageLeading : .imageOnly
        item.button?.title = picker.queue.active ? " " + picker.queue.progress : ""
    }
    private func monitor() {
        if recorder.enabled && !recorder.blocked {
            guard timer == nil else { return }
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "记录用户复制的新内容")
            // 为相隔 100 ms 的连续复制留出调度余量。计数未变时不读取内容。
            let t = Timer(timeInterval: 0.07, repeats: true) { [weak self] _ in self?.poll() }
            t.tolerance = 0.007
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
            if app.picker.staysVisible && !app.panel.isKeyWindow { app.setTarget(PasteTarget()) }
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
                        guard let self, !self.handling, !self.picker.staysVisible, !self.panel.isKeyWindow,
                            !self.ui.preview.isKeyWindow
                        else { return }
                        self.hide()
                    }
                })
        }
        auxiliary.isReleasedWhenClosed = false
        auxiliary.hidesOnDeactivate = false
        auxiliary.level = .floating
        observers.append(
            center.addObserver(forName: NSWindow.willCloseNotification, object: auxiliary, queue: .main) {
                [weak self] _ in
                guard let self else { return }
                self.settingsState?.listen(nil)
                self.settingsState = nil
                self.editingFavorite = false
                self.auxiliary.contentView = nil
            })
        observers.append(
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: auxiliary, queue: .main) {
                [weak self] _ in
                self?.settingsState?.listen(nil)
            })
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown],
            handler: { [weak self] e in
                guard let self else { return e }
                if e.window == self.auxiliary, e.type == .keyDown, let state = self.settingsState,
                    state.recording != nil
                {
                    state.key(e)
                    return nil
                }
                guard self.panel.isVisible, !self.handling else { return e }
                if e.type == .keyDown {
                    guard e.window == self.panel || e.window == self.ui.preview else { return e }
                    if e.window == self.ui.preview, e.modifierFlags.contains(.command), e.keyCode == 8 {
                        return e
                    }
                    if self.picker.key(e, editor: self.panel.firstResponder as? NSTextView) { return nil }
                } else if e.window == self.panel && !self.panel.isKeyWindow && self.picker.staysVisible {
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
            resumeEditor = nil
            hide()
            auxiliary.close()
            picker.queue = PasteQueue()
            updateStatus()
            shortcut.observeOption(false)
            Assets.thumbnails.removeAllObjects()
        } else {
            refreshKeys()
        }
    }
    var screen: NSScreen? {
        target?.screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }
    func setTarget(_ t: PasteTarget?) {
        let t = picker.taking && t?.app.bundleIdentifier == LocalTool.board.identifier ? nil : t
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
            if picker.staysVisible && !panel.isKeyWindow {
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
    func show(favorites: Bool = false) {
        guard !recorder.blocked, !handling, !opening else { return }
        poll()
        resumeEditor = nil
        setTarget(PasteTarget())
        opening = true
        library.settled { [weak self] in
            guard let self, self.opening else { return }
            self.opening = false
            guard !self.recorder.blocked, let screen = self.screen else { return }
            if self.firstShown { self.prefs.set(true, forKey: "welcomed") }
            self.firstShown = true
            self.picker.start(self.rows)
            if favorites {
                self.picker.category = .favorite
                self.picker.filter()
            }
            self.ui.show(on: screen)
        }
    }
    func hide() {
        opening = false
        if panel.isVisible { ui.hide() }
        picker.cancelSearch()
        if picker.taking {
            picker.taking = false
            picker.start(rows)
        }
    }

    // 先完成选中和目标窗口重置。仅需展示面板的请求才返回所在屏幕。
    @discardableResult
    func receive(_ request: ToolRequest, from source: LocalTool) throws -> NSScreen? {
        guard !recorder.blocked && !handling else { throw ToolFailure("轻贴正忙，请稍后再试。") }
        switch request {
        case .resume(let id):
            guard resumeEditor == id, !picker.taking, let screen else { return nil }
            resumeEditor = nil
            picker.sync(rows, preserve: true)
            return screen
        case .queue(let lines):
            let clips = try Self.temporary(lines.map(ToolPart.text), source: source)
            picker.queue.append(clips)
            queued()
            return nil
        case .take(let parts):
            if picker.taking || (picker.multi && !picker.ids.isEmpty && panel.isVisible) {
                throw ToolFailure("请先完成或关闭轻贴中当前的选择。")
            }
            guard let screen else { throw ToolFailure.offline }
            let clips = try Self.temporary(parts, source: source)
            opening = false
            resumeEditor = nil
            picker.start(clips.map(Row.init))
            picker.taking = true
            picker.multi = true
            picker.ids = clips.map(\.id)
            setTarget(nil)
            return screen
        default: throw ToolFailure.interrupted
        }
    }

    func action(_ command: Action) {
        picker.cancelClick()
        if picker.taking {
            switch command {
            case .editFavorite, .moveFavorite, .favorite, .remove, .undo, .refresh, .appendQueue, .pin:
                notice("当前是临时取回，关闭面板后回到历史。")
                return
            default: break
            }
        }
        switch command {
        case .handoff(let action): handoff(action)
        case .configure: showSettings()
        case .editFavorite(let id): editFavorite(id)
        case .moveFavorite(let id, let step):
            guard let i = picker.rows.firstIndex(where: { $0.clip.id == id }),
                picker.rows.indices.contains(i + step)
            else { return }
            let neighbor = picker.rows[i + step].clip.id
            library.submit { try $0.moveFavorite(id, before: neighbor, after: step > 0) }
        case .appendQueue(let id): enqueue(id)
        case .createQueue:
            guard !picker.ids.isEmpty else { return }
            if picker.taking {
                do { picker.queue.append(try picker.commitClips()) }
                catch { notice(error.localizedDescription); return }
                hide()
            } else if picker.queue.active {
                for id in picker.ids { picker.queue.append(id) }
            } else {
                picker.queue.start(picker.ids)
            }
            picker.multi = false
            picker.ids = []
            queued()
        case .queueMenu: showQueue()
        case .queueNext: next()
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

    func refreshKeys() {
        shortcut.refresh()
        picker.nextKey = shortcut.registered(.next) ? shortcut.label(.next) : "下一条"
    }
    func hotkey(_ role: HotKeyRole) {
        guard !recorder.blocked, !handling else { return }
        if auxiliary.isVisible {
            if role == .panel { auxiliary.close() }
            return
        }
        switch role {
        case .panel: toggle()
        case .next: next()
        case .append:
            guard recorder.enabled else {
                notice("请先开启记录，或从面板右键加入队列。")
                return
            }
            poll()
            let version = recorder.version
            library.settled { [weak self] in
                guard let self, !self.recorder.blocked, self.recorder.enabled else { return }
                guard let id = self.picker.current, self.recorder.board.changeCount == version,
                    self.rows.contains(where: { $0.clip.id == id })
                else {
                    self.notice("没有可加入的当前记录。")
                    return
                }
                self.enqueue(id)
            }
        }
    }
    func enqueue(_ id: String) {
        picker.queue.append(id)
        queued()
    }
    func queued() {
        let action = shortcut.registered(.next) ? "切到目标位置按 " + picker.nextKey : "从面板点下一条"
        notice("已入队 " + String(picker.queue.ids.count) + " 项，" + action)
    }
    func next() {
        guard !handling, !recorder.blocked else { return }
        guard let id = picker.queue.current else {
            notice(picker.queue.active ? "本轮已结束，可从队列重新开始。" : "请先选择多条记录，点「逐条贴」。")
            if !panel.isVisible { show() }
            return
        }
        if !panel.isKeyWindow && recorder.board.name == .general { setTarget(PasteTarget()) }
        guard let clip = picker.queue.temporary[id] ?? rows.first(where: { $0.clip.id == id })?.clip else {
            notice("队列当前项已失效，请跳过或移除。")
            if !panel.isVisible { show() }
            return
        }
        commit(.paste, queued: clip)
    }
    func commit(_ command: Action, queued: Clip? = nil) {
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
            let entries = try queued.map { [$0] } ?? picker.commitClips()
            guard !entries.isEmpty else { return }
            poll()
            let board = recorder.board
            let before = board.changeCount
            // 只复制模式从不向其他应用发送按键。
            let send = !copy && picker.canPaste && board.name == .general
            if send && !AXIsProcessTrusted() { throw PasteFailure.noAccess }
            let usePlain = plain || (!copy && picker.plainDefault && entries.allSatisfy { !$0.text.isEmpty })
            let objects = try Clipboard.prepare(entries, folder: library.folder, plain: usePlain)
            if send && target?.matches() != true { throw PasteFailure.target }
            let count = try Clipboard.write(objects, to: board, expected: before)
            let representsOriginal = entries.count == 1 && !entries[0].temporary && !(usePlain && entries[0].hasBlob)
            recorder.wrote(count, id: representsOriginal ? entries[0].id : nil)
            let stay = picker.pinned && !picker.taking
            handling = true
            if picker.previewing {
                picker.previewing = false
                ui.layoutPreview()
            }
            if stay && panel.isVisible {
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
                    if let queued {
                        if !send && board.changeCount != count { throw PasteFailure.changed }
                        self.picker.queue.advance(sent: queued.id)
                        self.updateStatus()
                    } else {
                        self.picker.multi = false
                        self.picker.ids = []
                    }
                    if entries.count == 1 && !entries[0].temporary { self.library.submit { try $0.touch(entries[0].id) } }
                    if !send { self.notice("已复制，请在目标位置按 ⌘V。") }
                } catch {
                    self.notice(error.localizedDescription)
                    if !self.recorder.blocked && !self.panel.isVisible && board.name == .general,
                        let screen = self.screen
                    {
                        self.ui.show(on: screen)
                    }
                }
            }
        } catch {
            notice(error.localizedDescription)
            if queued != nil && !panel.isVisible && recorder.board.name == .general { show() }
        }
    }
}
