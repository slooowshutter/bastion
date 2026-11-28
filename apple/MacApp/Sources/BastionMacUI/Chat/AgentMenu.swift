import AppKit
import OSLog
import BastionKit

// Card A37. The menu of "+" with one line for each agent and what blocks
// it, and the agent chip of a chat in the composer. The lines are
// `AgentChoices` (BastionKit). The arrow that opens the menu is a part of
// `ChatTabsView` ("The agent menu"), the chip a part of `ComposerView`
// ("The agent chip"). Every size, font and color is in `Theme.Chat` and
// `Theme.Color`. CONTRACTS-5.md 18.1.

private let agentMenuLogger = Logger(subsystem: "bastion", category: "agent-menu")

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
        let menu = AgentNSMenu(receiver: AgentMenuReceiver(onAction: onAction))
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        fill(menu, lines: lines)
        return menu
    }

    /// Replaces every item of a menu that `make` gave by the items of
    /// `lines`, with the same `onAction`.
    public static func update(_ menu: NSMenu, lines: [AgentMenuLine]) {
        guard let menu = menu as? AgentNSMenu else {
            agentMenuLogger.error("AgentMenu.update got a menu that AgentMenu.make did not make")
            return
        }
        fill(menu, lines: lines)
    }

    private static func fill(_ menu: AgentNSMenu, lines: [AgentMenuLine]) {
        let receiver = menu.receiver
        receiver.actions = [:]
        menu.removeAllItems()

        func pickable(_ title: String, id: String, action: AgentMenuAction) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(AgentMenuReceiver.pick(_:)), keyEquivalent: "")
            item.target = receiver
            item.representedObject = id
            receiver.actions[id] = action
            return item
        }

        for line in lines {
            let row = pickable(line.name, id: AgentMenuID.line(line.id), action: .newChat(agentID: line.id))
            row.isEnabled = !line.isBlocked
            menu.addItem(row)

            if !line.note.isEmpty {
                let note = NSMenuItem(title: line.note, action: nil, keyEquivalent: "")
                note.representedObject = AgentMenuID.note(line.id)
                note.isEnabled = false
                note.indentationLevel = 1
                note.attributedTitle = NSAttributedString(
                    string: line.note,
                    attributes: [
                        .font: Theme.Font.ui(Theme.Chat.agentNoteSize),
                        .foregroundColor: line.isBlocked ? Theme.Color.amber : Theme.Color.mute,
                    ])
                menu.addItem(note)
            }

            for (index, button) in line.buttons.enumerated() {
                let item = pickable(button.title, id: AgentMenuID.button(line.id, index), action: .line(agentID: line.id, button.action))
                item.indentationLevel = 1
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        menu.addItem(pickable("Manage agents…", id: AgentMenuID.manage, action: .manageAgents))
    }
}

/// Receives the picks. `NSMenuItem.target` is weak, so the menu holds it.
@MainActor
private final class AgentMenuReceiver: NSObject {
    let onAction: @MainActor (AgentMenuAction) -> Void
    /// The action of each pickable item, by its `representedObject`.
    var actions: [String: AgentMenuAction] = [:]

    init(onAction: @escaping @MainActor (AgentMenuAction) -> Void) {
        self.onAction = onAction
    }

    @objc func pick(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let action = actions[id] else { return }
        onAction(action)
    }
}

/// The menu that `AgentMenu.make` gives: it owns its receiver.
@MainActor
private final class AgentNSMenu: NSMenu {
    let receiver: AgentMenuReceiver

    init(receiver: AgentMenuReceiver) {
        self.receiver = receiver
        super.init(title: "")
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("AgentNSMenu is made in code")
    }
}
