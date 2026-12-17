import AppKit
import BastionKit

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
    public static func of(_ state: BNMcpServerState) -> ToolsDot {
        switch state {
        case .ready: .ok
        case .connecting, .needsLogin: .warn
        case .failed: .del
        default: .faint
        }
    }
}

/// One row of the drawer, from the top down.
public enum ToolsDrawerRow: Equatable, Sendable {
    /// The head of a group: "Built-in", "Bastion", or the name of an
    /// outside server. A server group has its dot (from `servers`; `faint`
    /// when the server is not there) and its `server:<name>` entry, whose
    /// switch turns the whole server on or off.
    case group(title: String, dot: ToolsDot?, entry: BNToolEntry?)
    /// A sub-head under "Built-in": the name of an agent MCP server.
    case subHead(String)
    /// The row of one tool.
    case tool(BNToolEntry)
}

/// What the tools drawer shows.
public struct ToolsDrawerModel: Equatable, Sendable {
    public var tools: BNChatTools
    /// The name of the agent of the chat, for the head: "Claude Code".
    public var agentName: String
    /// The outside servers of the host (`ToolsStore.servers`), for the dots
    /// of the server groups.
    public var servers: [BNMcpServer]
    /// The keys of the rows that the owner changed in this drawer since it
    /// opened. Such a row with `next_prompt` says "Counts from the next
    /// prompt." under its description.
    public var changedKeys: Set<String> = []
    /// Two verified replies can have identical labels and different owners.
    var readingID: UUID?
    /// The keys whose state at the scope of this drawer is not known: in the
    /// "Tools" tab of an organization, a row that the workspace of the chat
    /// read set (11.2). Such a row shows no state, and says why.
    public var unknownKeys: Set<String> = []

    public init(tools: BNChatTools, agentName: String, servers: [BNMcpServer] = []) {
        self.tools = tools
        self.agentName = agentName
        self.servers = servers
    }

    /// The small text of the head of the drawer: `agentName`.
    public var meta: String { agentName }

    /// A workspace action needs one unambiguous, visible control on this list.
    func permits(_ action: ToolsDrawerAction) -> Bool {
        guard case .set(let key, let state) = action, !key.isEmpty else { return false }
        let matches = tools.tools.filter { $0.key == key }
        guard matches.count == 1, let entry = matches.first, entry.key.utf8.elementsEqual(key.utf8),
              !entry.locked, !unknownKeys.contains(key),
              entry.state == .on || entry.state == .off || entry.state == .always,
              entry.scope == .default || entry.scope == .organization || entry.scope == .workspace,
              rows.contains(where: { row in
                  switch row {
                  case .group(_, _, let group): group == entry
                  case .tool(let tool): tool == entry
                  case .subHead: false
                  }
              }) else { return false }
        switch state {
        case .on, .off: return true
        case .inherit: return entry.scope == .workspace
        case .always:
            return entry.asks && (entry.origin == .engine && key == "hub:run_agent"
                || entry.origin == .outside && key.hasPrefix("hub:"))
        default: return false
        }
    }

    /// Only a verified drawer reply has a reading ID. The organization tab
    /// shares these rows but has no live chat to attach a login warning to.
    fileprivate func server(named name: String) -> BNMcpServer? {
        guard readingID != nil else { return servers.first { $0.name == name } }
        guard !tools.chatID.isEmpty, McpServerForm.isServerName(name), !unknownKeys.contains("server:\(name)") else { return nil }
        let matches = servers.filter { $0.name == name }
        guard matches.count == 1, let server = matches.first, server.name.utf8.elementsEqual(name.utf8),
              BastionID.isValid(server.serverID), servers.filter({ $0.serverID == server.serverID }).count == 1,
              server.enabled == (server.state != .off),
              server.state != .needsLogin || (server.transport == .http && server.auth == .oauth) else { return nil }
        return server
    }

    /// The rows in the order of 11.1, each entry of `tools.tools` once:
    /// 1. `.group("Built-in")`, then the `BUILT_IN` entries in their order,
    ///    then for each agent MCP server (by its order in the list) a
    ///    `.subHead(<server>)` and its `AGENT_MCP` entries. Left out with
    ///    no such entry. With `builtin_known` false, the group still shows,
    ///    and a tool row is not needed.
    /// 2. `.group("Bastion")` and the `ENGINE` entries.
    /// 3. For each outside server, in the order of its first entry:
    ///    `.group(<server>, dot, entry: its "server:<name>" entry)`, then
    ///    its `OUTSIDE` entries whose key starts with `hub:`.
    public var rows: [ToolsDrawerRow] {
        let all = tools.tools
        var out: [ToolsDrawerRow] = [.group(title: "Built-in", dot: nil, entry: nil)]
        out += all.filter { $0.origin == .builtIn }.map(ToolsDrawerRow.tool)
        var agentServers: [String] = []
        for entry in all where entry.origin == .agentMcp && !agentServers.contains(entry.server) {
            agentServers.append(entry.server)
        }
        for server in agentServers {
            out.append(.subHead(server))
            out += all.filter { $0.origin == .agentMcp && $0.server == server }.map(ToolsDrawerRow.tool)
        }
        out.append(.group(title: "Bastion", dot: nil, entry: nil))
        out += all.filter { $0.origin == .engine }.map(ToolsDrawerRow.tool)
        var outside: [String] = []
        for entry in all where entry.origin == .outside && !outside.contains(entry.server) {
            outside.append(entry.server)
        }
        for server in outside {
            let dot = self.server(named: server).map { ToolsDot.of($0.state) } ?? .faint
            let head = all.first { $0.origin == .outside && $0.server == server && $0.key == "server:\(server)" }
            out.append(.group(title: server, dot: dot, entry: head))
            // A tool left out of the hub has an empty key (10.4 rule 2): it
            // is still a row, with its `why`.
            out += all.filter { $0.origin == .outside && $0.server == server && ($0.key.hasPrefix("hub:") || $0.key.isEmpty) }
                .map(ToolsDrawerRow.tool)
        }
        return out
    }
}

/// What the owner did in the tools drawer. Every change is for the
/// workspace of the chat (11.2, W11); the wiring sends `set_tool_state`
/// with the workspace of the chat.
public enum ToolsDrawerAction: Equatable, Sendable {
    /// A switch (`.on` or `.off`), the menu "Ask each time" (`.on`) /
    /// "Always" (`.always`), or "Use the setting of the organization"
    /// (`.inherit`).
    case set(key: String, state: BNToolState)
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
    /// The menu of a row in `unknownKeys`, which stands for its switch, and
    /// the line under it that says why the row shows no state.
    public static func choose(_ key: String) -> String { "tools.choose.\(key)" }
    public static func unknown(_ key: String) -> String { "tools.unknown.\(key)" }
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
    public static let on = "on"
    public static let off = "off"

    /// The line of a row in `unknownKeys`.
    public static let unknownText = "Set for one workspace. Open the tab from a chat of another workspace to see the organization's."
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
///   - `locked`: a lock mark (`ToolsDrawerID.lock(key)`), no switch and no menu;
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
///   - a row whose key is in `unknownKeys` (not `locked`): no switch and no
///     state, but a pull-down (`ToolsDrawerID.choose(key)`) with "Ask each
///     time" (`.on`) and "Always" (`.always`) for a row that asks, else "On"
///     (`.on`), then "Off" (`.off`); and the line `ToolsDrawerID.unknownText`
///     (`ToolsDrawerID.unknown(key)`) under the description, or as the
///     tooltip of the pull-down of a group head.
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
@MainActor
public final class ToolsDrawerView: NSView {
    private(set) var revision = UUID()
    private var storedModel: ToolsDrawerModel
    private let scroll = NSScrollView()
    private let content = FlippedView()
    private var items: [ToolsItem] = []

    /// What the view shows. A new value never sends an action, and keeps
    /// the scroll place.
    public var model: ToolsDrawerModel {
        get { storedModel }
        set {
            guard newValue != storedModel else { return }
            storedModel = newValue
            let top = scroll.contentView.bounds.origin.y
            rebuild()
            layoutSubtreeIfNeeded()
            let most = max(0, content.frame.height - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(top, most)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    public var onAction: (@MainActor (ToolsDrawerAction) -> Void)?

    public init(model: ToolsDrawerModel) {
        storedModel = model
        super.init(frame: .zero)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = content
        addSubview(scroll)
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ToolsDrawerView is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func layout() {
        super.layout()
        scroll.frame = bounds
        let width = bounds.width
        var y: CGFloat = 0
        for item in items {
            let height = item.rowHeight
            item.frame = NSRect(x: 0, y: y, width: width, height: height)
            item.needsLayout = true
            y += height
        }
        y += Theme.Review.bodyPaddingBottom
        content.frame = NSRect(x: 0, y: 0, width: width, height: max(y, bounds.height))
    }

    private func rebuild() {
        revision = UUID()
        for item in items { item.removeFromSuperview() }
        let send: @MainActor (ToolsDrawerAction) -> Void = { [weak self, revision] action in
            guard let self, revision == self.revision else { return }
            self.onAction?(action)
        }
        var built: [ToolsItem] = []
        for row in storedModel.rows {
            switch row {
            case .group(let title, let dot, let entry):
                let unknown = entry.map { storedModel.unknownKeys.contains($0.key) } ?? false
                let report = storedModel.readingID == nil || dot == nil ? nil : storedModel.server(named: title)
                built.append(ToolsGroupView(
                    title: title, dot: dot, report: report, entry: entry, unknown: unknown, first: built.isEmpty, send: send))
                if title == "Built-in", !storedModel.tools.builtinKnown {
                    built.append(ToolsLabelView(text: "The agent did not report its tools yet.", id: ToolsDrawerID.notReported))
                }
            case .subHead(let server):
                built.append(ToolsLabelView(text: server, id: ToolsDrawerID.subHead(server)))
            case .tool(let entry):
                built.append(
                    ToolRowView(
                        entry: entry, changed: storedModel.changedKeys.contains(entry.key), unknown: storedModel.unknownKeys.contains(entry.key),
                        send: send))
            }
        }
        if storedModel.tools.cut {
            built.append(ToolsLabelView(text: "Some tools are not shown: the list is too long.", id: ToolsDrawerID.cut))
        }
        items = built
        for item in built { content.addSubview(item) }
        needsLayout = true
    }
}

// MARK: - Items

/// One view of the list, laid out by the drawer: it knows its own height.
@MainActor
private class ToolsItem: FlippedView {
    var rowHeight: CGFloat { Theme.Review.toolRowHeight }
}

/// The left and the right padding of every row: the left of a drawer title.
private let toolsInset = Theme.Metric.drawerTitleLeft

/// A line of small text: a sub-head or a note.
@MainActor
private final class ToolsLabelView: ToolsItem {
    private let label: NSTextField

    init(text: String, id: String) {
        label = shellLabel(text, font: Theme.Font.ui(Theme.Review.metaSize), color: Theme.Color.mute)
        super.init(frame: .zero)
        label.identifier = NSUserInterfaceItemIdentifier(id)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("made in code") }

    override var rowHeight: CGFloat { Theme.Review.noteHeight }

    override func layout() {
        super.layout()
        let size = fittedSize(label)
        label.frame = NSRect(x: toolsInset, y: (bounds.height - size.height) / 2, width: max(0, bounds.width - 2 * toolsInset), height: size.height)
    }
}

/// The head of a group.
@MainActor
private final class ToolsGroupView: ToolsItem {
    private let titleLabel: NSTextField
    private let loginLabel: NSTextField?
    private let dotView: NSView?
    private let controls: ToolsControls?
    private let topGap: CGFloat

    init(
        title: String, dot: ToolsDot?, report: BNMcpServer?, entry: BNToolEntry?, unknown: Bool,
        first: Bool, send: @escaping @MainActor (ToolsDrawerAction) -> Void
    ) {
        titleLabel = shellLabel(title, font: Theme.Font.ui(Theme.Metric.headerMetaSize, .semibold), color: Theme.Color.soft)
        let state = report.flatMap { McpServersModel.stateText(for: $0) }
        if report?.state == .needsLogin, let state {
            loginLabel = shellLabel(state, font: Theme.Font.ui(Theme.Review.metaSize), color: Theme.Color.soft)
        } else {
            loginLabel = nil
        }
        topGap = first ? 0 : Theme.Review.treeGap
        if let dot {
            let view = FlippedView()
            view.wantsLayer = true
            view.layer?.backgroundColor = Self.color(dot).cgColor
            view.layer?.cornerRadius = Theme.Metric.tabDot / 2
            view.identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.dot(title))
            dotView = view
        } else {
            dotView = nil
        }
        controls = entry.map { ToolsControls(entry: $0, unknown: unknown, send: send) }
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.group(title))
        addSubview(titleLabel)
        if let state {
            let detail = "\(title), \(state)"
            titleLabel.setAccessibilityLabel(detail)
            titleLabel.toolTip = detail
            dotView?.toolTip = detail
            loginLabel?.toolTip = detail
        }
        if let loginLabel {
            loginLabel.setAccessibilityElement(false)
            addSubview(loginLabel)
        }
        if let dotView { addSubview(dotView) }
        for view in controls?.views ?? [] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("made in code") }

    private static func color(_ dot: ToolsDot) -> NSColor {
        switch dot {
        case .ok: Theme.Color.add
        case .warn: Theme.Color.amber
        case .del: Theme.Color.del
        case .faint: Theme.Color.faint
        }
    }

    override var rowHeight: CGFloat {
        topGap + Theme.Review.noteHeight + (loginLabel.map { fittedSize($0).height } ?? 0)
    }

    override func layout() {
        super.layout()
        let midY = topGap + Theme.Review.noteHeight / 2
        var left = toolsInset
        if let dotView {
            let size = Theme.Metric.tabDot
            dotView.frame = NSRect(x: left, y: midY - size / 2, width: size, height: size)
            left += size + Theme.Review.treeGap
        }
        let right = controls?.place(rightEdge: bounds.width - toolsInset, midY: midY) ?? bounds.width - toolsInset
        let size = fittedSize(titleLabel)
        titleLabel.frame = NSRect(x: left, y: midY - size.height / 2, width: max(0, right - Theme.Review.treeGap - left), height: size.height)
        if let loginLabel {
            let size = fittedSize(loginLabel)
            let x = min(left, max(toolsInset, bounds.width - toolsInset - size.width))
            loginLabel.frame = NSRect(
                x: x, y: topGap + Theme.Review.noteHeight, width: max(0, bounds.width - toolsInset - x), height: size.height)
        }
    }
}

/// The row of one tool.
@MainActor
private final class ToolRowView: ToolsItem {
    private let nameLabel: NSTextField
    private let descriptionLabel: NSTextField?
    private let whyLabel: NSTextField?
    private let nextPromptLabel: NSTextField?
    private let unknownLabel: NSTextField?
    private let controls: ToolsControls

    init(entry: BNToolEntry, changed: Bool, unknown: Bool, send: @escaping @MainActor (ToolsDrawerAction) -> Void) {
        let nameColor = entry.offered ? Theme.Color.body : Theme.Color.mute
        nameLabel = shellLabel(Self.shortName(entry), font: Theme.Font.mono(Theme.Chat.toolNameSize), color: nameColor)
        // The group head already says the server: the full name is kept for the tooltip and VoiceOver.
        nameLabel.toolTip = entry.name
        nameLabel.setAccessibilityLabel(entry.name)
        let small = Theme.Font.ui(Theme.Sheet.metaSize)

        // Host text: one line of plain text. A label shows no link.
        let oneLine = entry.description_p.split(whereSeparator: \.isNewline).joined(separator: " ")
        if oneLine.isEmpty {
            descriptionLabel = nil
        } else {
            descriptionLabel = shellLabel(oneLine, font: small, color: entry.offered ? Theme.Color.soft : Theme.Color.mute)
        }
        if !entry.offered, !entry.why.isEmpty {
            whyLabel = shellLabel(entry.why, font: small, color: Theme.Color.mute)
        } else {
            whyLabel = nil
        }
        if changed, entry.nextPrompt {
            nextPromptLabel = shellLabel("Counts from the next prompt.", font: small, color: Theme.Color.soft)
        } else {
            nextPromptLabel = nil
        }
        let unknown = unknown && !entry.locked && !entry.key.isEmpty
        unknownLabel = unknown ? shellLabel(ToolsDrawerID.unknownText, font: small, color: Theme.Color.mute) : nil
        // One line, cut in a narrow drawer: the whole text on hover.
        unknownLabel?.toolTip = ToolsDrawerID.unknownText
        controls = ToolsControls(entry: entry, unknown: unknown, send: send)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.row(entry.key))
        descriptionLabel?.identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.description(entry.key))
        whyLabel?.identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.why(entry.key))
        nextPromptLabel?.identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.nextPrompt(entry.key))
        unknownLabel?.identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.unknown(entry.key))
        addSubview(nameLabel)
        for label in [descriptionLabel, whyLabel, nextPromptLabel, unknownLabel] {
            if let label { addSubview(label) }
        }
        for view in controls.views { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("made in code") }

    /// The name under its group head: an outside tool `mcp__bastion__<server>__<tool>`
    /// shows `<tool>`, an engine tool `mcp__bastion__<tool>` shows `<tool>`, an agent
    /// MCP tool `mcp__<server>__<tool>` shows `<tool>`. A built-in tool, or a name that
    /// does not have the expected form, keeps its full name.
    private static func shortName(_ entry: BNToolEntry) -> String {
        var prefixes: [String]
        switch entry.origin {
        case .engine: prefixes = ["mcp__bastion__"]
        case .outside: prefixes = ["mcp__bastion__\(entry.server)__"]
        case .agentMcp: prefixes = ["mcp__\(entry.server)__"]
        default: prefixes = []
        }
        for prefix in prefixes where entry.name.hasPrefix(prefix) && entry.name.count > prefix.count {
            return String(entry.name.dropFirst(prefix.count))
        }
        return entry.name
    }

    private var lines: [NSTextField] { [descriptionLabel, whyLabel, nextPromptLabel, unknownLabel].compactMap { $0 } }

    private var verticalPadding: CGFloat { (Theme.Review.toolRowHeight - fittedSize(nameLabel).height) / 2 }

    override var rowHeight: CGFloat {
        let extra = lines.reduce(CGFloat(0)) { $0 + Theme.Sheet.rowLineGap + fittedSize($1).height }
        return max(Theme.Review.toolRowHeight, 2 * verticalPadding + fittedSize(nameLabel).height + extra)
    }

    override func layout() {
        super.layout()
        let pad = verticalPadding
        let nameSize = fittedSize(nameLabel)
        let controlsLeft = controls.place(rightEdge: bounds.width - toolsInset, midY: pad + nameSize.height / 2)
        let width = max(0, controlsLeft - Theme.Review.treeGap - toolsInset)
        nameLabel.frame = NSRect(x: toolsInset, y: pad, width: width, height: nameSize.height)
        var y = pad + nameSize.height
        for label in lines {
            y += Theme.Sheet.rowLineGap
            let size = fittedSize(label)
            label.frame = NSRect(x: toolsInset, y: y, width: width, height: size.height)
            y += size.height
        }
    }
}

// MARK: - Controls

/// The switch, the lock mark and the menu of one entry, and what they do.
/// An entry with no key gets none of the switch and the menu: nothing can
/// be set for it, and its identifiers would clash.
@MainActor
private final class ToolsControls: NSObject {
    private let entry: BNToolEntry
    private let send: @MainActor (ToolsDrawerAction) -> Void
    private var toggle: NSSwitch?
    private var popup: NSPopUpButton?
    private var lock: NSImageView?

    var views: [NSView] { [toggle, lock, popup].compactMap { $0 } }

    private var isOn: Bool { entry.state == .on || entry.state == .always }

    /// `unknown`: the state of the entry at this scope is not known, so it
    /// gets no switch, only the pull-down of `makeChoices`.
    init(entry: BNToolEntry, unknown: Bool, send: @escaping @MainActor (ToolsDrawerAction) -> Void) {
        self.entry = entry
        self.send = send
        super.init()
        let hasKey = !entry.key.isEmpty
        if entry.locked {
            let image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Review.filterIcon, weight: .regular))
            image?.isTemplate = true
            let view = NSImageView()
            view.image = image
            view.contentTintColor = Theme.Color.mute
            view.imageScaling = .scaleProportionallyDown
            view.identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.lock(entry.key))
            lock = view
        } else if hasKey, unknown {
            popup = makeChoices()
        } else if hasKey {
            let control = NSSwitch()
            control.controlSize = .small
            control.state = isOn ? .on : .off
            control.target = self
            control.action = #selector(toggled(_:))
            control.identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.toggle(entry.key))
            control.setAccessibilityLabel(entry.name)
            toggle = control
        }
        // A locked row cannot be changed: no menu either.
        if hasKey, !entry.locked, !unknown {
            let chooses = entry.asks || entry.state == .always
            let inherits = entry.scope == .workspace
            if chooses || inherits {
                popup = makeMenu(chooses: chooses, inherits: inherits)
            }
        }
    }

    private func makeMenu(chooses: Bool, inherits: Bool) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: !chooses)
        button.isBordered = false
        button.controlSize = .small
        button.font = Theme.Font.ui(Theme.Sheet.metaSize)
        button.identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.menu(entry.key))
        button.setAccessibilityLabel(entry.name)
        let menu = button.menu ?? NSMenu()
        menu.removeAllItems()
        if !chooses {
            // A pull-down menu takes its first item as the button itself.
            // An empty title: `NSMenuItem()` would give the button the text "NSMenuItem".
            let head = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            head.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
            menu.addItem(head)
        }
        func add(_ title: String, _ id: String) { menu.addItem(choice(title, id)) }
        if chooses {
            add("Ask each time", ToolsDrawerID.askEachTime)
            add("Always", ToolsDrawerID.always)
        }
        if inherits {
            if chooses { menu.addItem(.separator()) }
            add("Use the setting of the organization", ToolsDrawerID.inherit)
        }
        button.menu = menu
        syncMenu(button)
        return button
    }

    /// One item of a menu, picked by `picked(_:)`.
    private func choice(_ title: String, _ id: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(picked(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = id
        item.attributedTitle = NSAttributedString(string: title, attributes: [.font: Theme.Font.ui(Theme.Sheet.metaSize), .foregroundColor: Theme.Color.soft])
        return item
    }

    /// The pull-down of an entry whose state is not known: no item is
    /// selected, and each one sets its state at the scope of the drawer.
    private func makeChoices() -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.isBordered = false
        button.controlSize = .small
        button.font = Theme.Font.ui(Theme.Sheet.metaSize)
        button.identifier = NSUserInterfaceItemIdentifier(ToolsDrawerID.choose(entry.key))
        button.setAccessibilityLabel(entry.name)
        button.toolTip = ToolsDrawerID.unknownText
        let menu = button.menu ?? NSMenu()
        menu.removeAllItems()
        // A pull-down menu takes its first item as the button itself.
        let head = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        head.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        menu.addItem(head)
        if entry.asks {
            menu.addItem(choice("Ask each time", ToolsDrawerID.askEachTime))
            menu.addItem(choice("Always", ToolsDrawerID.always))
        } else {
            menu.addItem(choice("On", ToolsDrawerID.on))
        }
        menu.addItem(choice("Off", ToolsDrawerID.off))
        button.menu = menu
        return button
    }

    private func syncMenu(_ button: NSPopUpButton) {
        guard !button.pullsDown else { return }
        let id = entry.state == .always ? ToolsDrawerID.always : ToolsDrawerID.askEachTime
        if let index = button.menu?.items.firstIndex(where: { $0.representedObject as? String == id }) {
            button.selectItem(at: index)
        }
    }

    @objc private func toggled(_ sender: NSSwitch) {
        send(.set(key: entry.key, state: isOn ? .off : .on))
        // The view is dumb: the switch shows the model until the owner changes it.
        sender.state = isOn ? .on : .off
    }

    @objc private func picked(_ item: NSMenuItem) {
        let state: BNToolState
        switch item.representedObject as? String {
        case ToolsDrawerID.askEachTime, ToolsDrawerID.on: state = .on
        case ToolsDrawerID.always: state = .always
        case ToolsDrawerID.inherit: state = .inherit
        case ToolsDrawerID.off: state = .off
        default: return
        }
        send(.set(key: entry.key, state: state))
        if let popup { syncMenu(popup) }
    }

    /// Puts the controls at the right, ending at `rightEdge`, centered on
    /// `midY`. Returns the left edge of the first of them.
    func place(rightEdge: CGFloat, midY: CGFloat) -> CGFloat {
        var right = rightEdge
        for view in [toggle, lock, popup].compactMap({ $0 }) {
            var size = view.fittingSize
            if view === lock { size = NSSize(width: Theme.Review.filterIcon, height: Theme.Review.filterIcon) }
            view.frame = NSRect(x: right - size.width, y: midY - size.height / 2, width: size.width, height: size.height)
            right -= size.width + Theme.Review.treeGap
        }
        return views.isEmpty ? rightEdge : right + Theme.Review.treeGap
    }
}
