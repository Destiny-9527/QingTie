import Foundation

// 编码形状由已发布的 v1 报文固定，不能改动关联值的标签。
public enum ToolPart: Codable, Equatable, Sendable {
    case text(String)
    case image(Data)
}

public enum ToolRequest: Codable, Equatable, Sendable {
    public enum Picture: String, Codable, Sendable { case edit, recognize, pin }
    case picture(Picture, Data, returnID: UUID? = nil)
    case resume(UUID)
    case note([ToolPart])
    case task(String)
    case queue([String])
    case take([ToolPart])

    public var destination: LocalTool { action.provider }
    public func accepts(_ sender: LocalTool) -> Bool { action.callers.contains(sender) }
}

public struct ToolFailure: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
    public init(_ message: String) { self.message = message }
    public static let offline = ToolFailure("联动应用未就绪，请确认已更新并打开对应应用。")
    public static let interrupted = ToolFailure("联动结果未知，请先查看对方窗口或队列，避免重复操作。")
    public static let changed = ToolFailure("目标应用已变化，请重新打开对应应用后再试。")
}
