import ToolLinkKit
import AppKit
import SwiftUI

struct Rail: NSViewRepresentable {
    @ObservedObject var model: Picker
    func makeNSView(context: Context) -> RailView { RailView(model) }
    func updateNSView(_ view: RailView, context: Context) { view.reload() }
}

// NSScrollView 负责惯性滚动，只为可见范围创建卡片。按记录 ID 追踪选中项，滚动不更改数据顺序。
final class RailView: NSScrollView {
    let model: Picker
    private let canvas = NSView()
    private var views = [Int: NSHostingView<Card>]()
    private var token = -1, home = -1
    private var lastX: CGFloat = 0
    private var adjusting = false
    private var menuID: String?
    init(_ model: Picker) {
        self.model = model
        super.init(frame: .zero)
        drawsBackground = false
        hasHorizontalScroller = false
        hasVerticalScroller = false
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        documentView = canvas
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var previousSize = NSSize.zero
    override func layout() {
        super.layout()
        guard previousSize != contentSize else { return }
        previousSize = contentSize
        token = -1
        reload()
    }
    var stride: CGFloat { model.density.stride }
    let edge: CGFloat = 16
    func cardFrame(_ n: Int) -> CGRect {
        CGRect(
            x: edge + CGFloat(n) * stride, y: 3, width: model.density.width + 4,
            height: model.density.height + 4)
    }
    var visible: Range<Int> {
        let b = contentView.bounds
        let lo = max(0, Int((b.minX - edge) / stride))
        let hi = min(model.rows.count, max(0, Int((b.maxX - edge) / stride) + 1))
        return min(lo, hi)..<hi
    }
    func reload() {
        guard !adjusting, contentSize.width > 1 else { return }
        adjusting = true
        let d = model.density
        let size = NSSize(
            width: max(contentSize.width, 2 * edge + CGFloat(model.rows.count) * stride - d.gap + 4),
            height: contentSize.height)
        if canvas.frame.size != size { canvas.setFrameSize(size) }
        if token != model.scrollToken {
            token = model.scrollToken
            defer { home = model.homeToken }
            let frame = cardFrame(model.index)
            let b = contentView.bounds
            if home != model.homeToken && model.index < 2 && frame.maxX + edge <= b.width {
                move(to: 0)
            } else if frame.minX < b.minX {
                move(to: frame.minX - edge)
            } else if frame.maxX > b.maxX {
                move(to: frame.maxX - b.width + edge)
            }
        }
        lastX = contentView.bounds.minX
        paint(force: true)
        adjusting = false
    }
    func paint(force: Bool = false) {
        let range = visible
        for i in Array(views.keys) where !range.contains(i) {
            views.removeValue(forKey: i)?.removeFromSuperview()
        }
        for i in range where force || views[i] == nil {
            let row = model.rows[i]
            let id = row.clip.id
            let rank = model.multi ? (model.ids.firstIndex(of: id).map { $0 + 1 } ?? 0) : nil
            let card = Card(
                row: row, folder: model.folder, selected: model.chosen == id, current: model.current == id,
                index: i, rank: rank, density: model.density)
            if let old = views[i] {
                old.rootView = card
                old.frame = cardFrame(i)
            } else {
                let child = NSHostingView(rootView: card)
                child.sizingOptions = []
                child.frame = cardFrame(i)
                canvas.addSubview(child)
                views[i] = child
            }
        }
    }
    func move(to x: CGFloat) {
        contentView.scroll(to: CGPoint(x: min(max(0, x), max(0, canvas.frame.width - contentSize.width)), y: 0))
        reflectScrolledClipView(contentView)
    }
    static func selection(
        _ range: Range<Int>, active: Int, viewport: CGRect, forward: Bool, frame: (Int) -> CGRect
    ) -> Int? {
        if viewport.intersection(frame(active)).width >= frame(active).width * 0.5 { return nil }
        let complete = range.filter {
            let r = frame($0)
            return r.minX >= viewport.minX && r.maxX <= viewport.maxX
        }
        if let n = forward ? complete.first : complete.last { return n }
        return range.max { viewport.intersection(frame($0)).width < viewport.intersection(frame($1)).width }
    }
    @objc private func didScroll() {
        guard !adjusting, window != nil, contentView.bounds.minX != lastX else { return }
        let b = contentView.bounds
        let forward = b.minX > lastX
        lastX = b.minX
        if model.previewing { model.act(.preview) }
        if let n = Self.selection(visible, active: model.index, viewport: b, forward: forward, frame: cardFrame)
        {
            model.choose(n, ensure: false)
        }
        paint()
    }
    override func scrollWheel(with e: NSEvent) {
        if abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) {
            move(
                to: contentView.bounds.minX - e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : stride / 3)
            )
        } else {
            super.scrollWheel(with: e)
        }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    func index(at event: NSEvent) -> Int? {
        let point = canvas.convert(event.locationInWindow, from: nil)
        return visible.first { cardFrame($0).contains(point) }
    }
    override func mouseDown(with e: NSEvent) {
        model.cancelClick()
        guard let n = index(at: e) else { return }
        let start = e.locationInWindow
        let x = contentView.bounds.minX
        let id = model.rows[n].clip.id
        var dragged = false
        while let event = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            let delta = event.locationInWindow.x - start.x
            if abs(delta) > 4 { dragged = true }
            if dragged { move(to: x - delta) }
            if event.type == .leftMouseUp { break }
        }
        guard !dragged, model.rows.indices.contains(n), model.rows[n].clip.id == id else { return }
        let point = canvas.convert(start, from: nil)
        let box = cardFrame(n)
        if point.y < box.minY + 30 && (box.maxX - 57...box.maxX - 34).contains(point.x) {
            if !model.taking { model.act(.favorite(id)) }
            return
        }
        model.click(n, twice: e.clickCount >= 2, cmd: e.modifierFlags.contains(.command))
    }
    override func rightMouseDown(with e: NSEvent) {
        guard let i = index(at: e) else { return }
        let c = model.rows[i].clip
        menuID = c.id
        model.choose(i)
        let menu = NSMenu()
        let titles = [
            c.favorite ? "取消收藏" : "收藏", "预览", "仅复制", "删除记录", c.favorite ? "编辑收藏与分组…" : "收藏到分组…", "加入逐条粘贴",
            "收藏上移", "收藏下移",
        ]
        for n in [0, 4, 6, 7, 1, 2, 5, 3] {
            if c.temporary && ![1, 2].contains(n) { continue }
            let title = titles[n]
            if n >= 6 && model.category != .favorite { continue }
            if model.multi && n == 2 { continue }
            let item = menu.addItem(withTitle: title, action: #selector(contextAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = n
        }
        if !model.multi && c.kind != .files {
            var tools = [ToolAction]()
            if c.kind == .image {
                let capture = LocalTool.capture.availableActions
                if capture.contains(.editImage) { tools.append(.edit) }
                if capture.contains(.recognizeImage) { tools.append(.recognize) }
                if capture.contains(.pinImage) { tools.append(.pin) }
            }
            if !c.temporary {
                let board = LocalTool.board.availableActions
                if board.contains(.noteDraft) { tools.append(.note) }
                if c.kind != .image && board.contains(.taskDraft) { tools.append(.task) }
            }
            if !tools.isEmpty { menu.addItem(.separator()) }
            for action in tools {
                let item = menu.addItem(withTitle: action.rawValue, action: #selector(handoff(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = action.rawValue
            }
        }
        NSMenu.popUpContextMenu(menu, with: e, for: self)
    }
    @objc private func handoff(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String, let action = ToolAction(rawValue: key),
              model.chosen == menuID else { return }
        model.act(.handoff(action))
    }
    @objc func contextAction(_ item: NSMenuItem) {
        guard let menuID else { return }
        switch item.tag {
        case 0: model.act(.favorite(menuID))
        case 1: model.act(.preview)
        case 2: model.act(.copy)
        case 4: model.act(.editFavorite(menuID))
        case 5: model.act(.appendQueue(menuID))
        case 6, 7: model.act(.moveFavorite(menuID, item.tag == 6 ? -1 : 1))
        default: model.act(.remove(menuID))
        }
    }
}
