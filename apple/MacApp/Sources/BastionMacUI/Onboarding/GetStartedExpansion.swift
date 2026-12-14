import AppKit

extension GetStartedController {
    var expansionDock: DockAppHost? {
        guard !view.fitsColumns(view.bounds.width), !view.isHiddenOrHasHiddenAncestor,
              let app, app.getStarted === self, !app.stopping,
              let dock = dock as? DockAppHost, (app.host as? DockAppHost) === dock,
              let window = view.window, dock.window === window,
              !dock.controller.root.isHome, dock.controller.root.chiefHost == nil,
              dock.isGetStartedOpen, dock.controller.dock.model.maximized == nil,
              dock.controller.dock.panel(Self.panelID)?.view === view,
              dock.controller.dock.model.group(holding: Self.panelID)?.active == Self.panelID,
              view.fitsColumns(dock.controller.dock.bounds.width) else { return nil }
        return dock
    }
}

/// The divider travels with the checklist when both columns scroll.
final class GetStartedChecklist: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        GS.line.setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
    }
}
