import AppKit
import QuickLookUI
import SwiftUI

extension Tests {
    static func renderSettings(root: URL, clips: [Clip], preferences: UserDefaults) throws {
        let model = Picker(folder: root, preferences: preferences)
        model.start(clips.map(Row.init))
        let shortcuts = Shortcut(prefs: preferences)
        let settings = SettingsState(model, shortcut: shortcuts, history: clips)
        let frame = NSRect(x: -6000, y: -4500, width: 574, height: 430)
        let window = DeckPanel(
            contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        window.setup()
        window.appearance = NSAppearance(named: .aqua)
        func view<V: View>(_ body: V, _ name: String) throws {
            let host = NSHostingView(rootView: body.background(Color(nsColor: .windowBackgroundColor)))
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.orderBack(nil)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.22))
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            let data = rep.representation(using: .png, properties: [:])!
            try data.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
            check(host.bounds.width > 400 && host.bounds.height > 300 && data.count > 8000, "原生视图渲染 " + name)
        }
        defer { window.orderOut(nil) }
        for (n, name) in ["keys", "actions", "storage"].enumerated() {
            settings.tab = n
            try view(PreferencesView(state: settings, picker: model), name)
        }
        try view(
            FavoriteEditor(clip: clips[0], groups: model.favoriteGroups, save: { _, _, _ in }, close: {}),
            "favorite")
        let file = root.appendingPathComponent("测试文件.txt")
        try Data("快速查看测试".utf8).write(to: file)
        try view(FilePreview(files: [file, file]).frame(width: 490, height: 340), "quicklook")
        func containsPreview(_ v: NSView) -> Bool {
            if let preview = v as? QLPreviewView { return preview.previewItem?.previewItemURL == file }
            return v.subviews.contains(where: containsPreview)
        }
        check(containsPreview(window.contentView!), "系统快速查看持有指定测试文件")
        window.contentView = nil
    }
}
