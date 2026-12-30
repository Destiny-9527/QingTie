import ToolLinkKit
import AppKit
import Carbon.HIToolbox
import QuickLookUI
import SwiftUI

extension Tests {
    static func releaseChecks(_ root: URL, board: NSPasteboard, png: Data) throws {
        let suite = "release." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let store = try History(folder: root)
        let a = try store.add(text("第一条"), source: fake)
        let b = try store.add(text("第二条"), source: fake)
        let c = try store.add(text("第三条"), source: fake)
        var old = b
        old.favorite = true
        let oldData = try JSONEncoder().encode(old)
        let readBack = try JSONDecoder().decode(Clip.self, from: oldData)
        check(
            !String(decoding: oldData, as: UTF8.self).contains("detail") && readBack.favorite
                && readBack.group == "", "无分组字段的旧版记录兼容")
        try store.editFavorite(a.id, alias: " 常用编号 ", group: "项目 ")
        try store.editFavorite(b.id, alias: "模板", group: "项目")
        try store.editFavorite(c.id, alias: "网址", group: "个人")
        try store.moveFavorite(a.id, before: b.id, after: false)
        try store.add(text(b.text), source: fake)
        let saved = try History(folder: root).items
        check(saved.first?.alias == "模板", "重复复制后别名不丢")
        let p = Picker(folder: root, preferences: prefs)
        p.start(saved.map(Row.init))
        p.category = .favorite
        p.group = "项目"
        p.filter()
        check(p.rows.map(\.clip.id) == [a.id, b.id], "重开历史后按分组和自定义顺序展示")
        check(Row.matching(p.rows, category: .favorite, query: "项目 编号").count == 1, "按分组和别名交叉搜索")
        try store.moveFavorite(a.id, before: b.id, after: true)
        p.sync(store.items.map(Row.init), preserve: true)
        check(p.rows.map(\.clip.id) == [b.id, a.id], "收藏下移立即生效")
        expectError(ClipError.duplicate, "修改正文不覆盖已有记录") {
            try store.editFavorite(a.id, alias: "", group: "", newText: b.text)
        }
        try store.editFavorite(b.id, alias: "修改后", group: "新组", newText: "改变内容")
        let revised = try History(folder: root).items
        check(
            revised.first?.text == "改变内容" && revised.first?.favorite == true
                && revised.contains { $0.text == b.text && !$0.favorite }, "编辑另存收藏，原文仍在普通历史")
        let im = try store.add(
            Incoming(kind: .image, extra: png, format: NSPasteboard.PasteboardType.png.rawValue), source: fake)
        let limits = Limits(days: 7, count: 1, bytes: 1)
        let stats = SpaceReport(store.items, limits: limits, folder: root)
        check(
            stats.release == png.count && stats.victims.contains(im.id) && stats.favorites == 3
                && stats.database > 0, "空间预估只计即将移除的附件")
        try store.add(text("更晚的记录"), source: fake)
        expectError(ClipError.changed, "清理范围变大须重算") { try store.configure(limits, approved: stats.victims) }
        check(store.items.contains { $0.id == im.id } && store.limits == Limits(), "范围变化不提前删除或切换上限")
        let current = SpaceReport(store.items, limits: limits, folder: root)
        try store.configure(limits, approved: current.victims)
        limits.save(prefs)
        check(
            store.items.count == 4 && Limits.load(prefs) == limits && store.items.filter(\.favorite).count == 3,
            "容量立即生效且持久化，保留收藏")
        var q = PasteQueue()
        q.start([a.id, b.id, c.id])
        q.advance(sent: b.id)
        check(q.current == a.id, "未按顺序提交不推进")
        q.advance(sent: a.id)
        q.skip()
        q.previous()
        check(q.current == b.id && q.progress == "2/3", "跳过后可以回到上一条")
        q.duplicate(1)
        q.remove(0)
        check(q.ids == [b.id, b.id, c.id] && q.index == 0, "复制队列项及移除前项保持指向")
        q.locked = true
        while let id = q.current { q.advance(sent: id) }
        check(q.current == nil && q.active, "锁定队列完成后保留，不自动循环")
        q.rewind()
        q.locked = false
        var items = [String]()
        while let id = q.current {
            let objects = try Clipboard.prepare([id == b.id ? b : c], folder: root)
            _ = try Clipboard.write(objects, to: board, expected: board.changeCount)
            items.append(board.string(forType: .string)!)
            q.advance(sent: id)
        }
        check(items == [b.text, b.text, c.text] && !q.active, "逐条写入独立剪贴板，完成后释放队列")
        let url = root.appendingPathComponent("演示.txt")
        try Data("测试文件".utf8).write(to: url)
        check(FilePreview.available(url), "本地可读文件允许预览")
        try FileManager.default.removeItem(at: url)
        check(!FilePreview.available(url), "失效文件在快速查看之前拦截")
        var pair = OptionPair()
        func event(_ t: Double, _ down: Bool, _ clean: Bool = true) -> Bool {
            pair.accept(t, option: down, clean: clean)
        }
        check(
            !event(0, true) && !event(0.1, false) && !event(0.19, true) && event(0.22, false), "两次独立 Option 短按")
        check(
            !event(1, true) && !event(1.03, true, false) && !event(1.09, false) && !event(1.19, true)
                && !event(1.22, false), "Option 组合键中断候选")
        check(!event(2, true) && !event(2.6, false) && !event(2.7, true) && !event(2.8, false), "长按不能触发双击")
        prefs.set(3, forKey: "hotkey")
        check(HotKeyRole.panel.saved(in: prefs) == Chord.defaults[3], "继承旧版快捷键编号")
        let fakeKey = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0, windowNumber: 0,
            context: nil, characters: "ç", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)!
        let chord = Chord.from(fakeKey)
        check(
            chord?.code == 8 && chord?.flags == UInt32(optionKey) && chord?.display == "⌥C",
            "录制 Option 组合键不采用特殊字符")
        do {
            let shortcut = Shortcut(prefs: prefs)
            let original = Chord(
                code: 80, flags: UInt32(controlKey | cmdKey | shiftKey | optionKey), symbol: "F19")
            check(shortcut.bind(.panel, to: original), "注册测试用非常用功能键")
            check(!shortcut.bind(.next, to: original) && shortcut.active, "应用内热键冲突保留现有键")
            let other = Chord(code: 79, flags: original.flags, symbol: "F18")
            var blocked: EventHotKeyRef?
            let result = RegisterEventHotKey(
                other.code, other.flags, EventHotKeyID(signature: 0x5445_5354, id: 18),
                GetApplicationEventTarget(), 0, &blocked)
            defer { if let blocked { UnregisterEventHotKey(blocked) } }
            check(
                result == noErr && !shortcut.bind(.panel, to: other) && shortcut.active
                    && HotKeyRole.panel.saved(in: prefs) == original, "系统注册失败不丢原快捷键")
        }
        prefs.removeObject(forKey: HotKeyRole.panel.key)
        prefs.removeObject(forKey: "hotkey")
        var actions = [String]()
        p.act = { a in
            switch a {
            case .copy: actions.append("copy")
            case .paste: actions.append("paste")
            case .plain: actions.append("plain")
            case .preview: actions.append("preview")
            default: break
            }
        }
        prefs.set(Behavior.copy.rawValue, forKey: GestureChoice.digit.key)
        prefs.set(Behavior.plain.rawValue, forKey: GestureChoice.enter.key)
        prefs.set(Behavior.preview.rawValue, forKey: GestureChoice.double.key)
        p.activate(.digit)
        p.activate(.enter)
        p.click(0, twice: true, cmd: false)
        check(actions == ["copy", "plain", "preview"], "数字键、回车、双击动作独立")
        p.start([Row(im)])
        p.activate(.enter)
        check(actions.last == "paste", "默认纯文本不破坏图片")
        Limits().save(prefs)
        let instance = App(prefs: prefs, folder: root, board: board)
        instance.rows = store.items.map(Row.init)
        let selected = [c.id, a.id]
        instance.picker.ids = selected
        instance.picker.multi = true
        instance.action(.createQueue)
        check(instance.picker.queue.ids == selected && !instance.picker.multi, "多选转逐条队列，不立即改写剪贴板")
        instance.next()
        board.clearContents()
        board.setString("插入的新复制", forType: .string)
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        check(
            instance.picker.queue.current == c.id && board.string(forType: .string) == "插入的新复制",
            "仅复制期间出现外部写入，不吞掉当前队列项")
        instance.next()
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        check(
            instance.picker.queue.current == a.id && board.string(forType: .string) == c.text, "应用串联验证，重试成功才推进")
        let gone = try Clip(Incoming(kind: .files, files: [url]), source: fake)
        instance.rows.append(Row(gone))
        instance.picker.queue.start([gone.id, c.id])
        let before = board.changeCount
        instance.next()
        check(before == board.changeCount && instance.picker.queue.current == gone.id, "文件无法读取时队列和剪贴板均保留")
        let formatted = try store.add(
            Incoming(
                kind: .text, text: "正文", extra: Data("rich".utf8),
                format: NSPasteboard.PasteboardType.rtf.rawValue), source: fake)
        instance.picker.start([Row(formatted)])
        prefs.set(true, forKey: "preferPlain")
        instance.commit(.paste)
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        check(board.string(forType: .string) == "正文" && board.data(forType: .rtf) == nil, "默认纯文本通过实际提交路径")
        instance.commit(.copy)
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        check(board.data(forType: .rtf) == Data("rich".utf8), "仅复制仍保留原始格式")
        let unchanged = board.changeCount
        instance.picker.queue.start([c.id, a.id])
        instance.picker.queue.advance(sent: c.id)
        instance.picker.queue.locked = true
        try instance.receive(.queue(["重复", "重复"]), from: .capture)
        let q2 = instance.picker.queue
        check(q2.current == a.id && q2.index == 1 && q2.locked && q2.ids.count == 4 &&
              q2.temporary.count == 2 && q2.ids[2] != q2.ids[3] && board.changeCount == unchanged,
              "轻截逐行追加保留重复行、原有进度、锁定及剪贴板")
        let parts: [ToolPart] = [.image(png), .text("核对数据"), .text("https://example.com")]
        let screen = try instance.receive(.take(parts), from: .board)
        let selectedIDs = instance.picker.ids
        do {
            try instance.receive(.take([.text("不要覆盖")]), from: .board)
            check(false, "重复取回必须保护原选择")
        } catch is ToolFailure {
            check(instance.picker.ids == selectedIDs && instance.picker.taking, "第二次取回不会覆盖第一组材料")
        }
        let clips = try instance.picker.commitClips()
        check(screen != nil && instance.picker.taking && instance.picker.multi && !instance.picker.canPaste &&
              clips.count == 3 && board.changeCount == unchanged && instance.picker.queue.ids == q2.ids,
              "实际取回只预选，不向看板粘贴，保持剪贴板和队列")
        check(clips.map(\.kind) == [.image, .text, .link], "看板取回保留图文与链接顺序")
        let packet = try App.packet(.note, clips: clips, folder: root)
        check(packet == .note([.image(png), .text("核对数据"), .text("https://example.com")]), "整组交接内容一致")
        for (command, mode) in [(ToolAction.edit, ToolRequest.Picture.edit), (.recognize, .recognize), (.pin, .pin)] {
            let call = try App.packet(command, clips: [clips[0]], folder: root)
            check(call == .picture(mode, png) && board.changeCount == unchanged, "调轻截不改变剪贴板")
        }
        instance.commit(.copy)
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        check(board.data(forType: .rtfd) != nil && instance.picker.queue.ids == q2.ids && !instance.picker.taking,
              "临时取回图文组合输出保持原队列")
        try instance.receive(.take(parts), from: .board)
        instance.action(.createQueue)
        let appended = instance.picker.queue
        check(appended.ids.prefix(q2.ids.count) == q2.ids[...] && appended.index == q2.index &&
              appended.locked && appended.ids.count == 7 && !instance.picker.taking,
              "明确追加图文至队尾，保留原进度和完成后保留选项")
        instance.picker.queue = PasteQueue()
        try instance.receive(.take(parts), from: .board)
        instance.action(.createQueue)
        check(instance.picker.queue.temporary.count == 3 && !instance.picker.taking,
              "关闭面板后逐条队列持有临时副本")
        if let screen {
            instance.ui.position(on: screen)
            instance.ui.hide()
            RunLoop.main.run(until: Date().addingTimeInterval(5.6))
            check(instance.panel.contentView == nil && instance.picker.queue.temporary.count == 3,
                  "收起超过五秒后释放预览，队列仍持有独立图片")
            instance.ui.position(on: screen)
        }
        for clip in clips {
            instance.next()
            RunLoop.main.run(until: Date().addingTimeInterval(0.16))
            let same = clip.kind == .image ? board.data(forType: .png) == png : board.string(forType: .string) == clip.text
            check(same, "不依赖原历史记录逐条输出 " + clip.kind.rawValue)
        }
        check(instance.picker.queue.temporary.isEmpty && !instance.picker.queue.active &&
              !instance.rows.contains(where: { $0.clip.temporary }), "完成后释放副本，不写入历史")
        let ticket = UUID()
        instance.resumeEditor = ticket
        instance.picker.query = "第一"
        let invalidReturn = try instance.receive(.resume(UUID()), from: .capture)
        check(invalidReturn == nil && instance.resumeEditor == ticket, "过期返回不影响新会话")
        let returned = try instance.receive(.resume(ticket), from: .capture)
        let repeated = try instance.receive(.resume(ticket), from: .capture)
        check(returned != nil && repeated == nil && instance.picker.query == "第一", "取消标注只返回一次并保留搜索词")
        do {
            _ = try App.packet(.note, clips: [clips[0], gone], folder: root)
            check(false, "图片和文件不能混发")
        } catch let error as ToolFailure {
            check(error.message.contains("取消勾选文件"), "文件混选提示明确，整批没有生成便签")
        }
        instance.recorder.blocked = true
        do {
            try instance.receive(.queue(["锁屏中"]), from: .capture)
            check(false, "锁屏期间不应收到队列项")
        } catch is ToolFailure {
            check(instance.picker.queue.ids.isEmpty, "锁屏期间拒绝新队列项")
        }
        instance.recorder.blocked = false
        instance.library.flush()
        try renderSettings(root: root, clips: revised, preferences: prefs)
    }
}
