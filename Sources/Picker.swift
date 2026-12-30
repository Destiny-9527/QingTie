import AppKit
import SwiftUI

enum Density: String, CaseIterable {
    case compact = "紧凑"
    case regular = "标准"
    case large = "大卡"
    var width: CGFloat {
        switch self {
        case .compact: 188
        case .regular: 226
        case .large: 310
        }
    }
    var height: CGFloat {
        switch self {
        case .compact: 147
        case .regular: 190
        case .large: 252
        }
    }
    var gap: CGFloat {
        switch self {
        case .compact: 11
        case .regular: 14
        case .large: 18
        }
    }
    var stride: CGFloat { width + gap }
}
enum Category: String, CaseIterable {
    case all = "全部"
    case favorite = "收藏"
    case text = "文本"
    case image = "图片"
    case link = "链接"
    case file = "文件"
    var symbol: String {
        switch self {
        case .all: "square.stack"
        case .favorite: "star"
        case .text: "textformat"
        case .image: "photo"
        case .link: "link"
        case .file: "doc"
        }
    }
    func includes(_ c: Clip) -> Bool {
        switch self {
        case .all: true
        case .favorite: c.favorite
        case .text: c.kind == .text || c.kind == .code
        case .image: c.kind == .image
        case .link: c.kind == .link
        case .file: c.kind == .files
        }
    }
}
enum ToolAction: String, CaseIterable {
    case edit = "用轻截标注…"
    case recognize = "提取文字…"
    case pin = "贴图对照"
    case note = "贴到看板…"
    case task = "设为待办…"
}
enum Action {
    case handoff(ToolAction)
    case paste, plain, copy, close, preview
    case configure, createQueue, queueNext, queueMenu
    case editFavorite(String)
    case appendQueue(String)
    case moveFavorite(String, Int)
    case favorite(String)
    case remove(String)
    case undo, options, pause, pin, refresh, enable, focus, inspect
}
struct Row {
    var clip: Clip
    let index: String
    let label: String
    init(_ c: Clip) {
        clip = c
        index = c.searchValue
        label = c.caption
    }
    static func matching(_ rows: [Row], category: Category, query: String) -> [Row] {
        let words = query.foldForSearch.split(whereSeparator: \.isWhitespace).map(String.init)
        return rows.filter { row in category.includes(row.clip) && words.allSatisfy { row.index.contains($0) } }
    }
}
final class Picker: ObservableObject {
    let folder: URL
    var preferences: UserDefaults
    var act: (Action) -> Void = { _ in }
    @Published var density: Density { didSet { preferences.set(density.rawValue, forKey: "density") } }
    @Published var pinned: Bool { didSet { preferences.set(pinned, forKey: "pinned") } }
    @Published var group: String?
    @Published var queue = PasteQueue()
    @Published var taking = false
    var staysVisible: Bool { pinned || taking }
    @Published var nextKey = "下一条"
    private var clickWork: DispatchWorkItem?
    func cancelClick() {
        clickWork?.cancel()
        clickWork = nil
    }
    @Published var multi = false
    @Published var ids: [String] = []
    @Published var targetName = "仅复制"
    @Published var canPaste = false
    @Published var enabled = false
    @Published var waiting = false
    @Published var problem = ""
    @Published var undoAvailable = false
    @Published var current: String?
    @Published var rows: [Row] = []
    @Published var chosen: String?
    @Published var category: Category = .all
    @Published var query = ""
    @Published var previewing = false
    @Published var pending = false
    @Published var scrollToken = 0
    @Published var homeToken = 0
    var selected: Clip? {
        guard let chosen else { return nil }
        return rows.first { $0.clip.id == chosen }?.clip
    }
    var latest: Bool { preferences.bool(forKey: "latest") }
    private(set) var snapshot: [Row] = []
    private var revision = 0
    private var work: DispatchWorkItem?
    private let search = DispatchQueue(label: "QingTie.search", qos: .userInitiated)
    init(folder: URL, preferences: UserDefaults = .standard) {
        self.folder = folder
        self.preferences = preferences
        self.density = Density(rawValue: preferences.string(forKey: "density") ?? "") ?? .regular
        pinned = preferences.bool(forKey: "pinned")
    }
    func start(_ items: [Row]) {
        cancelSearch()
        snapshot = items
        rows = items
        pending = false
        query = ""
        category = .all
        group = nil
        multi = false
        ids = []
        previewing = false
        let first = items.first?.clip.id
        chosen = (!latest && first == current && items.count > 1) ? items[1].clip.id : first
        homeToken += 1
        scrollToken += 1
    }
    func sync(_ items: [Row], preserve: Bool, restored: String? = nil) {
        guard preserve else {
            start(items)
            return
        }
        let map = Dictionary(uniqueKeysWithValues: items.map { ($0.clip.id, $0) })
        var next = snapshot.compactMap { map[$0.clip.id] }
        if let restored, let row = map[restored], !next.contains(where: { $0.clip.id == restored }) {
            let i = next.firstIndex { $0.clip.date < row.clip.date } ?? next.count
            next.insert(row, at: i)
        }
        pending = items.count > next.count
        let altered =
            next.count != snapshot.count
            || zip(next, snapshot).contains {
                $0.clip.favorite != $1.clip.favorite || $0.clip.id != $1.clip.id
                    || $0.clip.detail != $1.clip.detail || $0.clip.source != $1.clip.source
            }
        snapshot = next
        if altered { filter(reset: false) }
    }
    func filter(reset: Bool = true) {
        cancelSearch()
        if let group, !favoriteGroups.contains(group) { self.group = nil }
        let source =
            category == .favorite
            ? snapshot.filter { $0.clip.favorite && (group == nil || $0.clip.group == group) }.sorted {
                Clip.favoriteOrder($0.clip, $1.clip)
            } : snapshot
        let tag = category
        let term = query
        let v = revision
        let apply: ([Row]) -> Void = { [weak self] result in
            guard let self, self.revision == v else { return }
            self.waiting = false
            let oldIndex = self.index
            self.rows = result
            if reset || !result.contains(where: { $0.clip.id == self.chosen }) {
                self.chosen = result.isEmpty ? nil : result[reset ? 0 : min(oldIndex, result.count - 1)].clip.id
                if reset { self.homeToken += 1 }
            }
            if result.isEmpty { self.previewing = false }
            self.scrollToken += 1
        }
        if term.isEmpty {
            apply(source.filter { tag.includes($0.clip) })
            return
        }
        waiting = true
        let job = DispatchWorkItem {
            let result = Row.matching(source, category: tag, query: term)
            DispatchQueue.main.async { apply(result) }
        }
        work = job
        search.asyncAfter(deadline: .now() + 0.035, execute: job)
    }
    func cancelSearch() {
        cancelClick()
        revision += 1
        work?.cancel()
        work = nil
        waiting = false
    }
    func choose(_ index: Int, ensure: Bool = true) {
        guard rows.indices.contains(index) else { return }
        cancelClick()
        chosen = rows[index].clip.id
        if ensure { scrollToken += 1 }
    }
    var index: Int { rows.firstIndex { $0.clip.id == chosen } ?? 0 }
    func step(_ n: Int) {
        guard !rows.isEmpty else { return }
        choose((index + n + rows.count) % rows.count)
    }
    func toggle(_ id: String) {
        if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else { ids.append(id) }
    }
    func click(_ index: Int, twice: Bool, cmd: Bool) {
        guard !waiting, rows.indices.contains(index) else { return }
        choose(index)
        if cmd { multi = true }
        if multi {
            if !twice { toggle(rows[index].clip.id) }
        } else {
            let single = GestureChoice.click.read(preferences)
            let double = GestureChoice.double.read(preferences)
            if twice {
                if single != double { activate(.double) }
            } else if single == double {
                activate(.click)
            } else if single != .select {
                let id = chosen
                let pendingClick = DispatchWorkItem { [weak self] in
                    guard let self, self.chosen == id, !self.multi else { return }
                    self.activate(.click)
                }
                clickWork = pendingClick
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + NSEvent.doubleClickInterval, execute: pendingClick)
            }
        }
    }
    func commitClips() throws -> [Clip] {
        if waiting { throw ClipError.invalid }
        if multi {
            let entries = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.clip.id, $0.clip) })
            return try ids.map {
                guard let c = entries[$0] else { throw ClipError.missing }
                return c
            }
        }
        return selected.map { [$0] } ?? []
    }
    func escape() {
        if previewing {
            act(.preview)
        } else if !query.isEmpty {
            query = ""
            filter()
        } else if multi {
            multi = false
            ids = []
        } else {
            act(.close)
        }
    }
    // 只在面板具有键盘焦点时执行。拼音选词和文本框已有的选区优先。
    func key(_ e: NSEvent, editor: NSTextView?) -> Bool {
        if editor?.hasMarkedText() == true || e.keyCode == 229 { return false }
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            if let n = Int(e.charactersIgnoringModifiers ?? ""), (1...9).contains(n),
                rows.indices.contains(n - 1)
            {
                if waiting || e.isARepeat { return true }
                choose(n - 1)
                if multi { toggle(rows[n - 1].clip.id) } else { activate(.digit) }
                return true
            }
            switch e.keyCode {
            case 3: act(.focus)
            case 8:
                if (editor?.selectedRange().length ?? 0) > 0 || multi { return false }
                act(.copy)
            case 2: if let chosen { act(.favorite(chosen)) }
            case 6: if undoAvailable && query.isEmpty { act(.undo) } else { return false }
            default: return false
            }
            return true
        }
        guard flags.isEmpty || flags == .shift else { return false }
        switch Int(e.keyCode) {
        case 53: escape()
        case 123, 124:
            if !query.isEmpty && !previewing { return false }
            step(e.keyCode == 123 ? -1 : 1)
        case 125, 126: step(e.keyCode == 125 ? 1 : -1)
        case 49:
            if !query.isEmpty && !previewing { return false }
            act(.preview)
        case 51, 117:
            if !query.isEmpty { return false }
            if !e.isARepeat, let chosen { act(.remove(chosen)) }
        case 36, 76:
            if e.isARepeat || waiting { return true }
            if flags == .shift && !multi && (selected?.text.isEmpty ?? true) { return true }
            if multi && (flags.contains(.shift) || ids.isEmpty) {
                if let chosen { toggle(chosen) }
            } else {
                if flags.contains(.shift) {
                    act(.plain)
                } else if multi {
                    act(.paste)
                } else {
                    activate(.enter)
                }
            }
        default: return false
        }
        return true
    }
}
