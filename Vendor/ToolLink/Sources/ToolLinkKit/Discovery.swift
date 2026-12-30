import AppKit

public enum LinkAvailability: Equatable, Sendable {
    case ready, notInstalled, unsupported, multipleInstances
}

extension LocalTool {
    public var identifier: String {
        rawValue + (Bundle.main.bundleIdentifier?.hasSuffix(".preview") == true ? ".preview" : "")
    }

    static var current: LocalTool? {
        allCases.first { $0.identifier == Bundle.main.bundleIdentifier }
    }

    // 只有缺少显式清单时才允许旧标记。空清单、未知版本和声明错角色均不能扩大能力。
    public func actions(in info: [String: Any]) -> Set<LinkAction> {
        guard let value = info["ToolCapabilities"] else {
            return info["ToolHandoff"] as? Bool == true ? legacyActions : []
        }
        guard let entries = value as? [Any] else { return [] }
        return Set(entries.compactMap { value in
            guard let key = value as? String, let action = LinkAction(rawValue: key),
                  action.provider == self else { return nil }
            return action
        })
    }

    struct Installation {
        let url: URL
        let actions: Set<LinkAction>
        let running: NSRunningApplication?
    }

    func installation(at url: URL, running: NSRunningApplication? = nil) -> Installation? {
        // 直接读签名包中的当前声明，避免 Bundle 对同路径旧包的缓存。
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier else { return nil }
        return Installation(url: url, actions: actions(in: info), running: running)
    }

    func resolve() -> (LinkAvailability, Installation?) {
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { !$0.isTerminated }
        if let running = instances.first {
            guard instances.count == 1 else { return (.multipleInstances, nil) }
            guard let url = running.bundleURL, let match = installation(at: url, running: running)
            else { return (.unsupported, nil) }
            return (.ready, match)
        }
        let adjacent = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(name + ".app")
        if let match = installation(at: adjacent) { return (.ready, match) }
        for url in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier) {
            if let match = installation(at: url) { return (.ready, match) }
        }
        return (.notInstalled, nil)
    }

    public var availableActions: Set<LinkAction> {
        guard let caller = LocalTool.current, let package = resolve().1 else { return [] }
        return package.actions.filter { $0.callers.contains(caller) }
    }
}

extension ToolLink {
    public static func availability(for action: LinkAction) -> LinkAvailability {
        guard let sender = LocalTool.current, action.callers.contains(sender) else { return .unsupported }
        let (status, match) = action.provider.resolve()
        guard let match else { return status }
        return match.actions.contains(action) ? .ready : .unsupported
    }
}
