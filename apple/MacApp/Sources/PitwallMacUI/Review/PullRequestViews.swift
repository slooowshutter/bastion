import AppKit
import PitwallKit

// Card A28b. The pull request in the header (its chip, "Open PR" and
// "Push"), the confirmation of a push with force, and the body of the
// Checks drawer. Every size, font and color is in `Theme.Review`,
// `Theme.Sheet` and `Theme.Color`. CONTRACTS-6.md 5.2, 5.4 and 5.5,
// `design/reference/v15-drawer-checks.png`.

/// One check of a pull request (`Check` of the schema).
public struct CheckInfo: Equatable, Sendable, Identifiable {
    public enum State: String, Equatable, Sendable {
        case pending, passed, failed, skipped, cancelled

        /// The word at the right of a row: "running", "passed", "failed",
        /// "skipped", "cancelled".
        public var word: String {
            switch self {
            case .pending: "running"
            case .passed: "passed"
            case .failed: "failed"
            case .skipped: "skipped"
            case .cancelled: "cancelled"
            }
        }
    }

    public var name: String
    public var state: State
    /// Empty: the check has no page to open.
    public var url: String

    public var id: String { name }

    public init(name: String, state: State, url: String = "") {
        self.name = name
        self.state = state
        self.url = url
    }
}

/// The pull request of a branch (`PullRequest` of the schema).
public struct PullRequestInfo: Equatable, Sendable {
    public enum State: String, Equatable, Sendable {
        case open, draft, merged, closed
    }

    public var number: UInt32
    public var url: String
    public var state: State
    /// Sorted by name, at most `CHECKS_MAX`.
    public var checks: [CheckInfo]
    /// Counted by the host before the cut. Skipped and cancelled checks
    /// are in no count.
    public var passed: UInt32
    public var failed: UInt32
    public var pending: UInt32

    public init(number: UInt32, url: String, state: State, checks: [CheckInfo] = [], passed: UInt32 = 0, failed: UInt32 = 0, pending: UInt32 = 0) {
        self.number = number
        self.url = url
        self.state = state
        self.checks = checks
        self.passed = passed
        self.failed = failed
        self.pending = pending
    }
}

/// True for a URL that the app opens: it starts with "https://"
/// (CONTRACTS-6.md 5.4 rule 6). Every other text, the empty one included,
/// is never opened.
public func isOpenableURL(_ url: String) -> Bool {
    notBuilt("A28b")
}

// MARK: - The header

/// What the header shows about the branch on GitHub. Its owner (card A35)
/// makes it from the `git:` stream.
public struct PullRequestBarModel: Equatable, Sendable {
    /// `GitState.pull_request`. `nil`: the branch has none.
    public var pullRequest: PullRequestInfo?
    /// The project has a GitHub origin and a GitHub login, and the
    /// workspace is ready: "Open PR" can show.
    public var canCreate = false
    /// `GitState.unpushed`.
    public var unpushed: UInt32 = 0
    /// A `push_branch` is on its way.
    public var isPushing = false
    /// `GitState.pr_error`. Empty: the last ask worked.
    public var error = ""

    public init() {}
}

public enum PullRequestBarAction: Equatable, Sendable {
    /// A click on the chip: its URL. The owner of the view opens it in the
    /// browser.
    case openURL(String)
    /// "Open PR": the owner of the view shows the pull request sheet.
    case createPullRequest
    /// "Push": `push_branch` with no force.
    case push
}

public enum PullRequestBarID {
    /// The chip "#<number>".
    public static let chip = "prbar.chip"
    public static let create = "prbar.create"
    public static let push = "prbar.push"
    /// The warning mark of `error`.
    public static let error = "prbar.error"
}

/// The part of the header about the pull request: a row of chips, each
/// `Theme.Review.chipHeight` high with corners of `chipRadius`,
/// `chipPaddingX` at each side, `raised` behind and `hover` under the
/// pointer, `chipGap` apart. The view is as high as a chip. It is "dumb":
/// a click sends an action and changes nothing. Every chip is an
/// `NSControl`. From the left, each only when its rule holds:
///
/// 1. **The warning** (`PullRequestBarID.error`), when `error` is not
///    empty: the SF Symbol `exclamationmark.triangle` of 12 in `amber`,
///    with `error` as its tooltip. It is an image view, no button.
/// 2. **The chip of the pull request** (`PullRequestBarID.chip`), when
///    there is one: "#<number>" in `Theme.Font.mono(chipSize)`, in the
///    color of its state (CONTRACTS-6.md 5.5): open `add`, draft `soft`,
///    merged `blue`, closed `mute`. Its tooltip is "Pull request
///    #<number>, <state>" with the state as "open", "draft", "merged" or
///    "closed". A click sends `.openURL(url)`. With a URL that
///    `isOpenableURL` refuses, the chip is not enabled.
/// 3. **"Open PR"** (`PullRequestBarID.create`), when there is no pull
///    request, or the one there is merged or closed, and `canCreate` is
///    true: the title in `Theme.Font.ui(chipSize, .medium)`, `text`. A
///    click sends `.createPullRequest`.
/// 4. **"Push"** (`PullRequestBarID.push`), when `unpushed` is above 0:
///    the title "Push" in the same font, `text`; its tooltip is "1 commit
///    is not on origin" or "<n> commits are not on origin". While
///    `isPushing` its title is "Pushing…", in `mute`, and it is not
///    enabled. A click sends `.push`.
///
/// With nothing to show the view is empty and its width is 0.
@MainActor
public final class PullRequestBarView: NSView {
    /// What the view shows. A new value never sends an action. The view
    /// calls `invalidateIntrinsicContentSize()` when its width changes.
    public var model: PullRequestBarModel {
        get { notBuilt("A28b") }
        set { notBuilt("A28b") }
    }

    public var onAction: (@MainActor (PullRequestBarAction) -> Void)?

    public init(model: PullRequestBarModel) {
        notBuilt("A28b")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PullRequestBarView is made in code")
    }

    /// The width of the chips with their gaps, and `chipHeight`.
    public override var intrinsicContentSize: NSSize { notBuilt("A28b") }

    /// The color of the chip of a pull request in this state.
    public static func color(for state: PullRequestInfo.State) -> NSColor {
        notBuilt("A28b")
    }
}

// MARK: - The push with force

/// What the confirmation of a push with force shows. The app offers it
/// when a push answered `FAILED_PRECONDITION` (CONTRACTS-6.md 5.2, 5.5).
public struct ForcePushModel: Equatable, Sendable {
    public var branch = ""
    public var isPushing = false
    /// Why the push with force failed. Empty: it did not.
    public var error = ""

    public init() {}
}

public enum ForcePushAction: Equatable, Sendable {
    /// "Push with force": `push_branch` with `force` true.
    case forcePush
    case cancel
}

public enum ForcePushID {
    public static let heading = "force.heading"
    public static let text = "force.text"
    public static let branch = "force.branch"
    public static let problem = "force.problem"
    public static let push = "force.push"
    public static let cancel = "force.cancel"
}

/// The confirmation of a push with force: a view of `ForcePushSheet.size`,
/// on `surface`, "dumb", with `Theme.Sheet.padding` around. From the top:
/// 1. The heading (`ForcePushID.heading`): "Push with force?", as the
///    title of a sheet (`titleSize`, semibold, `text`, `titleHeight`).
///    Then `titleBottom`.
/// 2. The text (`ForcePushID.text`), in `Theme.Font.ui(textSize)`, `body`,
///    with the line height `textLineHeight`, on as many lines as it needs
///    at the width of the sheet: `ForcePushSheet.warning`.
/// 3. `gap`, then the branch (`ForcePushID.branch`): `model.branch` in
///    `Theme.Font.mono(metaSize)`, `soft`, cut in its middle when too long.
/// 4. When `error` is not empty: `gap`, and the error
///    (`ForcePushID.problem`) in `Theme.Font.ui(problemSize)`, `del`, cut
///    with "…".
/// 5. At the bottom right: "Push with force" (`ForcePushID.push`: a button
///    that destroys, `del` behind and its title in `bg`) and, `buttonGap`
///    to its left, "Cancel" (`ForcePushID.cancel`). While `isPushing` the
///    first one reads "Pushing…" and is not enabled. "Cancel" is always
///    enabled. They send `.forcePush` and `.cancel`.
@MainActor
public final class ForcePushSheet: NSView {
    public static let size = NSSize(width: 440, height: 220)

    /// The text of the confirmation: it says that the commits of origin
    /// that this branch does not have are replaced (CONTRACTS-6.md 5.5).
    public static let warning =
        "Origin has commits that this branch does not have. A push with force replaces them with the commits of this branch. Git refuses it when origin moved again since this workspace last saw it."

    public var model: ForcePushModel {
        get { notBuilt("A28b") }
        set { notBuilt("A28b") }
    }

    public var onAction: (@MainActor (ForcePushAction) -> Void)?

    public init(model: ForcePushModel) {
        notBuilt("A28b")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ForcePushSheet is made in code")
    }
}

// MARK: - The Checks drawer

/// What the Checks drawer shows. Its owner (card A35) makes it with `make`.
public struct ChecksDrawerModel: Equatable, Sendable {
    public var checks: [CheckInfo] = []
    /// The small text of the head of the drawer.
    public var meta = ""
    /// A line under the list, in `mute`. Empty: none.
    public var note = ""
    /// Shown in place of the list while `checks` is empty.
    public var emptyText = ""

    public init() {}

    /// The model of a branch.
    /// - `checks`: those of the pull request, in their order. With no pull
    ///   request: none.
    /// - `meta`: with checks that count, "<passed> of <n> passed", where
    ///   `n` is `passed` + `failed` + `pending`; with a pull request and
    ///   `n` 0: "no checks"; with no pull request: empty.
    /// - `emptyText`: with no pull request "This branch has no pull
    ///   request."; with one that has no check "This pull request has no
    ///   check."; else empty.
    /// - `note`: `error` when it is not empty (`GitState.pr_error`: the
    ///   list is then the last one that the host got).
    public static func make(pullRequest: PullRequestInfo?, error: String) -> ChecksDrawerModel {
        notBuilt("A28b")
    }
}

public enum ChecksDrawerAction: Equatable, Sendable {
    /// A click on a check: its URL.
    case openURL(String)
}

public enum ChecksID {
    /// The row of a check, the label of its name and the label of its
    /// word, by the name of the check.
    public static func row(_ name: String) -> String { "checks.row.\(name)" }
    public static func name(_ name: String) -> String { "checks.name.\(name)" }
    public static func word(_ name: String) -> String { "checks.word.\(name)" }
    public static let note = "checks.note"
    public static let empty = "checks.empty"
}

/// The body of the Checks drawer. The shell draws the drawer around it
/// (the head with "Checks" and `model.meta`). The view is "dumb" and lays
/// out with no window on the screen.
///
/// **The list**: one row for each check, from the top, with
/// `bodyPaddingX` at each side, in a scroll view with a vertical scroller
/// of the overlay style, down to the note or to the bottom. A row is a
/// button (an `NSControl`) with the identifier `ChecksID.row(name)`,
/// `checkRowHeight` high, with corners of `rowRadius` and `hoverWash`
/// behind it while the pointer is over it. A click sends `.openURL(url)`;
/// with a URL that `isOpenableURL` refuses, the row is not enabled. From
/// the left, `checkRowPaddingX` from the edge and `checkGap` apart:
/// - the icon of the state, `checkIcon` wide: passed, the SF Symbol
///   `checkmark` in `add`; pending, `circle.dashed` in `amber` (it pulses
///   as a working dot: SHEET.md, "Motion"); failed, `xmark.circle` in
///   `del`; skipped and cancelled, `slash.circle` in `faint`;
/// - the name (`ChecksID.name(name)`) in `Theme.Font.ui(checkNameSize)`:
///   `text`, and `mute` for a skipped or cancelled check; cut with "…".
///
/// At the right, `checkRowPaddingX` from the edge: the word of the state
/// (`ChecksID.word(name)`: `state.word`) in
/// `Theme.Font.mono(checkMetaSize)`, `mute`. The name ends `checkGap`
/// before it.
///
/// **The note** (`ChecksID.note`), when not empty: `noteHeight` high at
/// the bottom, `bodyPaddingX` + `checkRowPaddingX` from the left,
/// `Theme.Font.ui(noteSize)`, `amber`, cut with "…".
///
/// **With no check**, a label with the identifier `ChecksID.empty` shows
/// `model.emptyText`, centered, `emptyTop` under the top, in
/// `Theme.Font.ui(emptySize)`, `mute`.
@MainActor
public final class ChecksDrawerView: NSView {
    public var model: ChecksDrawerModel {
        get { notBuilt("A28b") }
        set { notBuilt("A28b") }
    }

    public var onAction: (@MainActor (ChecksDrawerAction) -> Void)?

    public init(model: ChecksDrawerModel) {
        notBuilt("A28b")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ChecksDrawerView is made in code")
    }
}
