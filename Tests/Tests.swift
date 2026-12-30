import AppKit
import SwiftUI

@main
enum Tests {
    static var passes = 0
    static func check(_ condition: Bool, _ name: String) {
        if !condition {
            fputs("失败  " + name + "\n", stderr)
            exit(1)
        }
        print("通过  " + name)
        passes += 1
    }
    static func expectError(_ expected: Error, _ name: String, _ operation: () throws -> Void) {
        do {
            try operation()
            check(false, name)
        } catch { check(error.localizedDescription == expected.localizedDescription, name) }
    }
    static let fake = Source(id: "com.apple.Notes", name: "备忘录")
    static func text(_ s: String) -> Incoming { Incoming(kind: Kind.classify(s), text: s) }
    static func png() -> Data {
        let w = 680
        let h = 390
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        func label(_ text: String, _ x: Int, _ y: Int, _ size: CGFloat) {
            (text as NSString).draw(
                at: NSPoint(x: x, y: y),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.darkGray,
                ])
        }
        label("本周完成趋势", 33, 326, 30)
        label("286 份", 33, 258, 44)
        label("比上周多 12.6%", 190, 268, 22)
        let line = NSBezierPath()
        for (i, v) in [78, 130, 109, 158, 197, 131, 143].enumerated() {
            NSColor.lightGray.withAlphaComponent(0.38).setFill()
            NSRect(x: 51 + i * 94, y: 52, width: 2, height: 173).fill()
            let p = NSPoint(x: 52 + 94 * i, y: v)
            if i == 0 { line.move(to: p) } else { line.line(to: p) }
            label("周" + ["一", "二", "三", "四", "五", "六", "日"][i], 30 + i * 94, 12, 19)
        }
        line.lineWidth = 6
        NSColor.systemTeal.setStroke()
        line.stroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: 388, y: 157, width: 80, height: 82))
        NSColor.systemRed.setStroke()
        ring.lineWidth = 5
        ring.stroke()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("qt-" + UUID().uuidString, isDirectory: true)
        let name = "test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: name)
            try? fm.removeItem(at: root)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let store = try History(folder: root)
        let a = try store.add(text("本周履约趋势"), source: fake)
        let b = try store.add(text("SELECT id FROM drafts"), source: fake)
        check(b.kind == .code && Kind.classify("https://example.com/") == .link, "分类")
        try store.toggle(b.id)
        try store.add(text(b.text), source: fake)
        check(store.items.count == 2 && store.items[0].favorite, "重复复制与收藏保持")
        check(try History(folder: root).items.map(\.id) == [b.id, a.id], "重启读回顺序")
        let rows = store.items.map(Row.init)
        check(Row.matching(rows, category: .text, query: "履约 备忘").map(\.clip.id) == [a.id], "中文短词与来源交集")
        check(Row.matching(rows, category: .text, query: "ＳＥＬＥＣＴ").count == 1, "全角与大小写")
        let rich = try NSAttributedString(string: "富文本").data(
            from: NSRange(location: 0, length: 3),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let richClip = try store.add(
            Incoming(kind: .text, text: "富文本", extra: rich, format: NSPasteboard.PasteboardType.rtf.rawValue),
            source: fake)
        func output(_ clips: [Clip], _ plain: Bool = false) throws {
            let objects = try Clipboard.prepare(clips, folder: root, plain: plain)
            _ = try Clipboard.write(objects, to: board, expected: board.changeCount)
        }
        try output([richClip])
        check(board.data(forType: .rtf) == rich, "单条富文本")
        try output([richClip], true)
        check(board.data(forType: .rtf) == nil && board.string(forType: .string) == "富文本", "纯文本粘贴")
        try output([b, a])
        check(board.string(forType: .string) == b.text + "\n" + a.text, "组合顺序")
        let png = png()
        let incoming = Incoming(kind: .image, extra: png, format: NSPasteboard.PasteboardType.png.rawValue)
        let pic = try store.add(incoming, source: Source(id: "local.qingjie.capture", name: "轻截"))
        try output([pic])
        check(board.data(forType: .png) == png, "原图无损往返")
        check(
            try Clipboard.read(board, version: board.changeCount, source: fake, excluded: [])?.kind == .image,
            "单图读取")
        try output([a, pic, b])
        let document = try NSAttributedString(
            data: board.data(forType: .rtfd)!, options: [.documentType: NSAttributedString.DocumentType.rtfd],
            documentAttributes: nil)
        check(
            document.containsAttachments && document.string.hasPrefix(a.text)
                && document.string.hasSuffix(b.text), "组合图文 RTFD")
        let f = root.appendingPathComponent("测试文档.txt")
        try Data("example".utf8).write(to: f)
        let file = try store.add(Incoming(kind: .files, files: [f]), source: fake)
        try output([file])
        check(
            try Clipboard.read(board, version: board.changeCount, source: fake, excluded: [])?.files.first == f,
            "文件引用")
        let old = board.changeCount
        expectError(ClipError.mixed, "拒绝静默丢项") { try output([file, pic]) }
        try fm.removeItem(at: f)
        expectError(ClipError.file, "文件失效") { try output([file]) }
        check(old == board.changeCount, "准备失败未改剪贴板")
        let payload = try Clipboard.prepare([a], folder: root)
        board.clearContents()
        board.setString("稍后复制", forType: .string)
        expectError(PasteFailure.changed, "保留粘贴前的新复制") {
            _ = try Clipboard.write(payload, to: board, expected: old)
        }
        check(board.string(forType: .string) == "稍后复制", "新内容未覆盖")
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        check(try Clipboard.read(board, version: board.changeCount, source: fake, excluded: []) == nil, "保密标记")
        try output([a])
        check(
            try Clipboard.read(board, version: board.changeCount, source: fake, excluded: [fake.id]) == nil,
            "排除应用")
        let safe = NSPasteboardItem()
        let hidden = NSPasteboardItem()
        safe.setString("普通文字", forType: .string)
        hidden.setString("不应记录", forType: .string)
        hidden.setString("", forType: .init("org.nspasteboard.TransientType"))
        board.clearContents()
        board.writeObjects([safe, hidden])
        check(
            try Clipboard.read(board, version: board.changeCount, source: fake, excluded: []) == nil,
            "多项复制含临时标记不记录")
        try output([a])
        board.setString("com.apple.Passwords", forType: Clipboard.sourceType)
        check(
            try Clipboard.read(
                board, version: board.changeCount, source: fake, excluded: Set(Clipboard.excludedSources))
                == nil, "来源标记排除")
        let lib = Library(folder: root.appendingPathComponent("isolated"), preferences: defaults)
        let recorder = Recorder(lib, board: board, settings: defaults)
        check(!recorder.enabled, "首次默认暂停")
        recorder.set(true)
        recorder.set(false)
        try output([b])
        recorder.set(true)
        recorder.poll { fake }
        lib.flush()
        check(try History(folder: lib.folder).items.isEmpty, "暂停期间不补采")
        try output([a])
        recorder.poll { fake }
        lib.flush()
        try output([b])
        recorder.wrote(board.changeCount, id: b.id)
        recorder.poll { fake }
        lib.flush()
        check(try History(folder: lib.folder).items.map(\.id) == [a.id], "记录新复制、自写不回环")
        let quickPicker = Picker(folder: lib.folder, preferences: defaults)
        var fresh = [Row]()
        var done = false
        lib.didChange = { rows, _ in fresh = rows }
        recorder.changed = { id in quickPicker.current = id }
        try output([b])
        recorder.poll { fake }
        lib.settled {
            quickPicker.start(fresh)
            done = true
        }
        let deadline = Date().addingTimeInterval(2)
        while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        check(
            done && quickPicker.current == b.id && quickPicker.selected?.id == a.id && fresh.count == 2,
            "刚复制就唤出，等待本次入库再高亮上一条")
        recorder.blocked = true
        recorder.reset()
        try output([richClip])
        recorder.poll { fake }
        recorder.blocked = false
        recorder.reset()
        recorder.poll { fake }
        lib.flush()
        check(try History(folder: lib.folder).items.count == 2, "锁屏模拟与解锁不补采")
        try store.delete(pic.id)
        try store.undo()
        check(try Clipboard.blob(pic, folder: root) == png, "撤销删除及附件恢复")
        try store.toggle(pic.id)
        store.limits = Limits(days: 30, count: 1, bytes: png.count)
        try store.prune()
        check(store.items.count == 3 && store.items.contains { $0.id == pic.id }, "收藏不参与普通记录淘汰")
        try store.clear(includeFavorites: false)
        check(store.items.count == 2 && store.items.allSatisfy(\.favorite), "清理保留收藏")
        try store.clear(includeFavorites: true)
        check(store.items.isEmpty && !fm.fileExists(atPath: History.blob(in: root, id: pic.id).path), "清理原图")
        store.limits.bytes = png.count - 1
        expectError(ClipError.budget, "图片超预算不留空卡") { try store.add(incoming, source: fake) }
        store.limits = Limits()
        try store.add(text("旧内容"), source: fake, now: Date(timeIntervalSince1970: 100))
        try store.prune()
        check(store.items.isEmpty, "过期清理")
        let oldStore = try History(folder: root.appendingPathComponent("failure"))
        let keep = try oldStore.add(text("保留的内容"), source: fake)
        let protectedPath = History.blob(in: oldStore.folder, id: pic.id)
        try fm.createDirectory(at: protectedPath, withIntermediateDirectories: false)
        do {
            try oldStore.add(incoming, source: fake)
            check(false, "无法落盘时拒绝写入")
        } catch {}
        check(oldStore.items.map(\.id) == [keep.id], "附件写入异常不影响既有历史")
        let corrupt = root.appendingPathComponent("broken")
        try fm.createDirectory(at: corrupt, withIntermediateDirectories: false)
        let corruptDB = corrupt.appendingPathComponent("history.sqlite")
        let bad = Data("无效内容".utf8)
        try bad.write(to: corruptDB)
        expectError(ClipError.store, "数据库损坏时拒绝重建") { _ = try History(folder: corrupt) }
        check(try Data(contentsOf: corruptDB) == bad, "损坏数据库原样保留")
        var p = RecoveryPolicy()
        func tick(_ t: Double, _ running: Bool = false, _ armed: Bool = true) -> Bool {
            p.shouldLaunch(running: running, armed: armed, now: Date(timeIntervalSince1970: t))
        }
        check(!tick(0) && !tick(10), "上次登录残留不拉起")
        check(!tick(11, true) && !tick(12, false, false) && !tick(20), "正常退出不恢复")
        check(!tick(21, true) && !tick(22) && tick(25), "意外退出延迟恢复")
        check(!tick(26) && tick(35) && tick(65) && !tick(120) && !tick(500), "连续失败三次停止")
        let picker = Picker(folder: root, preferences: defaults)
        picker.current = b.id
        picker.start(rows)
        check(picker.selected?.id == a.id, "默认选中上一条")
        picker.sync([rows[0]], preserve: true)
        picker.sync(rows, preserve: true, restored: a.id)
        check(picker.rows.count == 2 && !picker.pending && picker.chosen == b.id, "撤销后原位出现，不改变焦点")
        let marked = NSTextView()
        marked.setMarkedText(
            "pin", selectedRange: NSRange(location: 3, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        let enter = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        var pastes = 0
        picker.act = { cmd in if case .paste = cmd { pastes += 1 } }
        check(marked.hasMarkedText() && !picker.key(enter, editor: marked) && pastes == 0, "模拟输入法组词不会触发粘贴")
        marked.unmarkText()
        check(picker.key(enter, editor: marked) && pastes == 1, "完成组词后回车可确认")
        defaults.set(true, forKey: "singleClick")
        picker.click(0, twice: false, cmd: false)
        picker.click(0, twice: true, cmd: false)
        check(pastes == 2, "单击模式下双击不会贴两次")
        defaults.set(false, forKey: "singleClick")
        picker.act = { _ in }
        try releaseChecks(root.appendingPathComponent("v2"), board: board, png: png)
        try visual(picker, store: store, png: png)
        if CommandLine.arguments.contains("--benchmark") {
            try benchmark(folder: root, png: png, defaults: defaults)
        }
        print("合计通过 \(passes) 项")
    }
}
