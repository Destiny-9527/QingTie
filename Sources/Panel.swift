import AppKit
import Combine
import SwiftUI

final class SearchField: NSSearchField, NSSearchFieldDelegate {
    let picker: Picker
    init(_ picker: Picker) {
        self.picker = picker
        super.init(frame: .zero)
        placeholderString = "搜索剪贴板"
        delegate = self
        focusRingType = .none
        controlSize = .large
        font = .systemFont(ofSize: 13)
        sendsSearchStringImmediately = true
        target = self
        action = #selector(changed)
    }
    required init?(coder: NSCoder) { fatalError() }
    func controlTextDidChange(_ obj: Notification) { changed() }
    @objc func changed() {
        guard (currentEditor() as? NSTextView)?.hasMarkedText() != true, picker.query != stringValue else {
            return
        }
        picker.query = stringValue
        picker.filter()
    }
}
struct Search: NSViewRepresentable {
    @ObservedObject var model: Picker
    func makeNSView(context: Context) -> SearchField { SearchField(model) }
    func updateNSView(_ view: SearchField, context: Context) {
        if view.stringValue != model.query && (view.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            view.stringValue = model.query
        }
    }
}
struct Deck: View {
    @ObservedObject var model: Picker
    var narrow: Bool
    var compact: Bool { model.density == .compact }
    func tool(_ icon: String, _ help: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(width: 30, height: 29)
                .foregroundStyle(on ? Color.jade : Color.primary.opacity(0.76))
                .background(on ? Color.jade.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.help(help).accessibilityLabel(help)
    }
    @ViewBuilder var header: some View {
        HStack(spacing: narrow ? 4 : 9) {
            Search(model: model).frame(width: narrow ? 175 : 231, height: 30)
            if model.taking {
                Label("来自看板 · 临时取回", systemImage: "rectangle.stack").foregroundStyle(Color.jade)
            } else if narrow {
                Menu(model.category.rawValue) {
                    ForEach(Category.allCases, id: \.self) { cat in
                        Button(cat.rawValue) {
                            model.category = cat
                            model.filter()
                            model.act(.focus)
                        }
                    }
                }.frame(width: 82)
            } else {
                ForEach(Category.allCases, id: \.self) { tag in
                    Button {
                        model.category = tag
                        model.filter()
                        model.act(.focus)
                    } label: {
                        Label(tag.rawValue, systemImage: tag.symbol).font(
                            .system(size: 13, weight: model.category == tag ? .semibold : .regular)
                        )
                        .foregroundStyle(model.category == tag ? Color.jade : Color.primary.opacity(0.76))
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(
                            model.category == tag
                                ? Color(nsColor: .controlBackgroundColor).opacity(0.92) : .clear,
                            in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
            Spacer(minLength: 0)
            Button {
                model.multi.toggle()
                model.ids = []
                model.act(.focus)
            } label: {
                Label(model.multi ? "取消多选" : "多选", systemImage: "checkmark.square").fontWeight(.medium)
                    .padding(.horizontal, 8).frame(height: 29).foregroundStyle(
                        model.multi ? Color.jade : .primary
                    )
                    .background(
                        model.multi ? Color.jade.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
            }
            if !model.taking { tool(model.pinned ? "pin.fill" : "pin", "固定面板，粘贴后保持展开", on: model.pinned) { model.act(.pin) } }
            Divider().frame(height: 16)
            tool(
                model.enabled ? "pause.circle" : "play.circle", model.enabled ? "暂停记录" : "开始记录",
                on: !model.enabled
            ) { model.act(.pause) }
            tool("slider.horizontal.3", "面板偏好") { model.act(.options) }
            tool("xmark", "关闭面板") { model.act(.close) }
        }.buttonStyle(.plain).lineLimit(1).frame(height: compact ? 47 : 55).padding(.horizontal, 18)
    }
    @ViewBuilder var footer: some View {
        HStack(spacing: 11) {
            Label(
                model.canPaste ? "粘贴到 " + model.targetName : "仅复制",
                systemImage: model.canPaste ? "arrow.down.to.line" : "doc.on.doc"
            )
            .frame(maxWidth: 180, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Divider().frame(height: 13)
            if !model.rows.isEmpty { Text("\(model.index+1) / \(model.rows.count)").monospacedDigit() }
            if model.category == .favorite {
                Menu(model.group.map { $0.isEmpty ? "未分组" : $0 } ?? "全部分组") {
                    Button("全部分组") {
                        model.group = nil
                        model.filter()
                    }
                    ForEach(model.favoriteGroups, id: \.self) { name in
                        Button(name.isEmpty ? "未分组" : name) {
                            model.group = name
                            model.filter()
                        }
                    }
                }.frame(maxWidth: 120)
            }
            if model.multi {
                Button("已选 \(model.ids.count) 项 · 查看顺序") { model.act(.inspect) }.foregroundStyle(Color.jade)
            }
            if model.queue.active && !model.multi {
                Button((narrow ? model.queue.progress : model.queueTitle) + " ▾") { model.act(.queueMenu) }
                    .foregroundStyle(Color.jade)
            }
            if !model.problem.isEmpty {
                Text(model.problem).help(model.problem).foregroundStyle(.orange).layoutPriority(1)
            } else if !model.enabled {
                Button("记录已暂停 · 开始记录") { model.act(.enable) }.foregroundStyle(Color.jade)
            } else if model.pinned && !narrow {
                Text("已固定").foregroundStyle(Color.jade)
            }
            if model.undoAvailable { Button("撤销删除") { model.act(.undo) }.foregroundStyle(Color.jade) }
            if model.pending {
                Button("有新内容 · 刷新") { model.act(.refresh) }.disabled(model.multi).foregroundStyle(Color.jade)
            }
            Spacer(minLength: 0)
            if !narrow && !model.multi && !model.queue.active && model.problem.isEmpty {
                Text(model.query.isEmpty ? "←  →  切换" : "↑  ↓  切换")
            }
            Button(model.previewing ? "收起" : (narrow ? "预览" : "预览  ␣")) { model.act(.preview) }.disabled(
                model.chosen == nil)
            if !model.multi && model.canPaste {
                Button(narrow ? "仅复制" : "仅复制  ⌘C") { model.act(.copy) }.disabled(model.chosen == nil)
            }
            if model.multi {
                Button(model.queue.active ? "追加到队列" : "逐条贴") { model.act(.createQueue) }.disabled(
                    model.ids.isEmpty || model.waiting
                )
                .foregroundStyle(Color.jade).help("按多选顺序放入队列，每次只贴一条")
            } else if model.queue.current != nil {
                Button(
                    (model.canPaste ? "贴下一条" : "复制下一条")
                        + (narrow || model.nextKey == "下一条" ? "" : "  " + model.nextKey)
                ) { model.act(.queueNext) }.foregroundStyle(Color.jade)
            }
            Button {
                if model.multi { model.act(.paste) } else { model.activate(.enter) }
            } label: {
                Text((model.multi ? "组合" : "") + model.enterTitle + "  ↩").fontWeight(.semibold)
                    .foregroundStyle(.white).padding(.horizontal, 13).frame(height: 29)
                    .background(Color(red: 0, green: 0.45, blue: 0.37), in: RoundedRectangle(cornerRadius: 9))
            }.disabled(model.waiting || (model.multi ? model.ids.isEmpty : model.chosen == nil))
        }.font(.system(size: 12)).lineLimit(1).foregroundStyle(.secondary).buttonStyle(.plain)
            .frame(height: compact ? 40 : 46).padding(.horizontal, 21)
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                Rail(model: model)
                if model.rows.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: model.enabled ? "doc.on.clipboard" : "lock.shield").font(
                            .system(size: 26)
                        ).foregroundStyle(Color.jade)
                        if model.category == .favorite && model.query.isEmpty && model.group == nil {
                            Text("点卡片上的星标收藏，右键可编辑别名和分组。")
                        } else if !model.query.isEmpty || model.category != .all {
                            Text("没有匹配的记录")
                        } else if model.enabled {
                            Text("历史为空。复制一段文字或截图后，在这里找回它。")
                        } else {
                            Text("开启后只记录新复制的内容，历史保存在这台 Mac 上。")
                            Button("开始记录") { model.act(.enable) }.buttonStyle(.borderedProminent).tint(
                                Color.jade)
                        }
                    }.font(.system(size: 14))
                }
            }.frame(height: model.density.height + 10)
            footer
        }.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.4)))
    }
}

final class DeckPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    weak var searchField: SearchField?
    func setup() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        level = .floating
        isMovable = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // 菜单栏工具没有主菜单。把文本编辑命令交给当前编辑器。
        if let editor = firstResponder as? NSTextView, !editor.hasMarkedText(),
            event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
        {
            switch event.keyCode {
            case 0: editor.selectAll(nil)
            case 8: editor.copy(nil)
            case 7: editor.cut(nil)
            case 9: editor.paste(nil)
            case 6: editor.undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    func focusSearch(select: Bool = false) {
        func find(_ view: NSView?) -> SearchField? {
            if let f = view as? SearchField { return f }
            for sub in view?.subviews ?? [] { if let f = find(sub) { return f } }
            return nil
        }
        if searchField?.window !== self { searchField = find(contentView) }
        if let f = searchField {
            makeFirstResponder(f)
            if select { f.selectText(nil) }
        }
    }
}
final class PanelUI {
    static let previewWidth: CGFloat = 520
    let model: Picker
    let panel = DeckPanel(
        contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    let preview = DeckPanel(
        contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    private var events = Set<AnyCancellable>()
    private var compactWidth: Bool?
    private var releaseWork: DispatchWorkItem?
    private var screenRect = CGRect.zero
    init(_ model: Picker) {
        self.model = model
        panel.setup()
        preview.setup()
        preview.contentView = nil
        model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.layoutPreview() }
        }.store(in: &events)
    }
    func position(on screen: NSScreen) {
        releaseWork?.cancel()
        releaseWork = nil
        screenRect = screen.visibleFrame
        let d = model.density
        let narrow = screenRect.width < 1080
        let frame = NSRect(
            x: screenRect.minX + 14, y: screenRect.minY + 14, width: screenRect.width - 28,
            height: d.height + (d == .compact ? 97 : 111))
        if compactWidth != narrow {
            let host = NSHostingView(rootView: Deck(model: model, narrow: narrow))
            host.sizingOptions = []
            panel.contentView = host
            compactWidth = narrow
        }
        panel.setFrame(frame, display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        layoutPreview()
    }
    func layoutPreview() {
        guard model.previewing, model.chosen != nil, panel.isVisible else {
            if preview.parent === panel { panel.removeChildWindow(preview) }
            if preview.isVisible { preview.orderOut(nil) }
            if preview.contentView != nil { preview.contentView = nil }
            return
        }
        if preview.contentView == nil {
            preview.contentView = NSHostingView(rootView: PreviewBody(model: model))
        }
        let w = min(Self.previewWidth, screenRect.width - 32)
        let h = min(372, screenRect.maxY - panel.frame.maxY - 26)
        guard h > 60 else { return }
        func rail(_ view: NSView?) -> RailView? {
            if let r = view as? RailView { return r }
            for v in view?.subviews ?? [] { if let r = rail(v) { return r } }
            return nil
        }
        var center = panel.frame.midX
        if let r = rail(panel.contentView) {
            center = panel.frame.minX + r.cardFrame(model.index).midX - r.contentView.bounds.minX
        }
        let x = max(screenRect.minX + 12, min(screenRect.maxX - w - 12, center - w / 2))
        preview.setFrame(NSRect(x: x, y: panel.frame.maxY + 10, width: w, height: h), display: true)
        if !preview.isVisible {
            panel.addChildWindow(preview, ordered: .above)
            preview.orderFront(nil)
        }
    }
    func show(on screen: NSScreen) {
        position(on: screen)
        panel.makeKeyAndOrderFront(nil)
        panel.focusSearch()
        if panel.searchField == nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.panel.isKeyWindow else { return }
                self.panel.focusSearch()
            }
        }
    }
    func hide() {
        model.previewing = false
        layoutPreview()
        panel.orderOut(nil)
        // 连续唤出时复用横排。空闲后连同卡片的 SwiftUI 图片状态一起释放。
        releaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.panel.isVisible else { return }
            self.panel.contentView = nil
            self.compactWidth = nil
            Assets.thumbnails.removeAllObjects()
            Assets.icons.removeAll()
        }
        releaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }
}
