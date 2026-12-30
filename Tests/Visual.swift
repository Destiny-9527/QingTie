import AppKit
import SwiftUI

extension Tests {
    static func visual(_ picker: Picker, store: History, png: Data) throws {
        var clips = [Clip]()
        func add(_ input: Incoming, _ source: Source) throws {
            let t = Date().addingTimeInterval(-Double(clips.count * 95))
            clips.append(try store.add(input, source: source, now: t))
        }
        try add(text("本周完成 286 份，比上周增长 12.6%。\n周五的峰值来自新版上线后的集中处理。"), fake)
        try add(
            Incoming(kind: .image, extra: png, format: NSPasteboard.PasteboardType.png.rawValue),
            Source(id: "local.qingjie.capture", name: "轻截"))
        try add(
            text("SELECT day, count(*)\nFROM weekly_report\nWHERE done = 1\nGROUP BY day\nORDER BY day;"),
            Source(id: "com.apple.Terminal", name: "终端"))
        try add(
            text("https://example.com/reports/weekly/overview"), Source(id: "com.apple.Safari", name: "Safari"))
        try add(
            Incoming(kind: .files, files: [URL(fileURLWithPath: "/示例/周报数据汇总.xlsx")]),
            Source(id: "com.apple.finder", name: "访达"))
        try add(text("下周计划\n① 复核周五的峰值\n② 整理访谈记录\n③ 约定下一轮评审时间"), fake)
        for i in 7...26 { try add(text("样例 \(i)"), fake) }
        clips[2].favorite = true
        let rows = clips.map(Row.init)
        picker.current = clips.first!.id
        picker.start(rows)
        picker.enabled = true
        picker.canPaste = true
        picker.targetName = "备忘录"
        func run(_ interval: TimeInterval = 0.18) {
            RunLoop.main.run(until: Date().addingTimeInterval(interval))
        }
        func rail(_ view: NSView) -> RailView? {
            if let r = view as? RailView { return r }
            for child in view.subviews { if let r = rail(child) { return r } }
            return nil
        }
        let frame = NSRect(x: -6500, y: -4000, width: 1440, height: 301)
        let window = DeckPanel(
            contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        window.setup()
        window.appearance = NSAppearance(named: .aqua)
        let view = NSHostingView(rootView: Deck(model: picker, narrow: false))
        view.sizingOptions = []
        window.contentView = view
        window.setFrame(frame, display: true)
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        view.layoutSubtreeIfNeeded()
        run(0.45)
        func snapshot(_ file: String) throws {
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            let data = rep.representation(using: .png, properties: [:])!
            try data.write(to: URL(fileURLWithPath: ".build/" + file + ".png"))
        }
        try snapshot("panel")
        guard let r = rail(view) else {
            check(false, "原生横排列表")
            return
        }
        check(r.visible.contains(1) && r.visible.count < 10, "仅绘制可见卡片")
        r.move(to: r.stride * 7)
        run()
        check(picker.index == 7 && r.visible.contains(picker.index), "向右滚动后选中视野内首张卡")
        check(try picker.commitClips().first?.id == clips[7].id, "滚动后回车内容与高亮一致")
        r.move(to: 0)
        run()
        check(picker.index == 4 && r.visible.contains(4), "向左回滚选最右完整卡片")
        picker.choose(25)
        run()
        check(r.visible.contains(25), "键盘跳至末项")
        picker.step(1)
        run()
        check(r.visible.contains(0) && picker.index == 0, "回到第一张")
        picker.click(2, twice: false, cmd: true)
        picker.click(0, twice: false, cmd: false)
        picker.click(1, twice: false, cmd: false)
        let more = Row(try Clip(text("刚刚复制"), source: fake))
        picker.sync([more] + rows, preserve: true)
        check(picker.pending && picker.index == 1 && picker.rows.count == 26, "新记录不挤走选中项")
        check(try picker.commitClips().map(\.id) == [clips[2], clips[0], clips[1]].map(\.id), "多选按点击顺序")
        picker.pinned = true
        picker.density = .compact
        window.appearance = NSAppearance(named: .darkAqua)
        window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 1440, height: 244), display: true)
        run(0.4)
        try snapshot("compact")
        picker.multi = false
        picker.queue.start(picker.ids)
        picker.nextKey = "⌃⌥N"
        run()
        try snapshot("queue")
        picker.queue = PasteQueue()
        picker.multi = true
        picker.query = "峰值"
        picker.filter()
        run()
        check(picker.rows.count == 2 && !picker.waiting, "异步中文搜索")
        check(try picker.commitClips().map(\.id) == [clips[2], clips[0], clips[1]].map(\.id), "跨搜索保留组合顺序")
        picker.toggle(clips[0].id)
        check(try picker.commitClips().map(\.id) == [clips[2], clips[1]].map(\.id), "取消中间项后序号顺延")
        picker.query = "本周"
        picker.filter()
        picker.query = "完全没有的词"
        picker.filter()
        run()
        check(picker.rows.isEmpty && picker.selected == nil, "快速改词只接受最后一次搜索")
        picker.escape()
        picker.escape()
        check(!picker.multi && picker.query.isEmpty && picker.ids.isEmpty, "Esc 分层返回")
    }
}
