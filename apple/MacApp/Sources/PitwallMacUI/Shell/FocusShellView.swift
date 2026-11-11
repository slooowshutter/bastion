import AppKit
import PitwallKit

// Card A2. The Focus shell: everything in the window. The look is
// `Theme.swift` and `design/reference/`. The contract of this file is the
// card and the view identifiers below.

/// The identifiers of the views of the shell. Tests find views by them, so
/// every view below must exist with exactly this identifier.
public enum ShellID {
    /// The bar at the top, `Theme.Metric.headerHeight` high.
    public static let header = "shell.header"
    /// The text field with `ShellModel.title`.
    public static let title = "shell.title"
    /// The text field with `ShellModel.subtitle`.
    public static let subtitle = "shell.subtitle"
    /// The dot and the name of the machine at the right of the header.
    public static let hostChip = "shell.hostChip"
    /// The rail at the left, `railWidth` wide.
    public static let rail = "shell.rail"
    /// The button at the bottom of the rail.
    public static let railButton = "shell.rail.button"
    /// The icon bar at the right, `iconBarWidth` wide.
    public static let iconBar = "shell.iconBar"
    /// The search button of the icon bar.
    public static let search = "shell.tool.search"
    /// The middle pane, between the rail and the icon bar.
    public static let middle = "shell.middle"
    /// The row of terminal tabs at the top of the middle pane.
    public static let tabBar = "shell.tabBar"
    /// The "+" of the tab bar.
    public static let addTab = "shell.tab.add"
    /// The area under the tab bar where the terminal view sits.
    public static let terminalSlot = "shell.terminalSlot"
    /// The drawer. It exists only while `ShellModel.drawer` is set.
    public static let drawer = "shell.drawer"
    /// The text field with the title of the drawer.
    public static let drawerTitle = "shell.drawer.title"
    /// The text field with the line in the body of the drawer.
    public static let drawerEmptyText = "shell.drawer.empty"
    /// The "x" of the drawer.
    public static let drawerClose = "shell.drawer.close"

    /// One row of the rail.
    public static func railItem(_ id: String) -> String { "shell.rail.item.\(id)" }
    /// One button of the icon bar.
    public static func tool(_ kind: DrawerKind) -> String { "shell.tool.\(kind.rawValue)" }
    /// One terminal tab.
    public static func tab(_ id: String) -> String { "shell.tab.\(id)" }
    /// The text field of a tab with its status word. It exists only for a
    /// status other than `live`.
    public static func tabStatus(_ id: String) -> String { "shell.tab.\(id).status" }
}

/// The whole content of the window, drawn from a `ShellModel`.
@MainActor
public final class FocusShellView: NSView {
    /// Builds the shell for `model`.
    public init(model: ShellModel) {
        notBuilt("A2")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("FocusShellView is made in code")
    }

    /// The model. A new value draws the shell again.
    public var model: ShellModel {
        get { notBuilt("A2") }
        set { notBuilt("A2") }
    }

    /// Called for each thing the person does. The shell changes nothing by
    /// itself: the owner changes the model.
    public var onAction: (@MainActor (ShellAction) -> Void)? {
        get { notBuilt("A2") }
        set { notBuilt("A2") }
    }

    /// Puts `view` into the terminal slot, with the paddings of
    /// `Theme.Metric`, and removes the view that was there. `nil` leaves the
    /// slot empty.
    public func setTerminalView(_ view: NSView?) {
        notBuilt("A2")
    }
}

/// The window of the app: the shell fills it, also under the title bar.
@MainActor
public final class FocusWindowController: NSWindowController {
    /// A window with a clear title bar over the content, the three window
    /// buttons at the left of the header, the background `Theme.Color.bg`,
    /// the minimum size of `Theme.Metric`, and `shell` as its content.
    public init(shell: FocusShellView) {
        notBuilt("A2")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("FocusWindowController is made in code")
    }
}
