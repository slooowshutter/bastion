import AppKit

// Card A933. "Show the status bar": a window shows the bar of its source
// while the source's settings say so, and the dock goes down to the bottom
// while they do not. The window holds no source while its bar is hidden, so
// the presenter keeps it, to give it back when the bar shows again.

@MainActor
enum StatusBarPresenter {
    /// One window and its source.
    private final class Entry {
        weak var controller: DockWindowController?
        let source: any StatusBarSource
        /// "Status bar settings" of the right-click menu. `nil`: the row is left out.
        let openSettings: (@MainActor () -> Void)?
        var observer: (any NSObjectProtocol)?

        init(controller: DockWindowController, source: any StatusBarSource, openSettings: (@MainActor () -> Void)?) {
            self.controller = controller
            self.source = source
            self.openSettings = openSettings
        }
    }

    private static var entries: [ObjectIdentifier: Entry] = [:]
    /// The window whose source was shown last: the Settings page draws its items.
    private static weak var lastController: DockWindowController?

    /// The source of the window shown last, while that window lives.
    static var shownSource: (any StatusBarSource)? {
        lastController.flatMap { entries[ObjectIdentifier($0)]?.source }
    }

    /// Gives `controller` the bar of `source`, shown or hidden as its
    /// settings say now and at each change of them.
    static func present(_ source: any StatusBarSource, on controller: DockWindowController, openSettings: (@MainActor () -> Void)? = nil) {
        apply(register(source, on: controller, openSettings: openSettings))
    }

    @discardableResult
    private static func register(_ source: any StatusBarSource, on controller: DockWindowController, openSettings: (@MainActor () -> Void)?) -> Entry {
        prune()
        let key = ObjectIdentifier(controller)
        if let old = entries[key], let observer = old.observer { NotificationCenter.default.removeObserver(observer) }
        let entry = Entry(controller: controller, source: source, openSettings: openSettings)
        entry.observer = NotificationCenter.default.addObserver(forName: StatusBarSettings.didChange, object: source.settings, queue: nil) { _ in
            MainActor.assumeIsolated {
                if let entry = entries[key] { apply(entry) }
            }
        }
        entries[key] = entry
        lastController = controller
        return entry
    }

    /// A bar that a window got from its owner directly (the fixture): the
    /// window is kept here too, so the settings show and hide it. The bar is
    /// in its window already, so a hidden one goes after this turn.
    static func adopt(_ bar: StatusBarView) {
        guard let controller = bar.window?.windowController as? DockWindowController else { return }
        if let entry = entries[ObjectIdentifier(controller)], entry.source === bar.source { return }
        register(bar.source, on: controller, openSettings: nil)
        if !bar.source.settings.show {
            let key = ObjectIdentifier(controller)
            DispatchQueue.main.async {
                if let entry = entries[key] { apply(entry) }
            }
        }
    }

    /// "Status bar settings" for the bar of `controller`.
    static func openSettings(for controller: DockWindowController?) -> (@MainActor () -> Void)? {
        controller.flatMap { entries[ObjectIdentifier($0)]?.openSettings }
    }

    private static func apply(_ entry: Entry) {
        guard let controller = entry.controller else { return }
        let wanted: (any StatusBarSource)? = entry.source.settings.show ? entry.source : nil
        guard controller.statusBar.map(ObjectIdentifier.init) != wanted.map(ObjectIdentifier.init) else { return }
        controller.statusBar = wanted
    }

    /// Forgets the windows that are gone.
    private static func prune() {
        for (key, entry) in entries where entry.controller == nil {
            if let observer = entry.observer { NotificationCenter.default.removeObserver(observer) }
            entries[key] = nil
        }
    }
}
