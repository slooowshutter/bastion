import AppKit
import PitwallKit

// Card A37. The menu of "+" with one line for each agent and what blocks
// it, and the agent chip of a chat in the composer. The lines are
// `AgentChoices` (PitwallKit). The arrow that opens the menu is a part of
// `ChatTabsView` ("The agent menu"), the chip a part of `ComposerView`
// ("The agent chip"). Every size, font and color is in `Theme.Chat` and
// `Theme.Color`. CONTRACTS-5.md 18.1.

/// What the owner did in the menu of "+".
public enum AgentMenuAction: Equatable, Sendable {
    /// A click on the line of an agent that is not blocked: a new chat of
    /// that agent (`create_chat` with `agent`). The owner remembers the
    /// agent for the workspace.
    case newChat(agentID: String)
    /// A button under the line of an agent.
    case line(agentID: String, AgentLineAction)
    /// "Manage agents…": the agents sheet (card A40).
    case manageAgents
}

/// The `representedObject` of each item of the menu: a `String`, so a test
/// finds an item and picks it with `menu.performActionForItem(at:)`.
public enum AgentMenuID {
    /// The line of an agent (its `agent_id`).
    public static func line(_ agentID: String) -> String { "agentMenu.line.\(agentID)" }
    /// The note under that line.
    public static func note(_ agentID: String) -> String { "agentMenu.note.\(agentID)" }
    /// The button at `index` of `AgentMenuLine.buttons`.
    public static func button(_ agentID: String, _ index: Int) -> String { "agentMenu.button.\(agentID).\(index)" }
    /// "Manage agents…".
    public static let manage = "agentMenu.manage"
}

/// The menu of "+".
///
/// **The items**, in this order, for each line of `lines`:
/// 1. The line: its title is `line.name`, its `representedObject`
///    `AgentMenuID.line(id)`. It is enabled when `isBlocked` is false. A
///    pick sends `.newChat(agentID: id)`.
/// 2. When `note` is not empty: an item that is not enabled, with the
///    `representedObject` `AgentMenuID.note(id)`, the indentation level 1,
///    and as its `attributedTitle` the note in `Theme.Font.ui(agentNoteSize)`,
///    in `amber` when the line `isBlocked`, else in `mute`.
/// 3. One item for each button, in order: its title is the button's
///    title, its `representedObject` `AgentMenuID.button(id, index)`, the
///    indentation level 1, enabled. A pick sends `.line(agentID: id,
///    button.action)`.
///
/// Then a separator, and the last item "Manage agents…" (with U+2026),
/// `representedObject` `AgentMenuID.manage`, which sends `.manageAgents`.
/// No other item. Each item that can be picked has its own `target` and
/// `action`. The menu has the dark look (`NSAppearance(named: .darkAqua)`).
///
/// The menu is "dumb": a pick sends an action and changes nothing. Its
/// owner (card A42) asks `check_agent` for each agent when the menu opens
/// and calls `update` with the new lines as the answers come: the menu
/// changes while it is open.
@MainActor
public enum AgentMenu {
    /// A new menu with the items of `lines`. The menu keeps alive what it
    /// needs to call `onAction` for as long as the menu lives.
    public static func make(lines: [AgentMenuLine], onAction: @escaping @MainActor (AgentMenuAction) -> Void) -> NSMenu {
        notBuilt("A37")
    }

    /// Replaces every item of a menu that `make` gave by the items of
    /// `lines`, with the same `onAction`.
    public static func update(_ menu: NSMenu, lines: [AgentMenuLine]) {
        notBuilt("A37")
    }
}
