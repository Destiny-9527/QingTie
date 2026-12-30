import AppKit
import SwiftUI

final class SettingsState: ObservableObject {
    let shortcut: Shortcut
    let picker: Picker
    let prefs: UserDefaults
    @Published var tab = 0
    @Published var recording: HotKeyRole?
    @Published var feedback = ""
    @Published var limits: Limits
    @Published var history: [Clip]
    @Published var saving = false
    @Published var report: SpaceReport?
    @Published var confirms: SpaceReport?
    var apply: ((Limits, Set<String>) -> Void)?
    var close: () -> Void = {}
    init(_ picker: Picker, shortcut: Shortcut, history: [Clip]) {
        self.shortcut = shortcut
        self.picker = picker
        self.history = history
        prefs = picker.preferences
        limits = Limits.load(picker.preferences)
    }
    func listen(_ role: HotKeyRole?) {
        recording = role
        shortcut.recording = role
        shortcut.recorded = role == nil ? nil : { [weak self] key in self?.accept(key) }
        feedback = role == nil ? "" : "请按组合键或 F 键，Esc 取消"
    }
    func accept(_ chord: Chord?) {
        guard let recording else { return }
        if let chord, chord.code == 9, chord.flags == Chord.commandOnly {
            listen(nil)
            feedback = "⌘V 用于系统粘贴，请选择其他组合。"
            return
        }
        let ok = shortcut.bind(recording, to: chord)
        listen(nil)
        feedback = ok ? "已更新" + recording.title : "该快捷键已占用，保留原设置。"
        picker.nextKey = shortcut.registered(.next) ? shortcut.label(.next) : "下一条"
    }
    func key(_ event: NSEvent) {
        guard !event.isARepeat else { return }
        if event.keyCode == 53 {
            listen(nil)
            return
        }
        guard let key = Chord.from(event) else {
            feedback = "请加上 ⌃、⌥ 或 ⌘，也可直接使用 F 键。"
            return
        }
        accept(key)
    }
    func reload() {
        report = SpaceReport(history, limits: limits, folder: picker.folder)
    }
    func requestApply() {
        reload()
        guard let report else { return }
        if report.victims.isEmpty { save(report) } else { confirms = report }
    }
    func save(_ snapshot: SpaceReport) {
        saving = true
        feedback = ""
        apply?(limits, snapshot.victims)
    }
    func complete(_ result: String) {
        feedback = result
        saving = false
        confirms = nil
        reload()
    }
}

struct PreferencesView: View {
    @ObservedObject var state: SettingsState
    @ObservedObject var picker: Picker
    let tabs = ["快捷键", "粘贴操作", "历史与空间"]
    var prefs: UserDefaults { state.prefs }
    var shortcut: Shortcut { state.shortcut }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "doc.on.clipboard").foregroundStyle(Color.jade)
                Text("轻贴设置").font(.title3.bold())
                Spacer()
                SwiftUI.Picker("设置", selection: $state.tab) {
                    ForEach(tabs.indices, id: \.self) { i in Text(tabs[i]).tag(i) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 310)
            }
            Divider()
            Group {
                switch state.tab {
                case 0: keys
                case 1: actions
                default: storage
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack {
                Text(state.feedback).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if state.tab == 2 {
                    Button("恢复默认") {
                        state.limits = Limits()
                        state.reload()
                    }
                    Button("应用限制") { state.requestApply() }.buttonStyle(.borderedProminent)
                } else {
                    Button("完成") { state.close() }.buttonStyle(.borderedProminent)
                }
            }
        }.padding(22).frame(width: 574, height: 430)
            .tint(Color.jade).disabled(state.saving)
            .onChange(of: state.tab) { _, t in
                state.listen(nil)
                if t == 2 { state.reload() }
            }
            .onDisappear { state.listen(nil) }
            .alert(
                "应用限制并清理历史？",
                isPresented: .init(get: { state.confirms != nil }, set: { if !$0 { state.confirms = nil } }),
                presenting: state.confirms
            ) { snapshot in
                Button("取消", role: .cancel) {}
                Button("清理并应用", role: .destructive) { state.save(snapshot) }
            } message: { snapshot in
                Text(snapshot.summary + " 清理后无法撤销。")
            }
    }
    var keys: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(HotKeyRole.allCases, id: \.self) { role in
                HStack {
                    Text(role.title)
                    Spacer()
                    if role.saved(in: prefs) != nil && !shortcut.registered(role) {
                        Text("未注册").foregroundStyle(.orange).font(.caption)
                    }
                    Button {
                        state.listen(state.recording == role ? nil : role)
                    } label: {
                        Text(state.recording == role ? "按下新组合…" : shortcut.label(role)).frame(minWidth: 94)
                    }.accessibilityLabel("录制" + role.title)
                    Button(role == .append ? "清除" : "还原") {
                        state.listen(role)
                        state.accept(role.fallback)
                    }
                    if role == .next {
                        Button("停用") {
                            state.listen(role)
                            state.accept(nil)
                        }
                    } else {
                        Color.clear.frame(width: 50, height: 1)
                    }
                }
            }
            Divider()
            Toggle(
                "双击 Option 键唤出或收起面板",
                isOn: .init(
                    get: { prefs.bool(forKey: "doubleOption") },
                    set: { value in
                        prefs.set(value, forKey: "doubleOption")
                        shortcut.observeOption(value)
                        state.feedback = value && !shortcut.doubleAvailable ? "尚未获得键盘事件访问权限。" : "快捷键设置已保存"
                    }))
            if prefs.bool(forKey: "doubleOption") && !shortcut.doubleAvailable {
                HStack {
                    Button("打开输入监控设置") {
                        if let url = URL(
                            string:
                                "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
                        {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Button("重新检查") {
                        shortcut.refresh()
                        state.feedback = shortcut.doubleAvailable ? "已启用双击 Option" : "授权后如未生效，请重新启动轻贴。"
                    }
                }
            }
            Text("点键位后按新组合。双击识别需要输入监控或辅助功能权限，不保存按键内容。并行运行其他剪贴板工具时，请避免两边启用相同手势。").font(.callout).foregroundStyle(
                .secondary)
        }
    }
    var actions: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(GestureChoice.allCases, id: \.self) { gesture in
                HStack {
                    Text(gesture.rawValue)
                    Spacer()
                    SwiftUI.Picker(
                        gesture.rawValue,
                        selection: .init(
                            get: { gesture.read(prefs) },
                            set: { v in
                                prefs.set(v.rawValue, forKey: gesture.key)
                                state.objectWillChange.send()
                                state.feedback = "已保存"
                            })
                    ) {
                        ForEach(gesture.options, id: \.self) { v in Text(v.rawValue).tag(v) }
                    }.labelsHidden().frame(width: 184)
                }
            }
            Divider()
            Toggle(
                "默认粘贴为纯文本",
                isOn: .init(
                    get: { picker.plainDefault },
                    set: { v in
                        prefs.set(v, forKey: "preferPlain")
                        state.objectWillChange.send()
                    }))
            Toggle("操作后关闭面板（关闭此项即固定面板）", isOn: .init(get: { !picker.pinned }, set: { picker.pinned = !$0 }))
            Text("纯文本只影响文字和链接。⇧回车临时贴纯文本，⌘C 仅复制原格式。多选时回车用于组合。").font(.callout).foregroundStyle(.secondary)
        }
    }
    func limit(_ title: String, _ value: SwiftUI.Binding<Int>, _ options: [Int], _ unit: Int, _ suffix: String)
        -> some View
    {
        HStack {
            Text(title)
            Spacer()
            SwiftUI.Picker(title, selection: value) {
                ForEach(options, id: \.self) { v in Text("\(v) " + suffix).tag(v * unit) }
            }.labelsHidden().frame(width: 178)
        }
    }
    var storage: some View {
        VStack(alignment: .leading, spacing: 13) {
            if let r = state.report {
                HStack(spacing: 24) {
                    ForEach(["原图", "富文本附件", "数据库"], id: \.self) { label in
                        VStack(alignment: .leading) {
                            Text(label).foregroundStyle(.secondary).font(.callout)
                            Text(
                                SpaceReport.size(
                                    label == "原图" ? r.images : (label == "数据库" ? r.database : r.rich))
                            ).font(.title3.weight(.medium)).monospacedDigit()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(12).background(Color.jade.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            limit("普通历史保留时间", $state.limits.days, [1, 7, 14, 30, 60, 90, 180, 365], 1, "天")
            limit("普通历史条数", $state.limits.count, [100, 500, 1000, 2000, 5000, 10000, 20000], 1, "条")
            limit("原图存储上限（含收藏）", $state.limits.bytes, [100, 250, 500, 1000, 2000, 5000], 1_000_000, "MB")
            if let r = state.report {
                Text(r.summary).foregroundStyle(r.victims.isEmpty ? Color.secondary : Color.orange)
                Text("收藏不会自动清理。原图预算被收藏占满时，轻贴会跳过新图片。").font(.callout).foregroundStyle(.secondary)
            }
        }.onAppear { state.reload() }.onChange(of: state.limits) { _, _ in state.reload() }
    }
}
