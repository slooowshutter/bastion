import AppKit
import PitwallKit

// Card A919. The dock window is the app's window: `PitwallApp` and
// `PitwallApp --fixture` open it. Card A920: it is the only one, design
// 15's window is gone. `--dock`, the flag of card A911, is still accepted
// and changes nothing.

/// The window that the program opens.
public enum AppWindow {
    /// The app in the dock window (Graphite Dock, v11). `model` makes the
    /// app with the dock as its window. The dock keeps the layout of each
    /// workspace in the folder `layouts`.
    @MainActor
    public static func open(style: StyleModel, layouts: URL, model: (DockAppHost) -> AppModel) -> (model: AppModel, controller: DockWindowController) {
        let dock = DockAppHost(style: style, store: DockStore(directory: layouts))
        return (model(dock), dock.controller)
    }
}
