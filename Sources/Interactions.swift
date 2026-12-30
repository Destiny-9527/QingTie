import AppKit

enum Behavior: String, CaseIterable {
    case select = "只选中"
    case paste = "粘贴"
    case copy = "仅复制"
    case plain = "纯文本粘贴"
    case preview = "预览"
    var action: Action? {
        switch self {
        case .select: nil
        case .paste: .paste
        case .copy: .copy
        case .plain: .plain
        case .preview: .preview
        }
    }
}
enum GestureChoice: String, CaseIterable {
    case click = "单击"
    case double = "双击"
    case enter = "回车"
    case digit = "⌘ 数字键"
    var key: String { "gesture." + rawValue }
    func read(_ prefs: UserDefaults) -> Behavior {
        if let v = prefs.string(forKey: key), let result = Behavior(rawValue: v) { return result }
        if self == .click { return prefs.bool(forKey: "singleClick") ? .paste : .select }
        return .paste
    }
    var options: [Behavior] { self == .click ? Behavior.allCases : [.paste, .copy, .plain, .preview] }
}

// 队列只保存会话内的记录引用。外部删除或过期时停在当前项，不猜测下一个输入框。
struct PasteQueue {
    private(set) var ids: [String] = []
    private(set) var index = 0
    var locked = false
    var current: String? { ids.indices.contains(index) ? ids[index] : nil }
    var active: Bool { !ids.isEmpty }
    var progress: String { current == nil ? "已完成" : "\(index+1)/\(ids.count)" }
    mutating func start(_ ids: [String]) {
        temporary.removeAll()
        self.ids = ids
        index = 0
        locked = false
    }
    private(set) var temporary = [String: Clip]()
    mutating func append(_ id: String) { ids.append(id) }
    mutating func append(_ clips: [Clip]) {
        for clip in clips {
            if clip.temporary { temporary[clip.id] = clip }
            append(clip.id)
        }
    }
    mutating func advance(sent id: String) {
        guard current == id else { return }
        index += 1
        if index == ids.count && !locked { self = PasteQueue() }
    }
    mutating func previous() { index = max(0, index - 1) }
    mutating func rewind() { index = 0 }
    mutating func skip() { if current != nil { index += 1 } }
    mutating func remove(_ n: Int) {
        guard ids.indices.contains(n) else { return }
        let id = ids.remove(at: n)
        if !ids.contains(id) { temporary.removeValue(forKey: id) }
        if n < index { index -= 1 }
        if ids.isEmpty { self = PasteQueue() }
    }
    mutating func duplicate(_ n: Int) {
        guard ids.indices.contains(n) else { return }
        ids.insert(ids[n], at: max(index, n + 1))
    }
}
extension Picker {
    var favoriteGroups: [String] { Set(snapshot.filter { $0.clip.favorite }.map { $0.clip.group }).sorted() }
    var queueTitle: String {
        var title = "逐条贴 " + queue.progress
        if let next = queue.current, let c = queue.temporary[next] ?? snapshot.first(where: { $0.clip.id == next })?.clip {
            title += " · " + (c.alias.isEmpty ? c.kind.rawValue : String(c.alias.prefix(8)))
        }
        return title
    }
    var plainDefault: Bool { preferences.bool(forKey: "preferPlain") }
    func activate(_ gesture: GestureChoice) {
        guard !waiting, let action = gesture.read(preferences).action else { return }
        if case .plain = action, selected?.text.isEmpty == true { act(.paste) } else { act(action) }
    }
    var enterTitle: String {
        let behavior = GestureChoice.enter.read(preferences)
        if !multi && behavior == .preview { return "预览" }
        if !canPaste || (!multi && behavior == .copy) { return "复制" }
        if !multi && (behavior == .plain || plainDefault) && selected?.text.isEmpty == false { return "贴纯文本" }
        return "粘贴"
    }
}
struct SpaceReport {
    let images: Int, rich: Int, database: Int, favorites: Int
    let victims: Set<String>
    let release: Int
    init(_ clips: [Clip], limits: Limits, folder: URL, now: Date = Date()) {
        images = clips.filter { $0.kind == .image }.reduce(0) { $0 + $1.bytes }
        rich = clips.filter { $0.kind != .image }.reduce(0) { $0 + $1.bytes }
        favorites = clips.filter(\.favorite).count
        database =
            (try? folder.appendingPathComponent("history.sqlite").resourceValues(forKeys: [.fileSizeKey]))?
            .fileSize ?? 0
        let removed = limits.expired(clips, now: now)
        victims = Set(removed.map(\.id))
        release = removed.reduce(0) { $0 + $1.bytes }
    }
    static func size(_ bytes: Int) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .decimal)
    }
    var summary: String { "将清理 \(victims.count) 条普通记录，预计释放 \(Self.size(release)) 附件。保留 \(favorites) 条收藏。" }
}
