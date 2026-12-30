import AppKit

// 串行提交历史，避免剪贴板轮询和用户删除互相覆盖。
final class Library {
    private let work = DispatchQueue(label: "QingTie.history", qos: .userInitiated)
    private var db: History?
    private let prefs: UserDefaults
    private var cache = [String: Row]()
    let folder: URL
    var didChange: ([Row], String?) -> Void = { _, _ in }
    var failure: (String) -> Void = { _ in }
    init(folder: URL, preferences: UserDefaults = .standard) {
        self.folder = folder
        self.prefs = preferences
    }
    func submit(restoring id: String? = nil, _ operation: @escaping (History) throws -> Void) {
        work.async { [self] in
            do {
                if db == nil { db = try History(folder: folder, limits: Limits.load(prefs)) }
                guard let db else { return }
                try operation(db)
                var next = [String: Row]()
                let rows = db.items.map { c -> Row in
                    var row = cache[c.id] ?? Row(c)
                    if row.clip.source != c.source || row.clip.detail != c.detail { row = Row(c) }
                    row.clip = c
                    next[c.id] = row
                    return row
                }
                cache = next
                DispatchQueue.main.async { self.didChange(rows, id) }
            } catch {
                let msg = (error as? ClipError)?.rawValue ?? ClipError.store.rawValue
                DispatchQueue.main.async { self.failure(msg) }
            }
        }
    }
    // 等待本次唤出之前的写入回调，避免刚复制就打开时跳过错的卡片。
    func settled(_ ready: @escaping () -> Void) {
        work.async { DispatchQueue.main.async { ready() } }
    }
    func finishUndo() { work.async { [self] in db?.dropUndo(force: false) } }
    func flush() { work.sync { db?.dropUndo() } }
}

final class Recorder {
    let board: NSPasteboard
    let settings: UserDefaults
    let library: Library
    private(set) var enabled: Bool
    private(set) var version: Int = -1
    var blocked = false
    var sources: Set<String> {
        get { Set(settings.stringArray(forKey: "exclude") ?? Clipboard.excludedSources) }
        set { settings.set(Array(newValue), forKey: "exclude") }
    }
    var changed: (String?) -> Void = { _ in }
    var denied: () -> Void = {}
    var captured: (Kind) -> Void = { _ in }
    var allowFirstRead = false
    init(_ library: Library, board: NSPasteboard, settings: UserDefaults) {
        self.board = board
        self.settings = settings
        self.library = library
        enabled = settings.bool(forKey: "record")
        reset()
    }
    func reset() {
        version = enabled && !blocked ? board.changeCount : -1
        changed(nil)
    }
    func set(_ on: Bool) {
        settings.set(on, forKey: "record")
        enabled = on
        allowFirstRead = on
        reset()
    }
    func wrote(_ count: Int, id: String?) {
        version = count
        changed(id)
    }
    func poll(source: () -> Source) {
        guard enabled, !blocked else { return }
        let count = board.changeCount
        guard count != version else { return }
        version = count
        changed(nil)
        var src = source()
        guard !sources.contains(src.id) else { return }
        if #available(macOS 15.4, *), board.name == .general {
            if board.accessBehavior == .alwaysDeny || (board.accessBehavior == .ask && !allowFirstRead) {
                set(false)
                denied()
                return
            }
        }
        allowFirstRead = false
        do {
            guard let incoming = try Clipboard.read(board, version: count, source: src, excluded: sources)
            else { return }
            if board.types?.contains(Clipboard.sourceType) == true,
                let id = board.string(forType: Clipboard.sourceType), !id.isEmpty,
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            {
                src = Source(id: id, name: url.deletingPathExtension().lastPathComponent)
            }
            guard board.changeCount == count else { return }
            let attribution = src
            library.submit { [weak self] store in
                let clip = try store.add(incoming, source: attribution)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.version == count, self.enabled, !self.blocked else { return }
                    self.changed(clip.id)
                    self.captured(clip.kind)
                }
            }
        } catch { library.failure(ClipError.invalid.rawValue) }
    }
}
