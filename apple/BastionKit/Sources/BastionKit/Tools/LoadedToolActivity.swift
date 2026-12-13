import Foundation

/// A pending input uses the running transcript style, but is not evidence that a tool started.
public struct LoadedToolActivity: Equatable, Sendable {
    public let status: ToolLineStatus
    public let pending: Bool
    public let duration: String?

    public init(_ call: LoadedToolCall) {
        status = call.line.status
        pending = call.pending
        duration = call.duration
    }

    public var running: Bool { status == .running && !pending }
    public var failed: Bool { status == .failed || status == .declined }
    public var word: String {
        if pending { return "Pending" }
        return running ? "Running" : status.label.capitalized
    }

    public var label: String { duration.map { "\(word) · \($0)" } ?? word }

    public func summary(running: Int) -> String {
        if running > 0 { return running == 1 ? "Running" : "\(running) running" }
        if status == .done, let duration { return "Last call \(duration)" }
        return word
    }
}
