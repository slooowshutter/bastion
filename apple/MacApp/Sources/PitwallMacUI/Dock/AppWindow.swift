import AppKit
import PitwallKit

// Card A919. The dock window is the app's window: `PitwallApp` and
// `PitwallApp --fixture` open it. Design 15's window stays one flag away
// (`--focus`) until a later card deletes it (docs/SWIFT-PORT.md step 5).
// `--dock`, the flag of card A911, is still accepted and changes nothing.

/// The window that the program opens, from its arguments.
public enum AppWindow: Equatable, Sendable {
    /// The dock window (Graphite Dock, v11): the default.
    case dock
    /// Design 15's window: `--focus`.
    case focus

    /// `--focus` gives design 15's window, anything else the dock's.
    public init(arguments: [String]) {
        self = arguments.contains("--focus") ? .focus : .dock
    }

    /// The app in this window. `model` makes the app with the dock as its
    /// window, or with `nil` for design 15's shell. The dock keeps the
    /// layout of each workspace in the folder `layouts`.
    @MainActor
    public func open(style: StyleModel, layouts: URL, model: (DockAppHost?) -> AppModel) -> (model: AppModel, controller: NSWindowController) {
        switch self {
        case .dock:
            let dock = DockAppHost(style: style, store: DockStore(directory: layouts))
            return (model(dock), dock.controller)
        case .focus:
            let app = model(nil)
            return (app, FocusWindowController(shell: app.shell))
        }
    }
}
