import AppKit
import ServiceManagement

extension App {
    @discardableResult private func add(
        _ menu: NSMenu, _ title: String, _ key: String = "", checked: Bool = false, submenu: NSMenu? = nil
    ) -> NSMenuItem {
        let m = menu.addItem(
            withTitle: title, action: key.isEmpty ? nil : #selector(menuAction(_:)), keyEquivalent: "")
        m.target = self
        m.representedObject = key
        m.state = checked ? .on : .off
        if let submenu { m.submenu = submenu }
        return m
    }
    private func options() -> NSMenu {
        let m = NSMenu()
        for d in Density.allCases {
            add(
                m, d == .large ? "大卡片" : d.rawValue + "卡片", "density." + d.rawValue,
                checked: d == picker.density)
        }
        m.addItem(.separator())
        add(m, "打开时选中最新一条", "latest", checked: picker.latest)
        add(m, "打开时选中上一条", "previous", checked: !picker.latest)
        add(m, "单击直接粘贴", "single", checked: picker.singleClick)
        add(m, "固定面板", "pin", checked: picker.pinned)
        let appearance = NSMenu()
        for mode in ["跟随系统", "浅色", "深色"] {
            add(appearance, mode, "theme." + mode, checked: mode == (prefs.string(forKey: "theme") ?? "跟随系统"))
        }
        add(m, "面板外观", submenu: appearance)
        return m
    }
    func applyTheme() {
        switch prefs.string(forKey: "theme") {
        case "浅色": NSApp.appearance = NSAppearance(named: .aqua)
        case "深色": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
    func showOptions() {
        let m = options()
        m.popUp(
            positioning: nil, at: NSPoint(x: max(0, panel.frame.width - 210), y: panel.frame.height - 38),
            in: panel.contentView)
        panel.focusSearch()
    }
    func showSequence() {
        let m = NSMenu()
        for (n, id) in picker.ids.enumerated() {
            let c = picker.snapshot.first { $0.clip.id == id }?.clip
            let title =
                c.map { String($0.title.prefix(36)).replacingOccurrences(of: "\n", with: " ") } ?? "记录已失效"
            add(m, "\(n+1)   \(title)   ×", "unselect." + id)
        }
        if picker.ids.isEmpty { add(m, "按顺序点选要粘贴的卡片") }
        m.popUp(positioning: nil, at: NSPoint(x: 160, y: 36), in: panel.contentView)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === item.menu else { return }
        menu.removeAllItems()
        let info = Shortcut.choices[shortcut.index]
        add(menu, "打开轻贴    " + (shortcut.active ? info.0 : "快捷键冲突"), "show")
        add(menu, recorder.enabled ? "暂停记录" : "开始记录", "record")
        if let lastCaptured {
            add(menu, "本次启动最近记录于 " + lastCaptured.formatted(date: .omitted, time: .standard))
        }
        if !picker.problem.isEmpty { add(menu, picker.problem, "ack") }
        if picker.undoAvailable { add(menu, "撤销删除", "undo") }
        menu.addItem(.separator())
        add(menu, "面板偏好", submenu: options())
        let keys = NSMenu()
        for (i, choice) in Shortcut.choices.enumerated() {
            add(keys, choice.0, "key.\(i)", checked: i == shortcut.index && shortcut.active)
        }
        add(menu, "唤出快捷键", submenu: keys)
        let apps = NSMenu()
        if let front = NSWorkspace.shared.frontmostApplication, let id = front.bundleIdentifier,
            id != Bundle.main.bundleIdentifier, !recorder.sources.contains(id)
        {
            add(apps, "排除当前应用 · " + (front.localizedName ?? id), "exclude." + id)
            apps.addItem(.separator())
        }
        for id in recorder.sources.sorted() { add(apps, id, "exclude." + id, checked: true) }
        add(menu, "排除应用", submenu: apps)
        add(menu, "清理历史…", "clear")
        menu.addItem(.separator())
        add(menu, "允许直接粘贴…", "trust", checked: AXIsProcessTrusted())
        if !RecoveryState.preview {
            add(menu, "登录时启动", "login", checked: SMAppService.mainApp.status == .enabled)
            add(menu, "意外退出后自动恢复", "recovery", checked: recovery.status == .enabled)
            if recovery.status == .requiresApproval || SMAppService.mainApp.status == .requiresApproval {
                add(menu, "待批准 · 打开登录项设置…", "settings")
            }
        } else {
            add(menu, "预览版 · 独立历史，不提供登录与恢复服务")
        }
        menu.addItem(.separator())
        add(menu, "使用说明与隐私…", "help")
        add(menu, "退出轻贴", "quit")
    }
    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let fields = key.split(separator: ".", maxSplits: 1).map(String.init)
        switch fields[0] {
        case "show": DispatchQueue.main.async { [weak self] in self?.show() }
        case "record": setRecording(!recorder.enabled)
        case "ack": notice("")
        case "undo": action(.undo)
        case "pin": action(.pin)
        case "latest", "previous": prefs.set(key == "latest", forKey: "latest")
        case "single": prefs.set(!picker.singleClick, forKey: "singleClick")
        case "theme":
            prefs.set(fields[1], forKey: "theme")
            applyTheme()
        case "density":
            if let d = Density(rawValue: fields[1]) {
                picker.density = d
                picker.scrollToken += 1
                if let screen, panel.isVisible { ui.position(on: screen) }
            }
        case "unselect": picker.toggle(fields[1])
        case "exclude":
            var ids = recorder.sources
            if !ids.insert(fields[1]).inserted { ids.remove(fields[1]) }
            recorder.sources = ids
        case "key":
            if let n = Int(fields[1]), !shortcut.bind(n) {
                shortcut.bind(shortcut.index)
                alert("快捷键已占用", "请换一组，或通过菜单栏打开。")
            } else {
                notice("")
            }
        case "clear":
            let alert = NSAlert()
            alert.messageText = "要清理轻贴的本机历史吗？"
            alert.informativeText = "不会修改系统剪贴板或原始文件。清除后无法撤销。"
            alert.addButton(withTitle: "只清未收藏")
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "包括收藏在内全部清除")
            let result = alert.runModal()
            guard result == .alertFirstButtonReturn || result == .alertThirdButtonReturn else { return }
            hide()
            picker.start([])
            picker.undoAvailable = false
            Assets.thumbnails.removeAllObjects()
            library.submit { try $0.clear(includeFavorites: result == .alertThirdButtonReturn) }
        case "trust":
            if AXIsProcessTrusted() {
                alert("辅助功能已授权", "重新唤出面板时将尝试识别目标窗口。")
            } else {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                if let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                {
                    NSWorkspace.shared.open(url)
                }
            }
        case "login": toggleService(SMAppService.mainApp, isAgent: false)
        case "recovery": toggleService(recovery, isAgent: true)
        case "settings": SMAppService.openSystemSettingsLoginItems()
        case "help":
            alert(
                "轻贴 · QingTie",
                "按 " + Shortcut.choices[shortcut.index].0
                    + " 打开历史。输入搜索，方向键切换，空格预览，回车粘贴，⇧回车贴纯文本。⌘C 仅复制，⌘D 收藏，Delete 删除。多选时按点选顺序组合，⇧回车勾选。\n\n开启记录后，新内容保存在本机。普通历史最多保留 30 天、5000 条，图片预算 1 GB。敏感标记与应用排除无法识别所有秘密，处理敏感内容前请暂停记录。\n\n自动恢复可选，菜单退出不会重启。强制结束进程可能触发恢复，离线期间可能有漏记。"
            )
        case "quit":
            RecoveryState.disarm()
            NSApp.terminate(nil)
        default: break
        }
    }
    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
    func armRecovery() {
        do { try RecoveryState.arm() } catch { notice("无法写入恢复标记，自动恢复不可用。", sticky: true) }
    }
    private func toggleService(_ service: SMAppService, isAgent: Bool) {
        do {
            if service.status == .enabled || service.status == .requiresApproval {
                if isAgent { RecoveryState.disarm() }
                try service.unregister()
            } else {
                try service.register()
                if isAgent { armRecovery() }
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { alert("无法更改后台服务", error.localizedDescription) }
    }
}
