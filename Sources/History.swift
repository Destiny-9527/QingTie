import CryptoKit
import Foundation
import ImageIO
import SQLite3

enum Kind: String, Codable, CaseIterable {
    case text = "文本"
    case code = "代码"
    case image = "图片"
    case link = "链接"
    case files = "文件"
    static func classify(_ value: String) -> Kind {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed),
            ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil
        {
            return .link
        }
        if trimmed.range(
            of:
                #"(?i)^(select\s|insert\s+into|update\s.+\sset\s|func\s|class\s|def\s|import\s|const\s|\{\s*"|\[\s*\{)"#,
            options: .regularExpression) != nil
        {
            return .code
        }
        return .text
    }
}
struct Source: Codable, Equatable {
    let id: String
    let name: String
    static let unknown = Source(id: "", name: "未知来源")
}
enum ClipError: String, LocalizedError {
    case duplicate = "已有相同的文本，请直接收藏那条记录。"
    case changed = "历史已变化，请检查最新的清理范围后重新应用。"
    case store = "历史库暂时不可用，请检查可用空间和目录权限。"
    case disk = "空间紧张，已跳过这张图片。"
    case budget = "图片超过存储预算，请整理收藏后再试。"
    case file = "文件已移动或不可访问，请重新复制文件。"
    case missing = "此记录的附件不可用。"
    case invalid = "无法读取这份内容。"
    case mixed = "文件无法与图文组合，请分开粘贴。"
    case write = "写入失败，剪贴板可能已清空，请重试。"
    case combination = "组合内容过大，请分批粘贴。"
    case large = "内容过大，未加入历史。"
    var errorDescription: String? { rawValue }
}
struct Incoming {
    let kind: Kind
    var text = ""
    var files: [URL] = []
    var extra: Data? = nil
    var format = ""
}
struct Favorite: Codable, Equatable {
    var alias = ""
    var group = ""
    var order: Int?
}
struct Clip: Codable, Identifiable {
    let id: String
    // 看板与轻截发来的内容仅供本次操作，允许多条相同内容有不同的队列位置。
    var inlineImage: Data?
    var temporary: Bool { id.hasPrefix("transfer-") }
    let kind: Kind
    let text: String
    let files: [URL]
    let format: String
    let bytes: Int
    let dimensions: String
    var source: Source
    var date: Date
    var favorite: Bool
    // 可选字段兼容 0.1 保存的 JSON。
    var detail: Favorite?
    var group: String { detail?.group ?? "" }
    var alias: String { detail?.alias ?? "" }
    var displayName: String { alias.isEmpty ? title : alias }
    static func favoriteOrder(_ a: Clip, _ b: Clip) -> Bool {
        let x = a.detail?.order ?? Int.max
        let y = b.detail?.order ?? Int.max
        if x != y { return x < y }
        return a.date == b.date ? a.id < b.id : a.date > b.date
    }
    var hasBlob: Bool { bytes > 0 }
    var title: String {
        if kind == .image { return "截图 " + dimensions }
        if kind == .files { return files.map(\.lastPathComponent).joined(separator: "\n") }
        return text
    }
    var caption: String {
        switch kind {
        case .files: return "\(files.count) 个文件"
        case .image: return dimensions + " px"
        case .link: return URL(string: text)?.host ?? "链接"
        default: return "\(kind.rawValue) · \(text.count) 字"
        }
    }
    var searchValue: String {
        [title, source.name, kind.rawValue, alias, group].joined(separator: " ").foldForSearch
    }
    init(_ input: Incoming, source: Source, date: Date = Date(), temporary: Bool = false) throws {
        var hash = SHA256()
        for item in [input.kind.rawValue, input.text, input.format] + input.files.map(\.absoluteString) {
            hash.update(data: Data(item.utf8))
            hash.update(data: Data([0]))
        }
        if let extra = input.extra { hash.update(data: extra) }
        if temporary { inlineImage = input.extra }
        id = temporary ? "transfer-" + UUID().uuidString : hash.finalize().map { String(format: "%02x", $0) }.joined()
        kind = input.kind
        text = input.text
        files = input.files
        format = input.format
        bytes = input.extra?.count ?? 0
        if kind == .image {
            guard let data = input.extra, let src = CGImageSourceCreateWithData(data as CFData, nil),
                let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                let w = props[kCGImagePropertyPixelWidth] as? Int,
                let h = props[kCGImagePropertyPixelHeight] as? Int,
                w > 0, h > 0
            else { throw ClipError.invalid }
            dimensions = "\(w) × \(h)"
        } else {
            dimensions = ""
        }
        self.source = source
        self.date = date
        favorite = false
    }
}
extension String {
    var foldForSearch: String {
        folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
    }
}
struct Limits: Equatable {
    static func load(_ prefs: UserDefaults) -> Limits {
        guard let values = prefs.dictionary(forKey: "limits") as? [String: Int],
            let days = values["days"], let count = values["count"], let bytes = values["bytes"],
            days > 0, count > 0, bytes > 0
        else { return Limits() }
        return Limits(days: days, count: count, bytes: bytes)
    }
    func save(_ prefs: UserDefaults) {
        prefs.set(["days": days, "count": count, "bytes": bytes], forKey: "limits")
    }

    var days = 30
    var count = 5000
    var bytes = 1_000_000_000
    // 按最新优先保留。收藏占用计入预算，但不会被自动淘汰。
    func expired(_ ordered: [Clip], now: Date) -> [Clip] {
        let deadline = now.addingTimeInterval(-Double(days) * 86400)
        var left = bytes - ordered.filter { $0.favorite && $0.kind == .image }.reduce(0) { $0 + $1.bytes }
        var slots = count
        var result: [Clip] = []
        for clip in ordered where !clip.favorite {
            let cost = clip.kind == .image ? clip.bytes : 0
            if clip.date < deadline || slots <= 0 || (cost > 0 && cost > left) {
                result.append(clip)
            } else {
                slots -= 1
                left -= cost
            }
        }
        return result
    }
}

// 所有数据库操作由一条串行队列调度。面板只接收已提交的快照，原图按需取用。
final class History {
    let folder: URL
    private var db: OpaquePointer?
    private(set) var items: [Clip] = []
    var limits: Limits
    private var undoItem: Clip?
    private var undoUntil = Date.distantPast
    init(folder: URL, limits: Limits = Limits()) throws {
        self.folder = folder
        self.limits = limits
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open(folder.appendingPathComponent("history.sqlite").path, &db) == SQLITE_OK else {
            throw ClipError.store
        }
        sqlite3_busy_timeout(db, 1000)
        try exec("PRAGMA secure_delete=ON")
        try exec("CREATE TABLE IF NOT EXISTS clips (id TEXT PRIMARY KEY, body BLOB NOT NULL)")
        let query = try statement("SELECT id,body FROM clips")
        defer { sqlite3_finalize(query) }
        while true {
            let rc = sqlite3_step(query)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW, let buffer = sqlite3_column_blob(query, 1) else { throw ClipError.store }
            let data = Data(bytes: buffer, count: Int(sqlite3_column_bytes(query, 1)))
            let c = try JSONDecoder().decode(Clip.self, from: data)
            guard c.id == String(cString: sqlite3_column_text(query, 0)), c.id.count == 64,
                c.id.allSatisfy(\.isHexDigit)
            else { throw ClipError.store }
            items.append(c)
        }
        items.sort { $0.date > $1.date }
        removeOrphans()
    }
    deinit { sqlite3_close(db) }
    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw ClipError.store }
    }
    private func statement(_ sql: String) throws -> OpaquePointer {
        var ptr: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &ptr, nil) == SQLITE_OK, let ptr else { throw ClipError.store }
        return ptr
    }
    private func put(_ c: Clip) throws {
        let ptr = try statement("INSERT OR REPLACE INTO clips (id,body) VALUES (?,?)")
        defer { sqlite3_finalize(ptr) }
        let body = try JSONEncoder().encode(c)
        let rc = c.id.withCString { key in
            body.withUnsafeBytes { bytes in
                sqlite3_bind_text(ptr, 1, key, -1, nil)
                sqlite3_bind_blob(ptr, 2, bytes.baseAddress, Int32(bytes.count), nil)
                return sqlite3_step(ptr)
            }
        }
        guard rc == SQLITE_DONE else { throw ClipError.store }
    }
    static func blob(in folder: URL, id: String) -> URL { folder.appendingPathComponent(id + ".clip") }
    private func removeBlob(_ url: URL) {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return }
        try? FileManager.default.removeItem(at: url)
    }
    private func removeOrphans() {
        let live = Set(items.map(\.id))
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
            ?? [] where f.pathExtension == "clip"
        {
            let id = f.deletingPathExtension().lastPathComponent
            if id.count == 64 && id.allSatisfy(\.isHexDigit) && !live.contains(id) { removeBlob(f) }
        }
    }
    private func unlink(_ c: Clip) {
        if c.hasBlob && !items.contains(where: { $0.id == c.id }) {
            removeBlob(Self.blob(in: folder, id: c.id))
        }
    }
    private func apply(
        _ updated: Clip? = nil, edits: [Clip] = [], removing removed: [Clip] = [], hold: Bool = false
    ) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            if let updated { try put(updated) }
            for edited in edits { try put(edited) }
            if !removed.isEmpty {
                let ptr = try statement("DELETE FROM clips WHERE id=?")
                defer { sqlite3_finalize(ptr) }
                for c in removed {
                    let rc = c.id.withCString { s in
                        sqlite3_reset(ptr)
                        sqlite3_bind_text(ptr, 1, s, -1, nil)
                        return sqlite3_step(ptr)
                    }
                    guard rc == SQLITE_DONE else { throw ClipError.store }
                }
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
        if !edits.isEmpty {
            let changed = Dictionary(uniqueKeysWithValues: edits.map { ($0.id, $0) })
            items = items.map { changed[$0.id] ?? $0 }
        }
        let gone = Set(removed.map(\.id))
        items.removeAll { gone.contains($0.id) || $0.id == updated?.id }
        if let updated {
            items.insert(updated, at: 0)
            if items.count > 1 && updated.date < items[1].date { items.sort { $0.date > $1.date } }
        }
        if !hold { for c in removed { unlink(c) } }
    }
    @discardableResult func add(_ input: Incoming, source: Source, now: Date = Date()) throws -> Clip {
        guard input.text.utf8.count <= 2_000_000, (input.extra?.count ?? 0) <= 128_000_000 else {
            throw ClipError.large
        }
        var c = try Clip(input, source: source, date: now)
        if let old = items.first(where: { $0.id == c.id }) {
            c.favorite = old.favorite
            c.detail = old.detail
        }
        let rest = items.filter { $0.id != c.id }
        let expired = limits.expired([c] + rest, now: now)
        guard !expired.contains(where: { $0.id == c.id }) else { throw ClipError.budget }
        let file = Self.blob(in: folder, id: c.id)
        let stored = c.hasBlob ? try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) : nil
        if let stored, stored.isRegularFile != true { throw ClipError.store }
        let needsFile = c.hasBlob && stored?.fileSize != c.bytes
        if needsFile, let data = input.extra {
            // 常驻的目录 URL 可能缓存旧容量。每次写新图前从文件系统取当前值。
            if c.kind == .image,
                let attributes = try? FileManager.default.attributesOfFileSystem(forPath: folder.path),
                let free = attributes[.systemFreeSize] as? NSNumber,
                free.int64Value < Int64(c.bytes) + 256_000_000
            {
                throw ClipError.disk
            }
            try data.write(to: file, options: .atomic)
        }
        do { try apply(c, removing: expired) } catch {
            if needsFile && stored == nil { removeBlob(file) }
            throw error
        }
        if undoItem?.id == c.id { undoItem = nil }
        return c
    }
    func prune(now: Date = Date()) throws {
        let expired = limits.expired(items, now: now)
        if !expired.isEmpty { try apply(removing: expired) }
    }
    func touch(_ id: String) throws {
        guard var c = items.first(where: { $0.id == id }) else { return }
        c.date = Date()
        try apply(c)
    }
    func toggle(_ id: String) throws {
        guard var c = items.first(where: { $0.id == id }) else { return }
        c.favorite.toggle()
        if !c.favorite { c.detail = nil }
        try apply(c)
    }
    func editFavorite(_ id: String, alias: String, group: String, newText: String? = nil) throws {
        guard var item = items.first(where: { $0.id == id }) else { throw ClipError.missing }
        let info = Favorite(
            alias: alias.trimmingCharacters(in: .whitespacesAndNewlines),
            group: group.trimmingCharacters(in: .whitespacesAndNewlines), order: item.detail?.order)
        if let newText, newText != item.text {
            guard !item.text.isEmpty, !newText.isEmpty else { throw ClipError.invalid }
            guard newText.utf8.count <= 2_000_000 else { throw ClipError.large }
            var copy = try Clip(Incoming(kind: Kind.classify(newText), text: newText), source: item.source)
            guard !items.contains(where: { $0.id == copy.id }) else { throw ClipError.duplicate }
            copy.favorite = true
            copy.detail = info
            // 修改正文只生成新的纯文本收藏，原始格式仍可从历史找回。
            item.favorite = false
            item.detail = nil
            try apply(copy, edits: [item])
        } else {
            item.favorite = true
            item.detail = info
            try apply(item)
        }
    }
    func moveFavorite(_ id: String, before other: String, after: Bool) throws {
        var ordered = items.filter(\.favorite).sorted(by: Clip.favoriteOrder)
        guard let i = ordered.firstIndex(where: { $0.id == id }) else { return }
        let c = ordered.remove(at: i)
        guard let j = ordered.firstIndex(where: { $0.id == other }) else { return }
        ordered.insert(c, at: j + (after ? 1 : 0))
        var edits = [Clip]()
        for (i, var c) in ordered.enumerated() where c.detail?.order != i {
            var detail = c.detail ?? Favorite()
            detail.order = i
            c.detail = detail
            edits.append(c)
        }
        try apply(edits: edits)
    }
    func configure(_ value: Limits, approved: Set<String>, now: Date = Date()) throws {
        let victims = value.expired(items, now: now)
        guard victims.allSatisfy({ approved.contains($0.id) }) else { throw ClipError.changed }
        if !victims.isEmpty { try apply(removing: victims) }
        limits = value
    }
    func delete(_ id: String) throws {
        guard let c = items.first(where: { $0.id == id }) else { return }
        try apply(removing: [c], hold: true)
        dropUndo()
        undoItem = c
        undoUntil = Date().addingTimeInterval(8)
    }
    func dropUndo(force: Bool = true) {
        if !force && Date() < undoUntil { return }
        if let c = undoItem { unlink(c) }
        undoItem = nil
    }
    func undo() throws {
        dropUndo(force: false)
        guard let c = undoItem else { return }
        try apply(c)
        undoItem = nil
    }
    func clear(includeFavorites: Bool) throws {
        try apply(removing: items.filter { includeFavorites || !$0.favorite })
        dropUndo()
    }
}
