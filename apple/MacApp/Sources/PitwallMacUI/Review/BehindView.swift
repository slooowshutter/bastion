import AppKit
import PitwallKit

// Card A29. "Behind <base> by <n>" and the button "Rebase" in the header
// of a workspace. The texts are `Rebase` (PitwallKit). Every size, font
// and color is in `Theme.Review` and `Theme.Color`. CONTRACTS-6.md
// section 6.

/// What the header shows about the base. Its owner (card A35) makes it
/// from the `git:` stream.
public struct BehindModel: Equatable, Sendable {
    /// The base of the project, as the owner reads it: "origin/main".
    public var base = ""
    /// `GitState.behind`. 0: nothing shows (a project with no origin is
    /// always 0).
    public var behind: UInt32 = 0
    /// False: the button is off (the host is not connected, or the
    /// workspace is not ready).
    public var isEnabled = true

    public init() {}

    public init(base: String, behind: UInt32, isEnabled: Bool = true) {
        self.base = base
        self.behind = behind
        self.isEnabled = isEnabled
    }
}

public enum BehindAction: Equatable, Sendable {
    /// "Rebase": the prompt to send to the chat on the screen
    /// (`Rebase.prompt(base:)`). With no chat in the workspace, the owner
    /// of the view makes one first.
    case rebase(prompt: String)
}

public enum BehindID {
    public static let text = "behind.text"
    public static let rebase = "behind.rebase"
}

/// The part of the header about the base. With `behind` above 0, from the
/// left: the text (`BehindID.text`): `Rebase.behindText(base:behind:)` in
/// `Theme.Font.ui(Theme.Review.headerSize)`, `amber`; `chipGap`; and the
/// button "Rebase" (`BehindID.rebase`): a chip of the header
/// (`chipHeight` high, corners of `chipRadius`, `chipPaddingX` at each
/// side, `raised` behind and `hover` under the pointer), its title in
/// `Theme.Font.ui(chipSize, .medium)`, `text` (`mute` when it is off). A
/// click sends `.rebase` with the prompt of `model.base`, and changes
/// nothing. The button is enabled when `model.isEnabled`.
///
/// With `behind` 0 the view is empty and its width is 0. The view is as
/// high as a chip, and the text is centered in that height.
@MainActor
public final class BehindView: NSView {
    /// What the view shows. A new value never sends an action. The view
    /// calls `invalidateIntrinsicContentSize()` when its width changes.
    public var model: BehindModel {
        get { notBuilt("A29") }
        set { notBuilt("A29") }
    }

    public var onAction: (@MainActor (BehindAction) -> Void)?

    public init(model: BehindModel) {
        notBuilt("A29")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("BehindView is made in code")
    }

    /// The width of the text, the gap and the button, and `chipHeight`.
    /// A width of 0 with `behind` 0.
    public override var intrinsicContentSize: NSSize { notBuilt("A29") }
}
