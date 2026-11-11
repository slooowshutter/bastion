import AppKit
import PitwallKit

// Card A8. Terminal tabs: from the stores to the tab bar, and the "+" menu
// with the targets. ARCHITECTURE.md section 6, item 1, and section 20.

/// What the tabs need to know about one host.
public struct HostTabsInput: Equatable, Sendable {
    public var chip: HostChip
    /// True for the Local engine.
    public var isLocal: Bool
    public var connection: ConnectionState
    public var state: HostState
    /// The terminals whose stream is behind.
    public var catchingUp: Set<String>

    public init(chip: HostChip, isLocal: Bool, connection: ConnectionState, state: HostState, catchingUp: Set<String>) {
        self.chip = chip
        self.isLocal = isLocal
        self.connection = connection
        self.state = state
        self.catchingUp = catchingUp
    }
}

public enum TerminalTabs {
    /// The tabs of every host, in the order of `hosts`, and inside a host in
    /// the order of its `HostState`.
    ///
    /// - The ID of a tab is the terminal ID.
    /// - The title is the title of the terminal. An empty title shows the
    ///   last part of its folder, and "shell" when the folder is empty too.
    /// - The status, first match wins: `ended` when the process ended.
    ///   `paused` when the host is Local and its connection is not `ready`.
    ///   `offline` when another host is not `ready`. `catchingUp` when the
    ///   terminal is in `catchingUp`. Else `live`.
    public static func tabs(for hosts: [HostTabsInput]) -> [TerminalTab] {
        notBuilt("A8")
    }

    /// The "+" menu: one item for each host, with the title "New terminal on
    /// <name>", a dot in the color of the host as its image, and the host ID
    /// as `representedObject`. An item is disabled when the connection of
    /// its host is not `ready`. A click calls `onPick` with the host ID.
    @MainActor
    public static func newTerminalMenu(hosts: [HostTabsInput], onPick: @escaping @MainActor (String) -> Void) -> NSMenu {
        notBuilt("A8")
    }
}

/// Keeps one terminal view for each tab and shows the selected one.
@MainActor
public final class TerminalViews {
    public init() {
        notBuilt("A8")
    }

    /// The view of a terminal. The first call for an ID makes it. Later
    /// calls return the same view, so a tab keeps its screen and its
    /// scrollback when the person switches tabs.
    public func surface(for terminalID: String) -> SwiftTermSurface {
        notBuilt("A8")
    }

    /// Drops the views of terminals that are not in `ids`.
    public func keep(only ids: Set<String>) {
        notBuilt("A8")
    }

    /// The IDs of the views that exist.
    public var terminalIDs: Set<String> {
        notBuilt("A8")
    }
}
