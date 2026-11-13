import AppKit
import PitwallKit

// Card A41. The views of a chat that cannot go on, beside the buttons
// under a notice (`ChatListView`): the confirmation of "Start anyway" with
// the files of the project's own config, the question of a checkpoint that
// cannot be restored as it is, and the line above the login terminal. The
// texts are `NoticeActions` (PitwallKit). Every size, font and color is in
// `Theme.Sheet`, `Theme.Chat` and `Theme.Color`. CONTRACTS-5.md 5.10, 18.5,
// 18.6 and section 16 rule 5.

// MARK: - "Start anyway"

/// What the confirmation of "Start anyway" shows. Its owner (card A42)
/// sends `read_project_config` and puts the answer here.
public struct ProjectConfigModel: Equatable, Sendable {
    /// The name of the agent whose config it is.
    public var agentName = ""
    /// The answer of `read_project_config`. `nil`: not there yet.
    public var config: PWProjectConfig?
    /// `allow_project_config` is on its way.
    public var isAllowing = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}
}

public enum ProjectConfigAction: Equatable, Sendable {
    /// "Start anyway": `allow_project_config` with this digest, then
    /// `retry_chat`.
    case allow(digest: String)
    case cancel
}

public enum ProjectConfigID {
    public static let heading = "projectConfig.heading"
    /// The sentence of 5.10 rule 5.
    public static let sentence = "projectConfig.sentence"
    /// "Reading the files…" while there is no config.
    public static let loading = "projectConfig.loading"
    /// One file, by its path: its block, its path, its size and its text.
    public static func file(_ path: String) -> String { "projectConfig.file.\(path)" }
    public static func path(_ path: String) -> String { "projectConfig.path.\(path)" }
    public static func size(_ path: String) -> String { "projectConfig.size.\(path)" }
    public static func text(_ path: String) -> String { "projectConfig.text.\(path)" }
    /// The note of a file whose text is cut, and of an answer that left
    /// files out.
    public static func cutNote(_ path: String) -> String { "projectConfig.cutNote.\(path)" }
    public static let leftOut = "projectConfig.leftOut"
    /// The text of `NoticeActions.tooLargeText` when there is no digest.
    public static let tooLarge = "projectConfig.tooLarge"
    public static let problem = "projectConfig.problem"
    public static let allow = "projectConfig.allow"
    public static let cancel = "projectConfig.cancel"
}

/// The confirmation of "Start anyway": a view of `ProjectConfigSheet.size`,
/// on `surface`, with `Theme.Sheet.padding` around. "Dumb": a click sends
/// an action and changes nothing. Every button is an `NSControl`. The view
/// lays out with no window on the screen. A label of one line is as wide
/// as its `fittingSize`, or it cuts its text with "…".
///
/// **The layout**, from the top:
/// 1. The heading (`ProjectConfigID.heading`): "Start <agentName> anyway?",
///    as the title of a sheet. Then `titleBottom`.
/// 2. The sentence (`ProjectConfigID.sentence`):
///    `NoticeActions.projectConfigSentence(agentName:)` in
///    `Theme.Font.ui(textSize, .medium)`, `text`, the line height
///    `textLineHeight`, on as many lines as it needs. The owner must read
///    it above the files.
/// 3. `gap`, then, with no `config`: "Reading the files…"
///    (`ProjectConfigID.loading`) in `Theme.Font.ui(textSize)`, `mute`.
///    With a `config`: the files, in a scroll view (a vertical scroller of
///    the overlay style) that takes the height that is left, on `raised`
///    with corners of `fieldRadius`. For each file of `config.files`, in
///    order, a block (`ProjectConfigID.file(path)`) with `fieldPaddingX`
///    at each side and `configBlockPaddingY` above and under,
///    and a line of 1 in `line` between two blocks:
///    - one line, `labelHeight` high: the path (`ProjectConfigID.path`) in
///      `Theme.Font.mono(configPathSize)`, `text`, cut in its middle, and
///      at the right the size (`ProjectConfigID.size`):
///      `ByteCountFormatter.string(fromByteCount:countStyle: .file)` of
///      `bytes`, then " · plain" when `plain`, in `Theme.Font.ui(metaSize)`,
///      `mute`;
///    - `rowLineGap`, then the text (`ProjectConfigID.text`, an
///      `NSTextView` that is not editable and can be selected) in
///      `Theme.Font.mono(configTextSize)`, `soft`, the line height
///      `configTextLineHeight`, every line of `text` (no line is left out:
///      the host already cut it at `PROJECT_CONFIG_SHOW_BYTES`), wrapped at
///      the width of the block; an empty text has no text view;
///    - when `cut`: the note (`ProjectConfigID.cutNote(path)`) "The file
///      goes on after this." in `Theme.Font.ui(metaSize)`, `mute`, a line
///      of `labelHeight`.
/// 4. When `config.cut`: `labelGap` under the list, the note
///    (`ProjectConfigID.leftOut`) "Some files are left out: the answer
///    would be too large." in `Theme.Font.ui(metaSize)`, `amber`.
/// 5. When `config.digest` is empty: `gap`, the text
///    (`ProjectConfigID.tooLarge`) `NoticeActions.tooLargeText(agentName:)`
///    in `Theme.Font.ui(textSize)`, `amber`, on as many lines as it needs;
///    and "Start anyway" is not in the view.
/// 6. When `error` is not empty: the problem (`ProjectConfigID.problem`)
///    in `Theme.Font.ui(problemSize)`, `del`, cut with "…", `gap` above
///    the buttons.
/// 7. At the bottom right: "Start anyway" (`ProjectConfigID.allow`), a
///    button that destroys (`del` behind, its title in `bg`): it trusts
///    code. Enabled with a `config` whose digest is not empty, while
///    `isAllowing` is false; it reads "Starting…" while `isAllowing`. It
///    sends `.allow(digest: config.digest)`. `buttonGap` to its left,
///    "Cancel" (`ProjectConfigID.cancel`), which sends `.cancel`.
@MainActor
public final class ProjectConfigSheet: NSView {
    public static let size = NSSize(width: 640, height: 600)

    public var model: ProjectConfigModel {
        get { notBuilt("A41") }
        set { notBuilt("A41") }
    }

    public var onAction: (@MainActor (ProjectConfigAction) -> Void)?

    public init(model: ProjectConfigModel) {
        notBuilt("A41")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ProjectConfigSheet is made in code")
    }
}

// MARK: - A checkpoint that cannot be restored as it is

public struct CheckpointCheckModel: Equatable, Sendable {
    public var problem: CheckpointProblem
    /// The owner pressed "Restore without the check": the sheet asks to
    /// confirm.
    public var isConfirmingNoCheck = false
    /// The restore is on its way.
    public var isWorking = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init(problem: CheckpointProblem) {
        self.problem = problem
    }

    /// The number of the checkpoint.
    public var n: UInt32 {
        switch problem {
        case .checkNeeded(let n, _), .gone(let n), .damaged(let n): n
        }
    }
}

public enum CheckpointCheckAction: Equatable, Sendable {
    /// "Check, then restore": `restore_checkpoint` with `check` `FULL`.
    case checkThenRestore(n: UInt32)
    /// "Restore without the check", the first time: the owner of the view
    /// sets `isConfirmingNoCheck`.
    case askNoCheck
    /// "Restore without the check" of the confirmation:
    /// `restore_checkpoint` with `check` `NONE`.
    case restoreNoCheck(n: UInt32)
    /// "Choose another checkpoint": the list of the checkpoints of the
    /// workspace.
    case chooseAnother
    case cancel
}

public enum CheckpointCheckID {
    public static let heading = "checkpointCheck.heading"
    public static let text = "checkpointCheck.text"
    public static let problem = "checkpointCheck.problem"
    public static let checkThenRestore = "checkpointCheck.checkThenRestore"
    public static let noCheck = "checkpointCheck.noCheck"
    public static let chooseAnother = "checkpointCheck.chooseAnother"
    public static let cancel = "checkpointCheck.cancel"
}

/// The question of a restore that needs the owner: a view of
/// `CheckpointCheckSheet.size`, on `surface`, with `Theme.Sheet.padding`
/// around, "dumb" as `ProjectConfigSheet`.
///
/// From the top: the heading (`CheckpointCheckID.heading`) as the title of
/// a sheet, `titleBottom`, the text (`CheckpointCheckID.text`) in
/// `Theme.Font.ui(textSize)`, `body`, the line height `textLineHeight`, on
/// as many lines as it needs; when `error` is not empty, `gap` and the
/// problem (`CheckpointCheckID.problem`) in `Theme.Font.ui(problemSize)`,
/// `del`, cut with "…". At the bottom right the buttons, from the right,
/// `buttonGap` apart; the first is the main button. By the state:
///
/// | State | Heading | Text | Buttons, from the right |
/// |---|---|---|---|
/// | `.checkNeeded(n, ms)` | "Restore checkpoint <n>?" | `NoticeActions.checkNeededText(n:estimatedMs:)` | "Check, then restore" (`checkThenRestore`, main, `.checkThenRestore(n:)`), "Restore without the check" (`noCheck`, `.askNoCheck`), "Cancel" |
/// | `.gone(n)` | "Checkpoint <n> is gone" | "Checkpoint <n> is gone from the repository. Choose another checkpoint." | "Choose another checkpoint" (`chooseAnother`, main, `.chooseAnother`), "Cancel" |
/// | `.damaged(n)` | "Checkpoint <n> is damaged" | "Checkpoint <n> is damaged in the repository. Choose another checkpoint." | "Choose another checkpoint" (main), "Restore without the check" (`.askNoCheck`), "Cancel" |
/// | any, with `isConfirmingNoCheck` | "Restore without the check?" | `NoticeActions.noCheckConfirmation` | "Restore without the check" (`noCheck`, a button that destroys, `del` behind, `.restoreNoCheck(n:)`), "Cancel" |
///
/// "Cancel" (`CheckpointCheckID.cancel`) sends `.cancel`. While
/// `isWorking`, every button but "Cancel" is not enabled, and the main one
/// reads "Restoring…".
@MainActor
public final class CheckpointCheckSheet: NSView {
    public static let size = Theme.Sheet.checkpointCheckSize

    public var model: CheckpointCheckModel {
        get { notBuilt("A41") }
        set { notBuilt("A41") }
    }

    public var onAction: (@MainActor (CheckpointCheckAction) -> Void)?

    public init(model: CheckpointCheckModel) {
        notBuilt("A41")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("CheckpointCheckSheet is made in code")
    }
}

// MARK: - The line above the login terminal

public enum LoginTerminalBarID {
    /// The text of the bar: a label.
    public static let text = "loginBar.text"
}

/// The line above the terminal of `open_agent_login` (18.5): a view
/// `loginBarHeight` high and as wide as it is given, `surface` behind, a
/// line of 1 in `line` at its bottom edge, and the text
/// (`LoginTerminalBarID.text`) at `loginBarPaddingX` from the left,
/// centered in the height, in `Theme.Font.ui(loginBarSize)`, `soft`, on
/// one line, cut with "…" at its end, with the whole text as its tooltip.
/// The owner (card A42) sets `text` to `NoticeActions.loginLine(agent:status:)`.
@MainActor
public final class LoginTerminalBar: NSView {
    public var text: String {
        get { notBuilt("A41") }
        set { notBuilt("A41") }
    }

    public init(text: String) {
        notBuilt("A41")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("LoginTerminalBar is made in code")
    }
}
