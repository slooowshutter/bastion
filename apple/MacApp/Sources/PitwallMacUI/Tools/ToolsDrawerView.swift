import AppKit
import PitwallKit

// Card A402. The tools panel of a chat: a drawer of design 15
// (`DrawerKind.tools`), from the `ChatTools` of `list_chat_tools`
// (CONTRACTS-4.md 10.4, 11.1, 11.2). The view gives actions; the wiring
// (card A408) sends `set_tool_state` for the workspace of the chat and
// reads the list again. Every color, size and font comes from `Theme`
// (design 15, `design/reference/SHEET.md`). A description is host data:
// plain text on one line, never a link or markdown.

/// The state dot of a server group (11.1): `ok` for `READY`, `warn` for
/// `CONNECTING` and `NEEDS_LOGIN`, `del` for `FAILED`, `faint` for `OFF`.
/// Drawn in `Theme.Color.add`, `amber`, `del` and `faint`.
public enum ToolsDot: Equatable, Sendable {
    case ok
    case warn
    case del
    case faint

    /// The dot of a server state. `UNSPECIFIED` and a state that this build
    /// does not know: `faint`.
    public static func of(_ state: PWMcpServerState) -> ToolsDot {
        notBuilt("A402")
    }
}

/// One row of the drawer, from the top down.
public enum ToolsDrawerRow: Equatable, Sendable {
    /// The head of a group: "Built-in", "Pitwall", or the name of an
    /// outside server. A server group has its dot (from `servers`; `faint`
    /// when the server is not there) and its `server:<name>` entry, whose
    /// switch turns the whole server on or off.
    case group(title: String, dot: ToolsDot?, entry: PWToolEntry?)
    /// A sub-head under "Built-in": the name of an agent MCP server.
    case subHead(String)
    /// The row of one tool.
    case tool(PWToolEntry)
}

/// What the tools drawer shows.
public struct ToolsDrawerModel: Equatable, Sendable {
    public var tools: PWChatTools
    /// The name of the agent of the chat, for the head: "Claude Code".
    public var agentName: String
    /// The outside servers of the host (`ToolsStore.servers`), for the dots
    /// of the server groups.
    public var servers: [PWMcpServer]
    /// The keys of the rows that the owner changed in this drawer since it
    /// opened. Such a row with `next_prompt` says "Counts from the next
    /// prompt." under its description.
    public var changedKeys: Set<String> = []

    public init(tools: PWChatTools, agentName: String, servers: [PWMcpServer] = []) {
        self.tools = tools
        self.agentName = agentName
        self.servers = servers
    }

    /// The small text of the head of the drawer: `agentName`.
    public var meta: String { agentName }

    /// The rows in the order of 11.1, each entry of `tools.tools` once:
    /// 1. `.group("Built-in")`, then the `BUILT_IN` entries in their order,
    ///    then for each agent MCP server (by its order in the list) a
    ///    `.subHead(<server>)` and its `AGENT_MCP` entries. Left out with
    ///    no such entry. With `builtin_known` false, the group still shows,
    ///    and a tool row is not needed.
    /// 2. `.group("Pitwall")` and the `ENGINE` entries.
    /// 3. For each outside server, in the order of its first entry:
    ///    `.group(<server>, dot, entry: its "server:<name>" entry)`, then
    ///    its `OUTSIDE` entries whose key starts with `hub:`.
    public var rows: [ToolsDrawerRow] {
        notBuilt("A402")
    }
}

/// What the owner did in the tools drawer. Every change is for the
/// workspace of the chat (11.2, W11); the wiring sends `set_tool_state`
/// with the workspace of the chat.
public enum ToolsDrawerAction: Equatable, Sendable {
    /// A switch (`.on` or `.off`), the menu "Ask each time" (`.on`) /
    /// "Always" (`.always`), or "Use the setting of the organization"
    /// (`.inherit`).
    case set(key: String, state: PWToolState)
}

public enum ToolsDrawerID {
    /// The row of an entry, its switch, its lock mark, its menu, its
    /// description, its `why` and its "next prompt" line, by the key.
    public static func row(_ key: String) -> String { "tools.row.\(key)" }
    public static func toggle(_ key: String) -> String { "tools.toggle.\(key)" }
    public static func lock(_ key: String) -> String { "tools.lock.\(key)" }
    public static func menu(_ key: String) -> String { "tools.menu.\(key)" }
    public static func description(_ key: String) -> String { "tools.description.\(key)" }
    public static func why(_ key: String) -> String { "tools.why.\(key)" }
    public static func nextPrompt(_ key: String) -> String { "tools.nextPrompt.\(key)" }
    /// The head of a group, and its dot, by its title.
    public static func group(_ title: String) -> String { "tools.group.\(title)" }
    public static func dot(_ title: String) -> String { "tools.dot.\(title)" }
    public static func subHead(_ server: String) -> String { "tools.subHead.\(server)" }
    /// "The agent did not report its tools yet." with `builtin_known` false.
    public static let notReported = "tools.notReported"
    /// "Some tools are not shown: the list is too long." with `cut` true.
    public static let cut = "tools.cut"

    /// The `representedObject` of the items of a menu.
    public static let askEachTime = "ask"
    public static let always = "always"
    public static let inherit = "inherit"
}

/// The body of the tools drawer: a scroll view with one view for each of
/// `model.rows`, in order.
///
/// The view is "dumb": a click sends an action through `onAction` and
/// changes nothing; the owner gives a new model. It lays out with no window.
///
/// - **A group head** (`ToolsDrawerID.group(title)`): the title in the
///   style of a drawer section head; a server group has the dot
///   (`ToolsDrawerID.dot(title)`) before its title and, at the right, the
///   switch of its `server:` entry (`ToolsDrawerID.toggle(key)`).
/// - **A sub-head** (`ToolsDrawerID.subHead(server)`): the server name, `mute`.
/// - **A tool row** (`ToolsDrawerID.row(key)`): the `name` in `body`; under
///   it the `description` on one line in `soft`, cut with "…"
///   (`ToolsDrawerID.description(key)`), left out when empty; at the right:
///   - `locked`: a lock mark (`ToolsDrawerID.lock(key)`) and no switch;
///   - an empty `key` (a tool left out of the hub, CONTRACTS-4.md 10.4 rule
///     3; it is `locked` too): no switch and no menu, only its `why`;
///   - else a switch (`ToolsDrawerID.toggle(key)`, an `NSSwitch`), on for
///     `ON` and `ALWAYS`; a click sends `.set(key, .off)` or `.set(key, .on)`;
///   - a row that asks (`asks`) or is `ALWAYS`: a small pop-up
///     (`ToolsDrawerID.menu(key)`) with "Ask each time" (`.on`) and
///     "Always" (`.always`), the item of the state selected;
///   - a row whose `scope` is `WORKSPACE`: the same pop-up (or one with
///     only this item) also has "Use the setting of the organization"
///     (`.inherit`). No other row has that item.
///
///   Each menu item has its own `target` and `action` and its
///   `representedObject` (`ToolsDrawerID.askEachTime`, `always`,
///   `inherit`), so `performActionForItem(at:)` picks it as a click does.
///   A row with `offered` false is drawn in `mute` and shows its `why`
///   (`ToolsDrawerID.why(key)`) under the description. A row whose key is
///   in `changedKeys` and that has `next_prompt` shows "Counts from the
///   next prompt." (`ToolsDrawerID.nextPrompt(key)`).
/// - With `builtin_known` false, under "Built-in":
///   `ToolsDrawerID.notReported`. With `cut` true, at the end:
///   `ToolsDrawerID.cut`.
public final class ToolsDrawerView: NSView {
    /// What the view shows. A new value never sends an action, and keeps
    /// the scroll place.
    public var model: ToolsDrawerModel {
        get { notBuilt("A402") }
        set { notBuilt("A402") }
    }

    public var onAction: (@MainActor (ToolsDrawerAction) -> Void)?

    public init(model: ToolsDrawerModel) {
        notBuilt("A402")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ToolsDrawerView is made in code")
    }
}
