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
        let app = model(dock)
        dock.controller.paletteActions = paletteActions(of: app)
        return (app, dock.controller)
    }

    /// Card A922. The commands of the app in the command bar, as its menu
    /// runs them. Card A926: and part 8's, "Add a machine…" and the move of
    /// the selected workspace, as its machine menus open them.
    @MainActor
    static func paletteActions(of app: AppModel) -> PaletteActions {
        PaletteActions(
            usage: .init(isOn: { AppModel.usageIsBuilt }, run: { [weak app] in app?.usage.open() }),
            archive: .init(isOn: { [weak app] in app?.archive.blocked == nil }, run: { [weak app] in app?.archive.open() }),
            agents: .init(run: { [weak app] in app?.openAgentsSheet() }),
            nextUnread: .init(isOn: { [weak app] in app?.hasNextUnread ?? false }, run: { [weak app] in app?.showNextUnread() }),
            addMachine: .init(run: { [weak app] in app?.openAddMachine() }),
            moveTargets: { [weak app] in app?.moveTargets() ?? [] })
    }
}
