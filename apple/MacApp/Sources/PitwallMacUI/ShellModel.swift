import Foundation

/// Everything that the Focus shell draws. The shell (card A2) is a function
/// of this value: the same model gives the same pixels. The fixture mode
/// reads it from a file. The real app builds it from its stores (card A9).
public struct ShellModel: Equatable, Sendable, Codable {
    /// The header, at the left: the main name.
    public var title: String
    /// The header, after the title, in small monospaced text.
    public var subtitle: String
    /// Every machine that the window names, with its color.
    public var hosts: [HostChip]
    /// The machine in the chip at the right of the header. `nil`: no chip.
    public var headerHostID: String?
    /// The rail at the left: groups of dots, with a line between two groups.
    public var rail: [RailGroup]
    /// The letter in the button at the bottom of the rail.
    public var railButtonLabel: String
    /// The terminal tabs of the middle pane, in order.
    public var tabs: [TerminalTab]
    public var selectedTabID: String?
    /// The open drawer. `nil`: no drawer.
    public var drawer: DrawerKind?
    /// The mark before the subtitle: `branchSymbol` for the branch mark of a
    /// workspace that shows its chat (card A23), or the name of an SF
    /// Symbol. `nil`: none.
    public var subtitleSymbol: String?
    /// The branch mark of design 15, which the shell draws itself.
    public static let branchSymbol = "pitwall.branch"
    /// The small text after the title of the drawer, for example the name
    /// of the workspace. `nil`: none.
    public var drawerMeta: String?

    public init(
        title: String, subtitle: String, hosts: [HostChip], headerHostID: String?, rail: [RailGroup], railButtonLabel: String, tabs: [TerminalTab],
        selectedTabID: String?, drawer: DrawerKind?, subtitleSymbol: String? = nil, drawerMeta: String? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.hosts = hosts
        self.headerHostID = headerHostID
        self.rail = rail
        self.railButtonLabel = railButtonLabel
        self.tabs = tabs
        self.selectedTabID = selectedTabID
        self.drawer = drawer
        self.subtitleSymbol = subtitleSymbol
        self.drawerMeta = drawerMeta
    }
}

/// One machine: one color and one short name everywhere
/// (ARCHITECTURE.md section 20).
public struct HostChip: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    /// For example "Home Mac".
    public var name: String
    /// For example "Home".
    public var shortName: String
    /// "#rrggbb".
    public var colorHex: String

    public init(id: String, name: String, shortName: String, colorHex: String) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.colorHex = colorHex
    }
}

public struct RailGroup: Equatable, Sendable, Codable {
    public var items: [RailItem]

    public init(items: [RailItem]) {
        self.items = items
    }
}

/// One dot of the rail.
public struct RailItem: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    /// For the tooltip and for accessibility.
    public var label: String
    /// "#rrggbb".
    public var colorHex: String
    public var selected: Bool
    /// The dot fades in and out, as a working agent in design 15.
    public var pulses: Bool

    public init(id: String, label: String, colorHex: String, selected: Bool, pulses: Bool) {
        self.id = id
        self.label = label
        self.colorHex = colorHex
        self.selected = selected
        self.pulses = pulses
    }
}

/// One terminal tab.
public struct TerminalTab: Equatable, Sendable, Codable, Identifiable {
    public var id: String
    public var title: String
    /// The ID of a `HostChip` of the model. The tab shows its dot and name.
    public var hostID: String
    public var status: Status
    /// Fixture mode only: the name of a recording that fills the terminal.
    public var recording: String?

    public enum Status: String, Equatable, Sendable, Codable {
        /// The stream is current.
        case live
        /// The stream is behind. The tab shows "catching up".
        case catchingUp
        /// A Local terminal while its connection is down. The tab shows
        /// "paused" (ARCHITECTURE.md section 6, item 1).
        case paused
        /// The connection to a host is down. The tab shows "offline".
        case offline
        /// The process ended. The tab shows "ended".
        case ended
    }

    public init(id: String, title: String, hostID: String, status: Status, recording: String? = nil) {
        self.id = id
        self.title = title
        self.hostID = hostID
        self.status = status
        self.recording = recording
    }
}

/// The four drawers of the icon bar, from the top.
public enum DrawerKind: String, Equatable, Sendable, Codable, CaseIterable {
    case files
    case changes
    case checks
    case terminal
    /// Part 4: the tools of the open chat (CONTRACTS-4.md 11.1, card A402).
    case tools

    /// The title in the head of the drawer, and the tooltip of its icon.
    public var title: String {
        switch self {
        case .files: "Files"
        case .changes: "Changes"
        case .checks: "Checks"
        case .terminal: "Terminal"
        case .tools: "Tools"
        }
    }

    /// The name of an SF Symbol for the drawer, for a menu. The icon bar
    /// draws the marks of design 15 itself (`ShellMark.tool`).
    public var symbolName: String {
        switch self {
        case .files: "folder"
        case .changes: "plusminus"
        case .checks: "checklist"
        case .terminal: "terminal"
        case .tools: "wrench.and.screwdriver"
        }
    }

    /// The line in the body of the drawer while it has no content. The
    /// Terminal drawer holds the terminals of a workspace that shows its
    /// chat (card A23), and this line else.
    public var emptyText: String {
        switch self {
        case .files: "Files come with workspaces."
        case .changes: "Changes come with workspaces."
        case .checks: "Checks come with the review part."
        case .terminal: "The terminals are in the middle while no chat is open."
        case .tools: "Open a chat to see its tools."
        }
    }
}

/// What the person did in the shell.
public enum ShellAction: Equatable, Sendable {
    case selectTab(String)
    /// The "+" of the tab bar.
    case addTab
    /// An icon of the icon bar. The same icon again closes the drawer.
    case toggleDrawer(DrawerKind)
    /// The "x" of the drawer.
    case closeDrawer
    case selectRailItem(String)
    /// The button at the bottom of the rail.
    case railButton
    /// The search icon.
    case search
}
