import AppKit
import PitwallKit

// Card A13. What the header of the window says about the selected workspace,
// and the bar under it while the workspace is not ready. ARCHITECTURE.md
// section 20 (option A: a chip in the header says where the code runs).

public enum WorkspaceHeader {
    /// The title of the window: the name of the workspace, or "New
    /// workspace" while it has none.
    public static func title(_ workspace: PWWorkspace) -> String {
        notBuilt("A13")
    }

    /// The line beside the title: the name of the project, then the branch
    /// when there is one, then "port <n>" when the workspace has a port
    /// block, joined with " · ". For example "ide · caracas-2 · port 41010".
    public static func subtitle(_ workspace: PWWorkspace, project: PWProject?) -> String {
        notBuilt("A13")
    }

    /// The shell model with the header of this workspace: `title`,
    /// `subtitle`, and `headerHostID` set to the host of the workspace.
    /// Nothing else of the model changes.
    public static func apply(to model: ShellModel, workspace: PWWorkspace, project: PWProject?, hostID: String) -> ShellModel {
        notBuilt("A13")
    }
}

/// What the bar under the header shows.
public struct WorkspaceBarModel: Equatable, Sendable {
    public var workspaceID: String
    public var status: WorkspaceStatus
    /// `settingUp`: "Setting up: <step text>". `failed`: "Failed at <step
    /// text in lower case>: <message>".
    public var text: String
    /// True for `failed`: the bar has the buttons "Try again" and "Discard".
    public var canRetry: Bool

    public init(workspaceID: String, status: WorkspaceStatus, text: String, canRetry: Bool) {
        self.workspaceID = workspaceID
        self.status = status
        self.text = text
        self.canRetry = canRetry
    }

    /// The bar of a workspace, or `nil` when it needs none (`ready` and `other`).
    public static func make(_ workspace: PWWorkspace) -> WorkspaceBarModel? {
        notBuilt("A13")
    }
}

public enum WorkspaceBarAction: Equatable, Sendable {
    case retry(workspaceID: String)
    case discard(workspaceID: String)
}

public enum WorkspaceBarID {
    public static let text = "bar.text"
    public static let retry = "bar.retry"
    public static let discard = "bar.discard"
}

/// A bar of `WorkspaceBarView.height` points: a dot in the color of the
/// status (`RailBuilder.colorHex`), the text, and the two buttons when
/// `canRetry` is true.
@MainActor
public final class WorkspaceBarView: NSView {
    public static let height: CGFloat = 36

    public var model: WorkspaceBarModel {
        didSet { notBuilt("A13") }
    }

    public var onAction: ((WorkspaceBarAction) -> Void)?

    public init(model: WorkspaceBarModel) {
        notBuilt("A13")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }
}
