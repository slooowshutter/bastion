import AppKit
import PitwallKit

// Card A40. The agents sheet: the registry of a host with the status of
// each entry, and the form that adds or edits one. The rows and the checks
// are `AgentRegistry` and `AgentDraft` (PitwallKit). Every size, font and
// color is in `Theme.Sheet` and `Theme.Color`; the sheets follow the sheets
// of part 6 (`ArchiveSheet`). CONTRACTS-5.md 18.4.

// MARK: - The list

/// What the agents sheet shows. Its owner (card A42) makes it from the
/// registry, the answers of `check_agent` and the chats of the host.
public struct AgentsSheetModel: Equatable, Sendable {
    public var hostName = ""
    /// `AgentRegistry.rows`.
    public var rows: [AgentRow] = []
    /// Why the host refused the last command of the sheet. Empty: it did not.
    public var error = ""

    public init() {}
}

/// What the owner did in the agents sheet.
public enum AgentsSheetAction: Equatable, Sendable {
    /// "Add an agent": the owner of the view shows `AgentEditSheet` with
    /// an empty `AgentDraft`.
    case add
    /// "Edit" of a row: `AgentEditSheet` with `AgentDraft(agent:)`.
    case edit(agentID: String)
    /// "Remove" of a row: `remove_agent`.
    case remove(agentID: String)
    /// A button of 18.1 under a blocked status.
    case line(agentID: String, AgentLineAction)
    case done
}

public enum AgentsSheetID {
    public static let heading = "agents.heading"
    public static let text = "agents.text"
    /// The row of an entry and its parts, by the `agent_id`.
    public static func row(_ id: String) -> String { "agents.row.\(id)" }
    public static func name(_ id: String) -> String { "agents.name.\(id)" }
    public static func kind(_ id: String) -> String { "agents.kind.\(id)" }
    public static func command(_ id: String) -> String { "agents.command.\(id)" }
    public static func status(_ id: String) -> String { "agents.status.\(id)" }
    /// The label "Built in" of a built-in row.
    public static func builtIn(_ id: String) -> String { "agents.builtIn.\(id)" }
    public static func edit(_ id: String) -> String { "agents.edit.\(id)" }
    public static func remove(_ id: String) -> String { "agents.remove.\(id)" }
    /// The button at `index` of `AgentRow.buttons`.
    public static func button(_ id: String, _ index: Int) -> String { "agents.button.\(id).\(index)" }
    public static let problem = "agents.problem"
    public static let add = "agents.add"
    public static let done = "agents.done"
}

/// The agents sheet: a view of `AgentsSheet.size`, on `surface`, with
/// `Theme.Sheet.padding` around.
///
/// The view is "dumb": a click sends an action through `onAction` and
/// changes nothing. Every button is an `NSControl`. The view lays out with
/// no window on the screen, in `layout()`, from `bounds`. A label of one
/// line is as wide as its `fittingSize`, or it cuts its text with "…".
/// A sheet button has the look of `Theme.Sheet` ("A button": `raised`,
/// the main one `text` behind and its title in `bg`, one that destroys
/// `del` behind and its title in `bg`).
///
/// **The layout**, from the top:
/// 1. The heading (`AgentsSheetID.heading`): "Agents", as the title of a
///    sheet (`titleSize`, semibold, `text`, a line of `titleHeight`). Then
///    `titleBottom`.
/// 2. The text (`AgentsSheetID.text`): "The agents that a chat on
///    <hostName> can run. Three are built in." in `Theme.Font.ui(textSize)`,
///    `body`, the line height `textLineHeight`, on as many lines as it needs.
/// 3. `gap`, then the list, which takes the height that is left above the
///    problem line and the buttons: a scroll view (a vertical scroller of
///    the overlay style) on `raised` with corners of `fieldRadius`, one row
///    for each entry of `rows`, in order, and a line of 1 in `line` between
///    two rows. A row (`AgentsSheetID.row(id)`) has `fieldPaddingX` at
///    each side and `agentRowPaddingY` above and under its lines; its
///    lines are `agentLineHeight` high and `rowLineGap` apart:
///    - The name (`AgentsSheetID.name(id)`) in `Theme.Font.ui(textSize,
///      .semibold)`, `text`, and on the same line, `agentRowGap` after it,
///      the kind (`AgentsSheetID.kind(id)`, `kindText`) in
///      `Theme.Font.ui(metaSize)`, `mute`.
///    - The command (`AgentsSheetID.command(id)`, `commandText`) in
///      `Theme.Font.mono(agentCommandSize)`, `soft`, cut in its middle.
///    - The status (`AgentsSheetID.status(id)`, `statusText`) in
///      `Theme.Font.ui(metaSize)`, `amber` when `statusIsProblem`, else
///      `mute`.
///    - When `buttons` is not empty, one more line under them,
///      `agentRowButtonHeight` high: one small button for each
///      (`AgentsSheetID.button(id, index)`, its title, `buttonGap` apart,
///      the look of a sheet button at that height, in
///      `Theme.Font.ui(metaSize, .medium)`). A click sends `.line(agentID:
///      id, button.action)`.
///
///    So a row is 2 times `agentRowPaddingY` + 3 times `agentLineHeight` +
///    2 times `rowLineGap` high, + `rowLineGap` + `agentRowButtonHeight`
///    with buttons. At its right, centered in the height of its first
///    three lines: for a built-in entry the label "Built in"
///    (`AgentsSheetID.builtIn(id)`, `Theme.Font.ui(metaSize)`, `mute`);
///    else "Remove" (`AgentsSheetID.remove(id)`, a sheet button with the
///    title `removeTitle`; it destroys, `del` behind, when `canRemove`; it
///    is not enabled, in the look of a button that is off, when not) and,
///    `buttonGap` to its left, "Edit" (`AgentsSheetID.edit(id)`). They send
///    `.remove(agentID:)` and `.edit(agentID:)`. The lines of the row end
///    `gap` before them. The list never has no row (three are built in).
/// 4. When `error` is not empty, `gap` under the list, the problem
///    (`AgentsSheetID.problem`) in `Theme.Font.ui(problemSize)`, `del`,
///    cut with "…".
/// 5. At the bottom: "Add an agent" (`AgentsSheetID.add`) at the left, a
///    sheet button, which sends `.add`; "Done" (`AgentsSheetID.done`) at the
///    right, the main button, which sends `.done`.
@MainActor
public final class AgentsSheet: NSView {
    public static let size = NSSize(width: 640, height: 560)

    public var model: AgentsSheetModel {
        get { notBuilt("A40") }
        set { notBuilt("A40") }
    }

    public var onAction: (@MainActor (AgentsSheetAction) -> Void)?

    public init(model: AgentsSheetModel) {
        notBuilt("A40")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("AgentsSheet is made in code")
    }
}

// MARK: - The form

/// What the form of an entry shows. Its owner (card A42) keeps the draft.
public struct AgentEditModel: Equatable, Sendable {
    public var draft = AgentDraft()
    /// `upsert_agent` is on its way.
    public var isSaving = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}

    /// A new entry: `draft.agentID` is empty.
    public var isNew: Bool { draft.agentID.isEmpty }
}

public enum AgentEditAction: Equatable, Sendable {
    /// A field changed by the hand of the owner: the whole new draft. The
    /// owner of the view sets a new model with it.
    case changed(AgentDraft)
    /// "Save": `upsert_agent` with `draft.agent(existing:)`.
    case save(AgentDraft)
    /// "Log in…" under the provider: `open_agent_login` of the entry
    /// (18.5). Only for an entry that exists.
    case logIn
    case cancel
}

public enum AgentEditID {
    public static let heading = "agentEdit.heading"
    /// The fields: `NSTextField`s that can be edited, and an `NSTextView`
    /// for the variables.
    public static let name = "agentEdit.name"
    /// The kind: an `NSPopUpButton` for a new entry, a label else.
    public static let kind = "agentEdit.kind"
    public static let command = "agentEdit.command"
    public static let variables = "agentEdit.variables"
    public static let provider = "agentEdit.provider"
    public static let models = "agentEdit.models"
    /// The texts under the fields: labels.
    public static let commandNote = "agentEdit.commandNote"
    public static let variablesNote = "agentEdit.variablesNote"
    public static let providerNote = "agentEdit.providerNote"
    public static let logIn = "agentEdit.logIn"
    /// The first entry of `draft.problems`, or `error`: a label.
    public static let problem = "agentEdit.problem"
    public static let save = "agentEdit.save"
    public static let cancel = "agentEdit.cancel"
}

/// The form of an entry: a view of `AgentEditSheet.size`, on `surface`,
/// with `Theme.Sheet.padding` around. "Dumb" as `AgentsSheet`, except for
/// the text that the owner types: each change of a field, and each pick
/// of the kind, sends `.changed(draft)` with the whole new draft as the
/// fields show it now (the draft of the model with the text of every
/// field and the kind of the menu), and a new `model` puts its
/// draft into a field only when it differs from the text of that field
/// (so typing is never undone). A new model never sends an action.
///
/// **The layout**, from the top, each field `Theme.Sheet.fieldHeight`
/// high (`raised`, corners of `fieldRadius`, `fieldPaddingX` at each side
/// of its text, the text in `Theme.Font.ui(textSize)`, `text`), with its
/// label above it (13 in `soft`, a line of `labelHeight`, `labelGap`
/// above the field) and `gap` between two parts:
/// 1. The heading (`AgentEditID.heading`): "Add an agent" for a new entry,
///    "Edit <name of the entry as the host has it>" else (the name of the
///    draft at the time the sheet opened is fine: the owner passes the
///    draft of the entry), as the title of a sheet.
/// 2. "Name": the field `AgentEditID.name` (`draft.name`).
/// 3. "Kind": for a new entry an `NSPopUpButton` (`AgentEditID.kind`) of
///    `rowMenuWidth` in the dark look with two items, "ACP" and "Codex",
///    whose `representedObject`s are "acp" and "codex", each with its own
///    `target` and `action`; a pick sends `.changed` with that kind. For an
///    entry that exists a label (`AgentEditID.kind`) with
///    `AgentRegistry.kindText` of the draft's kind and flavor, in
///    `Theme.Font.ui(textSize)`, `body`.
/// 4. "Command": the field `AgentEditID.command` (`draft.command`) in
///    `Theme.Font.mono(agentCommandSize)`; under it, `labelGap` apart, the
///    note (`AgentEditID.commandNote`): "The program and its first
///    arguments, split by spaces. The host finds the program in its
///    PATH." in `Theme.Font.ui(metaSize)`, `mute`, on as many lines as it
///    needs.
/// 5. "Variables": a text view that can be edited (`AgentEditID.variables`,
///    `draft.variables`) in a box `agentVariablesLines` times
///    `textLineHeight` + 2 times `agentVariablesPaddingY` high, on `raised`
///    with corners of `fieldRadius` and `fieldPaddingX` at its sides, in
///    `Theme.Font.mono(agentCommandSize)`, `text`, rich text off, scrolling
///    up and down. Under it the note (`AgentEditID.variablesNote`): "One
///    variable on each line: NAME=value. Never put a key or a password
///    here. A variable is stored as it is." in `Theme.Font.ui(metaSize)`,
///    `amber`.
/// 6. With `draft.canHaveProvider`: "Model provider" with the field
///    `AgentEditID.provider` (`draft.provider`, placeholder "The ID in the
///    agent's own config, for example local"), then "Models" with the field
///    `AgentEditID.models` (`draft.models`, placeholder "Model names,
///    split by commas. The first is the default."), then the note
///    (`AgentEditID.providerNote`): "The address and the key of a provider
///    live in the agent's own setup. Pitwall stores neither." in
///    `Theme.Font.ui(metaSize)`, `mute`, and `labelGap` under it "Log in…"
///    (`AgentEditID.logIn`), a sheet button, shown only for an entry that
///    exists (`isNew` false); it sends `.logIn`. Without
///    `canHaveProvider` none of these is in the view.
/// 7. The problem (`AgentEditID.problem`): `error` when it is not empty,
///    else the first of `draft.problems` when there is one, in
///    `Theme.Font.ui(problemSize)`, `del`, on up to two lines. Hidden when
///    both are empty.
/// 8. At the bottom right: "Save" (`AgentEditID.save`), the main button,
///    enabled when `draft.problems` is empty and `isSaving` is false,
///    reading "Saving…" while `isSaving`; it sends `.save(draft)`. And,
///    `buttonGap` to its left, "Cancel" (`AgentEditID.cancel`), which
///    sends `.cancel`.
///
/// When the parts are higher than the sheet, the parts 2 to 7 scroll
/// inside it and the buttons stay at the bottom.
@MainActor
public final class AgentEditSheet: NSView {
    public static let size = NSSize(width: 560, height: 640)

    public var model: AgentEditModel {
        get { notBuilt("A40") }
        set { notBuilt("A40") }
    }

    public var onAction: (@MainActor (AgentEditAction) -> Void)?

    public init(model: AgentEditModel) {
        notBuilt("A40")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("AgentEditSheet is made in code")
    }
}
