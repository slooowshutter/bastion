import AppKit

/// The Dashboard keeps its original dock controller. The second window borrows only its view.
@MainActor final class DashboardWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private weak var source: DockWindowController?
    private weak var parent: NSWindow?
    private let onClose: @MainActor (DashboardWindow) -> Void

    init(source: DockWindowController, parent: NSWindow, onClose: @escaping @MainActor (DashboardWindow) -> Void) {
        self.source = source
        self.parent = parent
        self.onClose = onClose
        window = NSWindow(contentRect: CGRect(origin: .zero, size: parent.contentLayoutRect.size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.title = "Dashboard"
        window.minSize = parent.minSize
        window.appearance = parent.effectiveAppearance
        window.backgroundColor = parent.backgroundColor
        window.delegate = self
        window.center()
    }

    static func owner(of window: NSWindow?) -> DockWindowController? {
        guard let window else { return nil }
        if let source = window.windowController as? DockWindowController, source.window === window {
            return source
        }
        guard let detached = window.delegate as? DashboardWindow, detached.window === window,
              let source = detached.source, source.dashboard?.presentationWindow === window else { return nil }
        return source
    }

    func hosts(_ view: NSView, for owner: DockWindowController) -> Bool {
        source === owner && parent === owner.window && window.delegate === self
            && window.contentView === view && view.window === window
    }

    func waitingPanel() -> DockPanel {
        let slot = NSView(frame: window.contentLayoutRect)
        let button = NSButton(title: "Show Dashboard window", target: self, action: #selector(bringForward))
        button.identifier = NSUserInterfaceItemIdentifier("dashboard.bringForward")
        button.sizeToFit()
        button.frame.origin = CGPoint(x: slot.bounds.midX - button.frame.midX, y: slot.bounds.midY - button.frame.midY)
        button.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        slot.addSubview(button)
        var panel = DockPanel(id: DashboardController.panelID, title: window.title, isWork: true, view: slot)
        panel.glyph = .dashboard
        return panel
    }

    @objc func bringForward() {
        guard parent?.isVisible == true, let dashboard = source?.dashboard,
              dashboard.presentationWindow === window, dashboard.canOpenWindow else { return }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window.delegate = nil
        window.contentView = nil
        onClose(self)
    }
}
