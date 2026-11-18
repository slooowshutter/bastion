import AppKit
import PitwallKit

// Card A805. The sheets "Remove the old copy…" of a `MOVED` workspace and
// "Remove the half-made copy…" of a target in `MOVING` with an error
// (CONTRACTS-8.md 7.9, 7.12, section 9). Both ask for the name of the
// workspace, typed, as the delete of an archived workspace does
// (`DeleteWorkspaceSheet`); then the wiring (card A806) sends
// `delete_workspace` (`Connection.removeCopy`). An old copy that changed
// after its move is refused by the host with "the old copy changed after the
// move: <n> files"; the sheet then asks a second typed confirmation that
// names the count, and sends again with `even_if_changed`.

/// What the sheet shows.
public struct OldCopyModel: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The old copy of a `MOVED` workspace (7.12).
        case oldCopy
        /// The half-made copy of a target (7.9).
        case halfMade
    }

    public var kind: Kind
    public var workspaceID: String
    /// The name that the owner must type.
    public var workspaceName: String
    /// The host that holds the copy, for the texts.
    public var hostName: String
    public var typed = ""
    /// After the refusal "the old copy changed after the move: <n> files":
    /// n. Then the sheet asks again.
    public var changedFiles: Int?
    /// The second typed name.
    public var typedAgain = ""
    /// `delete_workspace` is on its way.
    public var isRemoving = false
    /// Why the host refused, for people. Empty: it did not.
    public var error = ""

    public init(kind: Kind, workspaceID: String, workspaceName: String, hostName: String) {
        self.kind = kind
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.hostName = hostName
    }

    /// "Remove the old copy of <name>?" or "Remove the half-made copy of
    /// <name>?".
    public var title: String {
        notBuilt("A805")
    }

    /// After the refusal of a changed old copy: a line that names the count
    /// ("1 file" or "<n> files") and asks for the name again. Empty before.
    public var secondText: String {
        notBuilt("A805")
    }

    /// "Remove" is on: `typed` is the name exactly, and after a refusal of
    /// a changed copy `typedAgain` is the name too, and nothing is on its way.
    public var canRemove: Bool {
        notBuilt("A805")
    }

    /// `even_if_changed` of the next send: true only after the second typed
    /// confirmation was asked (7.12).
    public var evenIfChanged: Bool {
        notBuilt("A805")
    }

    /// Takes the refusal of the host: for an old copy, `FAILED_PRECONDITION`
    /// "the old copy changed after the move: <n> files" sets `changedFiles`
    /// (and clears `typedAgain`); any other refusal goes into `error`.
    /// `isRemoving` ends.
    public mutating func refused(_ error: CommandError) {
        notBuilt("A805")
    }
}

/// What the owner did in the sheet. The view sends it and changes nothing.
public enum OldCopyAction: Equatable, Sendable {
    case typed(String)
    case typedAgain(String)
    /// "Remove", with the name as typed and `even_if_changed`.
    case remove(name: String, evenIfChanged: Bool)
    case cancel
}

public enum OldCopyID {
    public static let heading = "oldCopy.heading"
    public static let text = "oldCopy.text"
    public static let name = "oldCopy.name"
    public static let second = "oldCopy.second"
    public static let nameAgain = "oldCopy.nameAgain"
    public static let problem = "oldCopy.problem"
    public static let remove = "oldCopy.remove"
    public static let cancel = "oldCopy.cancel"
}

/// The sheet, in the look of `DeleteWorkspaceSheet`: the heading (`title`),
/// what the removal does, the field of the name, and after a refusal of a
/// changed copy the second text and a second field; "Remove" (enabled as
/// `canRemove`, `del` behind) and "Cancel". "Dumb": typing and clicks send
/// actions; the model decides.
@MainActor
public final class OldCopyView: NSView {
    public static var size: NSSize {
        notBuilt("A805")
    }

    public var model: OldCopyModel
    public var onAction: ((OldCopyAction) -> Void)?

    public init(model: OldCopyModel) {
        notBuilt("A805")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }
}
