import AppKit
import Carbon.HIToolbox

final class Shortcut {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var onPress: () -> Void = {}
    var active: Bool { key != nil }
    static let choices: [(String, UInt32, UInt32)] = [
        ("⌃⌥V", 9, UInt32(controlKey | optionKey)), ("⇧⌘V", 9, UInt32(shiftKey | cmdKey)),
        ("⌥⌘V", 9, UInt32(optionKey | cmdKey)), ("⌃⌥B", 11, UInt32(controlKey | optionKey)),
    ]
    init() {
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
                        MemoryLayout<EventHotKeyID>.size, nil, &hot) == noErr, hot.signature == 0x5154_6965
                else { return OSStatus(eventNotHandledErr) }
                let selfRef = Unmanaged<Shortcut>.fromOpaque(ctx).takeUnretainedValue()
                DispatchQueue.main.async { selfRef.onPress() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    var index: Int {
        let n = UserDefaults.standard.integer(forKey: "hotkey")
        return Self.choices.indices.contains(n) ? n : 0
    }
    @discardableResult func bind(_ n: Int) -> Bool {
        if let key {
            UnregisterEventHotKey(key)
            self.key = nil
        }
        let info = Self.choices[n]
        let rc = RegisterEventHotKey(
            info.1, info.2, EventHotKeyID(signature: 0x5154_6965, id: 1), GetApplicationEventTarget(), 0, &key)
        if rc == noErr {
            UserDefaults.standard.set(n, forKey: "hotkey")
            return true
        }
        return false
    }
    deinit {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}
