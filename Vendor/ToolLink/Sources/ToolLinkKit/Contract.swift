// 由 Tools/generate.py 根据 Contracts/actions.json 生成。
import Foundation

public enum LocalTool: String, CaseIterable, Sendable {
    case capture = "local.qingjie.capture"
    case clips = "local.qingtie.clipboard"
    case board = "local.glowboard.app"

    public var name: String {
        switch self {
        case .capture: "轻截"
        case .clips: "轻贴"
        case .board: "GlowBoard"
        }
    }

    public var legacyActions: Set<LinkAction> {
        switch self {
        case .capture: [.editImage, .recognizeImage, .pinImage]
        case .clips: [.appendQueue, .prepareSelection, .resumeSelection]
        case .board: [.noteDraft, .taskDraft]
        }
    }
}

public enum LinkOutcome: String, Sendable {
    case appended
    case bestEffort
    case draftOpened
    case editorOpened
    case pinOpened
    case preselected
    case recognitionOpened
}

public enum LinkAction: String, CaseIterable, Sendable {
    case editImage = "capture.image.edit@1"
    case recognizeImage = "capture.image.ocr@1"
    case pinImage = "capture.image.pin@1"
    case noteDraft = "board.note.draft@1"
    case taskDraft = "board.task.draft@1"
    case appendQueue = "clips.queue.append@1"
    case prepareSelection = "clips.selection.prepare@1"
    case resumeSelection = "clips.selection.resume@1"

    public var provider: LocalTool {
        switch self {
        case .editImage: .capture
        case .recognizeImage: .capture
        case .pinImage: .capture
        case .noteDraft: .board
        case .taskDraft: .board
        case .appendQueue: .clips
        case .prepareSelection: .clips
        case .resumeSelection: .clips
        }
    }

    public var callers: Set<LocalTool> {
        switch self {
        case .editImage: [.clips]
        case .recognizeImage: [.clips]
        case .pinImage: [.clips, .board]
        case .noteDraft: [.capture, .clips]
        case .taskDraft: [.capture, .clips]
        case .appendQueue: [.capture]
        case .prepareSelection: [.board]
        case .resumeSelection: [.capture]
        }
    }

    public var outcome: LinkOutcome {
        switch self {
        case .editImage: .editorOpened
        case .recognizeImage: .recognitionOpened
        case .pinImage: .pinOpened
        case .noteDraft: .draftOpened
        case .taskDraft: .draftOpened
        case .appendQueue: .appended
        case .prepareSelection: .preselected
        case .resumeSelection: .bestEffort
        }
    }
}

extension ToolRequest {
    public var action: LinkAction {
        switch self {
        case .picture(.edit, _, _): .editImage
        case .picture(.recognize, _, _): .recognizeImage
        case .picture(.pin, _, _): .pinImage
        case .note: .noteDraft
        case .task: .taskDraft
        case .queue: .appendQueue
        case .take: .prepareSelection
        case .resume: .resumeSelection
        }
    }
}
