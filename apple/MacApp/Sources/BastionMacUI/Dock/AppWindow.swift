import AppKit
import BastionKit

// Card A919. The dock window is the app's window: `BastionApp` and
// `BastionApp --fixture` open it. Card A920: it is the only one, design
// 15's window is gone. `--dock`, the flag of card A911, is still accepted
// and changes nothing. Card A933: the window has the status bar of the app.

/// The window that the program opens.
public enum AppWindow {
    /// The app in the dock window (Graphite Dock, v11). `model` makes the
    /// app with the dock as its window. The dock keeps the layout of each
    /// workspace in the folder `layouts`.
    @MainActor
    public static func open(style: StyleModel, layouts: URL, model: (DockAppHost) -> AppModel) -> (model: AppModel, controller: DockWindowController) {
        let dock = DockAppHost(style: style, store: DockStore(directory: layouts))
        dock.controller.dataHistoryURL = layouts.deletingLastPathComponent().appendingPathComponent("data-history.json")
        let app = model(dock)
        dock.controller.feed.attach(app)
        dock.controller.paletteActions = paletteActions(of: app)
        // Card A955. The Dashboard reads the app again after each change of it, while its tab is open, and its
        // "Show the usage" opens the app's usage, as the command bar's does.
        if let dashboard = dock.controller.dashboard {
            app.followChanges { [weak dashboard] in dashboard?.refresh() }
            if let usage = dock.controller.paletteActions.usage, usage.isOn() { dashboard.model.openUsage = usage.run }
        }
        // Card A933. The status bar on the app's state, shown while its settings say so.
        StatusBarPresenter.present(
            AppStatusSource.make(app: app, dock: dock, style: style), on: dock.controller,
            openSettings: { SettingsWindowController.open(page: .statusBar, style: style) })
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
