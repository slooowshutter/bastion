import AppKit
import ChatBenchCore

/// Candidate B of test D2. Card D2b writes it.
@MainActor
public final class CandidateB: ChatListCandidate {
    public static let name = "B"

    public init() {}

    public var view: NSView { notBuilt() }
    public func open(_ chat: Chat) async { notBuilt() }
    public func apply(_ event: StreamEvent) { notBuilt() }
    public var isAtBottom: Bool { notBuilt() }
    public func scrollUp(by points: CGFloat) async { notBuilt() }
    public func settle() async { notBuilt() }
    public func selectLastBlockAndCopy() async -> String { notBuilt() }
    public func snapshot() async -> NSBitmapImageRep? { notBuilt() }
    public func frameTimes() async -> [Double] { notBuilt() }

    private func notBuilt() -> Never { fatalError("not built yet: D2b") }
}
