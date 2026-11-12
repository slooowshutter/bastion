import AppKit
import PitwallKit

// Card A28a. The sheet that makes a pull request: its title, its body, the
// draft mark, and how many files are not committed. A pull request is made
// only on the owner's click (ARCHITECTURE.md section 9). The words and the
// checks are `PullRequestDraft` (PitwallKit). Every size, font and color is
// in `Theme.Sheet` and `Theme.Color`. CONTRACTS-6.md 5.3.

/// What the pull request sheet shows. Its owner (card A35) makes it.
public struct PullRequestSheetModel: Equatable, Sendable {
    /// What the fields start with: `PullRequestDraft.make(chatTitles:)`.
    public var draft = PullRequestDraft(title: "", body: "", isDraft: false)
    /// The branch of the workspace and the base branch of the project, for
    /// the line under the title of the sheet.
    public var branch = ""
    public var baseBranch = ""
    /// The count of files of the worktree that are not committed.
    public var uncommitted = 0
    /// `create_pull_request` is on its way.
    public var isCreating = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}
}

/// What the owner did in the pull request sheet.
public enum PullRequestSheetAction: Equatable, Sendable {
    /// "Create": the draft as the fields have it, cleaned
    /// (`PullRequestDraft.cleaned`).
    case create(PullRequestDraft)
    case cancel
}

/// The identifiers of the views of the pull request sheet.
public enum PullRequestSheetID {
    public static let heading = "pr.heading"
    /// "<branch> into <baseBranch>".
    public static let branches = "pr.branches"
    /// The text field of the title.
    public static let title = "pr.title"
    /// The `NSTextView` of the body.
    public static let body = "pr.body"
    /// The checkbox "Draft".
    public static let draft = "pr.draft"
    /// The line of files that are not committed.
    public static let uncommitted = "pr.uncommitted"
    /// The line of a problem or of an error.
    public static let problem = "pr.problem"
    public static let create = "pr.create"
    public static let cancel = "pr.cancel"
}

/// The pull request sheet: a view of `PullRequestSheet.size`, on `surface`.
///
/// The view keeps what the owner types (the title, the body, the draft
/// mark): that is its only state. A click sends an action through
/// `onAction`. Every button is an `NSControl`. The view lays out with no
/// window on the screen. A label of one line is as wide as its
/// `fittingSize`, or it cuts its text with "…".
///
/// **The layout**, with `Theme.Sheet.padding` at each side, above and
/// under, from the top:
/// 1. The heading (`PullRequestSheetID.heading`): "New pull request", in
///    `Theme.Font.ui(titleSize, .semibold)`, `text`, a line of `titleHeight`.
/// 2. `labelGap`, then the branches (`PullRequestSheetID.branches`):
///    "<branch> into <baseBranch>" in `Theme.Font.mono(metaSize)`, `mute`,
///    a line of `labelHeight`, cut in its middle when too long. Then
///    `titleBottom`.
/// 3. The label "Title" (`Theme.Font.ui(textSize)`, `soft`, `labelHeight`
///    high), `labelGap`, and the field of the title: `fieldHeight` high,
///    `raised` behind, corners of `fieldRadius`, with inside it,
///    `fieldPaddingX` from each side, a text field with the identifier
///    `PullRequestSheetID.title`: no border, no background, no focus ring,
///    `Theme.Font.ui(textSize)` in `text`. Then `gap`.
/// 4. The label "Description", `labelGap`, and the body: a box that takes
///    all the height that is left, `raised` behind, corners of
///    `fieldRadius`, with inside it a scroll view (a vertical scroller of
///    the overlay style) and an `NSTextView` with the identifier
///    `PullRequestSheetID.body`: plain text (`isRichText` false),
///    `Theme.Font.ui(textSize)` in `text`, the line height
///    `textLineHeight`, no background, `fieldPaddingX` at the sides and 8
///    above and under its text, lines wrap at the width of the box, no
///    automatic quotes, dashes or text replacement. Then `gap`.
/// 5. A row of `buttonHeight`: at the left the checkbox "Draft"
///    (`PullRequestSheetID.draft`: an `NSButton` of the type `.switch`,
///    its title in `Theme.Font.ui(textSize)`, `body`; a click on it
///    changes its state and sends nothing). At the right "Create"
///    (`PullRequestSheetID.create`) and, `buttonGap` to its left, "Cancel"
///    (`PullRequestSheetID.cancel`): buttons of the sheet as `Theme.Sheet`
///    says ("Create" is the main button). While `isCreating`, "Create"
///    reads "Creating…".
/// 6. Between the body and that row, each only when it has a text, each a
///    line of `textLineHeight` in `Theme.Font.ui(textSize)`, cut with "…":
///    the files that are not committed (`PullRequestSheetID.uncommitted`:
///    `PullRequestDraft.uncommittedText(model.uncommitted)`, in `amber`),
///    and the problem (`PullRequestSheetID.problem`, in `del`): `model.error`
///    when it is not empty, else the `text` of the problem of what the
///    fields hold now, but not for an empty title (an empty title only
///    turns "Create" off). The body gives them their room.
///
/// **Create** is enabled when the draft of the fields has no problem
/// (`PullRequestDraft.problem`) and `isCreating` is false. A click sends
/// `.create` with the cleaned draft. "Cancel" sends `.cancel`, also while
/// `isCreating`. The fields cannot be edited while `isCreating`.
///
/// A change of the title is heard by the notification
/// `NSControl.textDidChangeNotification` of the field and by its action; a
/// change of the body by `textDidChange` of the text view. Each one looks
/// at the problem again.
@MainActor
public final class PullRequestSheet: NSView {
    public static let size = NSSize(width: 560, height: 480)

    /// What the view shows. A new value never sends an action. The fields
    /// take `model.draft` only when the draft of the new value is not the
    /// draft of the value before: a new `error` or `isCreating` does not
    /// touch what the owner typed.
    public var model: PullRequestSheetModel {
        get { notBuilt("A28a") }
        set { notBuilt("A28a") }
    }

    public var onAction: (@MainActor (PullRequestSheetAction) -> Void)?

    public init(model: PullRequestSheetModel) {
        notBuilt("A28a")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PullRequestSheet is made in code")
    }

    /// The draft as the fields have it now, not cleaned.
    public var draft: PullRequestDraft { notBuilt("A28a") }
}
