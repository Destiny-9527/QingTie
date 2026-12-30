import ToolLinkKit
import AppKit

extension App {
    static func temporary(_ parts: [ToolPart], source: LocalTool) throws -> [Clip] {
        guard !parts.isEmpty else { throw ToolFailure("没有可取回的内容。") }
        let origin = Source(id: source.identifier, name: source.name)
        return try parts.map { part in
            let input: Incoming
            switch part {
            case .text(let text):
                guard !text.isEmpty else { throw ClipError.invalid }
                input = Incoming(kind: Kind.classify(text), text: text)
            case .image(let bytes):
                let type: NSPasteboard.PasteboardType = bytes.starts(with: [137, 80, 78, 71]) ? .png : .tiff
                input = Incoming(kind: .image, extra: bytes, format: type.rawValue)
            }
            return try Clip(input, source: origin, temporary: true)
        }
    }

    static func packet(_ action: ToolAction, clips: [Clip], folder: URL, returnID: UUID? = nil) throws -> ToolRequest {
        guard let first = clips.first else { throw ClipError.missing }
        switch action {
        case .note:
            return .note(try clips.map { clip in
                switch clip.kind {
                case .files: throw ToolFailure("请先取消勾选文件，便签仅接收文字、链接和图片。")
                case .image: return .image(try Clipboard.blob(clip, folder: folder))
                default: return .text(clip.text)
                }
            })
        case .task:
            guard clips.count == 1 && !first.text.isEmpty else { throw ClipError.invalid }
            return .task(first.text)
        case .edit, .pin, .recognize:
            guard clips.count == 1 && first.kind == .image else { throw ClipError.invalid }
            let mode: ToolRequest.Picture = action == .edit ? .edit : action == .pin ? .pin : .recognize
            return .picture(mode, try Clipboard.blob(first, folder: folder), returnID: returnID)
        }
    }

    func handoff(_ action: ToolAction) {
        guard !sendingHandoff else { return }
        do {
            let clips = try picker.commitClips()
            let folder = library.folder
            let canResume = LocalTool.clips.actions(in: Bundle.main.infoDictionary ?? [:]).contains(.resumeSelection)
            let returnID = action == .edit && !picker.taking && canResume ? UUID() : nil
            sendingHandoff = true
            resumeEditor = returnID
            Task { @MainActor in
                defer { sendingHandoff = false }
                do {
                    let packet = try await Task.detached(priority: .userInitiated) {
                        try App.packet(action, clips: clips, folder: folder, returnID: returnID)
                    }.value
                    guard !recorder.blocked else { return }
                    try await ToolLink.send(packet)
                    if !picker.pinned && !picker.taking { hide() }
                } catch { notice(error.localizedDescription) }
            }
        } catch { notice(error.localizedDescription) }
    }
}
