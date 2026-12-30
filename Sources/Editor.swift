import AppKit
import SwiftUI

struct FavoriteEditor: View {
    let clip: Clip
    let groups: [String]
    let save: (String, String, String?) -> Void
    let close: () -> Void
    @State private var alias: String
    @State private var group: String
    @State private var content: String
    @State private var edit = false
    init(
        clip: Clip, groups: [String], save: @escaping (String, String, String?) -> Void,
        close: @escaping () -> Void
    ) {
        self.clip = clip
        self.groups = groups
        self.save = save
        self.close = close
        _alias = State(initialValue: clip.alias)
        _group = State(initialValue: clip.group)
        _content = State(initialValue: clip.text)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("收藏与分组", systemImage: "star.fill").font(.headline).foregroundStyle(Color.jade)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                GridRow {
                    Text("别名")
                    TextField("例如　周报查询", text: $alias)
                }
                GridRow {
                    Text("分组")
                    HStack {
                        TextField("输入新组名，留空为未分组", text: $group)
                        Menu("已有分组") {
                            Button("未分组") { group = "" }
                            ForEach(groups.filter { !$0.isEmpty }, id: \.self) { name in
                                Button(name) { group = name }
                            }
                        }.frame(width: 112)
                    }
                }
            }.textFieldStyle(.roundedBorder)
            if !clip.text.isEmpty {
                Toggle("修改收藏正文", isOn: $edit)
                if edit {
                    TextEditor(text: $content).font(
                        .system(size: 14, design: clip.kind == .code ? .monospaced : .default)
                    )
                    .padding(6).background(
                        Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    Text("修改后用新纯文本替换这条收藏。原内容保留在普通历史，按历史规则清理。").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !edit {
                Text(String(clip.title.prefix(360))).lineLimit(5).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(12)
                    .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            }
            HStack {
                Spacer()
                Button("取消") { close() }.keyboardShortcut(.cancelAction)
                Button("保存收藏") { save(alias, group, edit ? content : nil) }.disabled(edit && content.isEmpty)
                    .buttonStyle(.borderedProminent).tint(Color.jade)
            }
        }.padding(22).frame(width: 520, height: 364)
    }
}
extension App {
    func present<V: View>(_ content: V, title: String) {
        let host = NSHostingView(rootView: content)
        let size = host.fittingSize
        auxiliary.title = title
        auxiliary.contentView = host
        auxiliary.setContentSize(size)
        auxiliary.center()
        auxiliary.makeKeyAndOrderFront(nil)
    }
    func showSettings(page: Int = 0) {
        hide()
        if auxiliary.isVisible { auxiliary.close() }
        refreshKeys()
        let state = SettingsState(picker, shortcut: shortcut, history: rows.map(\.clip))
        state.tab = page
        settingsState = state
        state.close = { [weak self] in self?.auxiliary.close() }
        state.apply = { [weak self, weak state] value, approved in
            guard let self else { return }
            let prefs = self.prefs
            self.library.submit { store in
                try store.configure(value, approved: approved)
                value.save(prefs)
                DispatchQueue.main.async { [weak state] in state?.complete("已应用历史限制") }
            }
        }
        present(PreferencesView(state: state, picker: picker), title: "偏好设置")
    }
    func editFavorite(_ id: String) {
        guard let item = rows.first(where: { $0.clip.id == id })?.clip else { return }
        hide()
        editingFavorite = true
        let editor = FavoriteEditor(
            clip: item, groups: picker.favoriteGroups,
            save: { [weak self] alias, group, text in
                self?.library.submit { [weak self] store in
                    try store.editFavorite(id, alias: alias, group: group, newText: text)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.editingFavorite else { return }
                        self.auxiliary.close()
                        self.notice("已保存到收藏")
                        self.show(favorites: true)
                    }
                }
            }, close: { [weak self] in self?.auxiliary.close() })
        present(editor, title: "轻贴")
    }
}
