import AppKit
import Carbon.HIToolbox

enum HotKeyRole: UInt32, CaseIterable {
    case panel = 1
    case next, append
    var title: String {
        switch self {
        case .panel: "唤出面板"
        case .next: "逐条贴下一项"
        case .append: "将刚复制的记录入队"
        }
    }
    var key: String { "shortcut.\(rawValue)" }
    var fallback: Chord? {
        switch self {
        case .panel: Chord.defaults[0]
        case .next: Chord(code: 45, flags: UInt32(controlKey | optionKey), symbol: "N")
        case .append: nil
        }
    }
    func saved(in prefs: UserDefaults) -> Chord? {
        if let data = prefs.data(forKey: key) { return try? JSONDecoder().decode(Chord.self, from: data) }
        let old = prefs.integer(forKey: "hotkey")
        if self == .panel, Chord.defaults.indices.contains(old) { return Chord.defaults[old] }
        return fallback
    }
}

struct Chord: Codable, Equatable {
    let code: UInt32
    let flags: UInt32
    let symbol: String
    static let commandOnly = UInt32(cmdKey)
    static let defaults = [
        Chord(code: 9, flags: UInt32(controlKey | optionKey), symbol: "V"),
        Chord(code: 9, flags: UInt32(shiftKey | cmdKey), symbol: "V"),
        Chord(code: 9, flags: UInt32(optionKey | cmdKey), symbol: "V"),
        Chord(code: 11, flags: UInt32(controlKey | optionKey), symbol: "B"),
    ]
    static func == (a: Chord, b: Chord) -> Bool { a.code == b.code && a.flags == b.flags }
    var display: String {
        var result = ""
        for (key, mark) in [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        where flags & UInt32(key) != 0 { result += mark }
        return result + symbol
    }
    static func from(_ event: NSEvent) -> Chord? {
        let modifiers = event.modifierFlags
        var flags: UInt32 = 0
        for (mask, key) in [
            (NSEvent.ModifierFlags.command, cmdKey), (.option, optionKey), (.control, controlKey),
            (.shift, shiftKey),
        ] where modifiers.contains(mask) { flags |= UInt32(key) }
        let buttons: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "空格", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
        ]
        let functionKeys: [UInt16] = [
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
        ]
        let symbol: String
        if let i = functionKeys.firstIndex(of: event.keyCode) {
            symbol = "F\(i+1)"
        } else {
            guard modifiers.intersection([.command, .control, .option]).isEmpty == false else { return nil }
            symbol = buttons[event.keyCode] ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
            guard !symbol.isEmpty else { return nil }
        }
        return Chord(code: UInt32(event.keyCode), flags: flags, symbol: symbol)
    }
}

// 仅在两次完整、独立的 Option 短按后触发，组合键、鼠标操作和长按重置。
struct OptionPair {
    private var down: TimeInterval?
    private var previous: TimeInterval?
    mutating func accept(_ time: TimeInterval, option: Bool, clean: Bool) -> Bool {
        guard clean else {
            self = OptionPair()
            return false
        }
        if option {
            if down != nil {
                self = OptionPair()
                return false
            }
            down = time
            return false
        }
        guard let start = down, time - start <= 0.28, time >= start else {
            self = OptionPair()
            return false
        }
        down = nil
        if let previous, start - previous >= 0, start - previous < 0.32 {
            self = OptionPair()
            return true
        }
        previous = time
        return false
    }
}

final class Shortcut {
    private var registrations = [HotKeyRole: EventHotKeyRef]()
    private var handler: EventHandlerRef?
    private var tapMonitors = [Any]()
    private var pair = OptionPair()
    let prefs: UserDefaults
    var onPress: (HotKeyRole) -> Void = { _ in }
    var recording: HotKeyRole? { didSet { pair = OptionPair() } }
    var recorded: ((Chord) -> Void)?
    var active: Bool { registrations[.panel] != nil }
    func registered(_ role: HotKeyRole) -> Bool { registrations[role] != nil }
    var doubleAvailable: Bool { !tapMonitors.isEmpty }
    static var canObserve: Bool { AXIsProcessTrusted() || CGPreflightListenEventAccess() }
    func label(_ role: HotKeyRole) -> String { role.saved(in: prefs)?.display ?? "未设置" }
    init(prefs: UserDefaults = .standard) {
        self.prefs = prefs
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, ctx in
                guard let ctx, let event else { return OSStatus(eventNotHandledErr) }
                var hot = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &hot) == noErr, hot.signature == 0x5154_6965,
                    let role = HotKeyRole(rawValue: hot.id)
                else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<Shortcut>.fromOpaque(ctx).takeUnretainedValue()
                DispatchQueue.main.async {
                    owner.pair = OptionPair()
                    if owner.recording != nil {
                        if let chord = role.saved(in: owner.prefs) { owner.recorded?(chord) }
                    } else {
                        owner.onPress(role)
                    }
                }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    // 新键注册成功后才释放旧键。其他程序占用时保留原偏好。
    @discardableResult func bind(_ role: HotKeyRole, to chord: Chord?, persist: Bool = true) -> Bool {
        if registered(role), role.saved(in: prefs) == chord { return true }
        var ref: EventHotKeyRef?
        if let chord {
            guard
                !HotKeyRole.allCases.contains(where: {
                    $0 != role && registered($0) && $0.saved(in: prefs) == chord
                })
            else { return false }
            let result = RegisterEventHotKey(
                chord.code, chord.flags, EventHotKeyID(signature: 0x5154_6965, id: role.rawValue),
                GetApplicationEventTarget(), 0, &ref)
            guard result == noErr, ref != nil else { return false }
        } else if role == .panel {
            return false
        }
        if let old = registrations.removeValue(forKey: role) { UnregisterEventHotKey(old) }
        registrations[role] = ref
        if persist { prefs.set(chord.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: role.key) }
        return true
    }
    func refresh() {
        for role in HotKeyRole.allCases where !registered(role) {
            if let chord = role.saved(in: prefs) { bind(role, to: chord, persist: false) }
        }
        observeOption(prefs.bool(forKey: "doubleOption"))
    }
    func observeOption(_ enabled: Bool) {
        for observer in tapMonitors { NSEvent.removeMonitor(observer) }
        tapMonitors = []
        pair = OptionPair()
        guard enabled, Self.canObserve else { return }
        let mask: NSEvent.EventTypeMask = [
            .flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
        ]
        guard
            let global = NSEvent.addGlobalMonitorForEvents(
                matching: mask, handler: { [weak self] event in self?.inspect(event) })
        else { return }
        tapMonitors.append(global)
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: mask,
            handler: { [weak self] event in
                self?.inspect(event)
                return event
            })
        {
            tapMonitors.append(local)
        }
    }
    private func inspect(_ event: NSEvent) {
        // 不获取字符。非修饰键事件只用于取消双击候选。
        let flags = event.modifierFlags
        let clean =
            event.type == .flagsChanged && [58, 61].contains(event.keyCode)
            && flags.intersection([.command, .control, .function, .shift]).isEmpty
        if pair.accept(event.timestamp, option: flags.contains(.option), clean: clean), recording == nil {
            onPress(.panel)
        }
    }
    deinit {
        tapMonitors.forEach(NSEvent.removeMonitor)
        for key in registrations.values { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}
