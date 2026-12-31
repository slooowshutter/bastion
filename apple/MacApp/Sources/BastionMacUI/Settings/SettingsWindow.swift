import AppKit
import BastionKit
import SwiftUI

// Card A906. The Settings window: SwiftUI in an `NSWindow`, opened by ⌘,
// ("Settings…" in the Bastion menu), one window only. Card A931: opened at a
// page with `open(page:style:)`. Card A960: and at a row, `open(page:row:style:)`.

/// The hosting controller of the window, which places the window's buttons after each layout.
private final class SettingsHostingController: NSHostingController<SettingsView> {
    var onLayout: (() -> Void)?

    override func viewDidLayout() {
        super.viewDidLayout()
        onLayout?()
    }
}

/// The Settings window, in the theme in front of its `StyleModel`. It follows each change at once.
@MainActor
public final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    let model: SettingsModel
    /// The one window, made at the first `shared(style:)`.
    private static var current: SettingsWindowController?
    /// The lead, for the pages that show the app (Projects, Agents, Machines, Account, Usage): the app and its
    /// style, which the real app registers at launch. Nil in a picture, and in a test that gives its window
    /// `model.app` itself.
    public private(set) static weak var app: AppModel?
    private static var registeredStyle: StyleModel?

    /// The real app, at launch: the pages read `app`, and `open(page:)` uses `style`.
    public static func register(app: AppModel, style: StyleModel) {
        self.app = app
        registeredStyle = style
        if current?.model.style === style { current?.model.app = app }
        // Card A974: a Dashboard that drew before the app came reads it now.
        NotificationCenter.default.post(name: appRegistered, object: nil)
    }

    /// Card A974. Posted by `register(app:style:)`, once the app is there to read.
    public static let appRegistered = Notification.Name("bastion.settings.appRegistered")

    /// Opens the window at `page` in the registered style, as `open(page:row:style:)`; nothing before `register`.
    public static func open(page: SettingsPageID, row: String? = nil) {
        guard let registeredStyle else { return }
        open(page: page, row: row, style: registeredStyle)
    }

    /// A picture of the window has no buttons of its own: `drawsLights` draws the web's three lights. A test
    /// may give its own pages.
    init(style: StyleModel, drawsLights: Bool = false, groups: [[SettingsPage]] = SettingsPage.groups) {
        model = SettingsModel(style: style, groups: groups)
        model.app = Self.app
        let size = Self.size(on: drawsLights ? nil : NSScreen.main)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: true)
        window.title = "Settings"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // Every theme is dark: the color panel, menus and the window's buttons follow.
        window.appearance = style.tokens.controlAppearance
        window.backgroundColor = style.tokens.sheet.color()
        window.isReleasedWhenClosed = false
        let hosting = SettingsHostingController(
            rootView: SettingsView(model: model, drawsLights: drawsLights, close: { [weak window] in window?.performClose(nil) }))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(size)
        window.center()
        super.init(window: window)
        window.delegate = self
        hosting.onLayout = { [weak self] in self?.placeButtons() }
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    /// The web's size, `min(1000, width - 96)` by `min(780, height - 96)` of the screen's room.
    private static func size(on screen: NSScreen?) -> NSSize {
        let size = NSSize(width: SettingsMetrics.width, height: SettingsMetrics.height)
        guard let room = screen?.visibleFrame.size else { return size }
        return NSSize(
            width: min(size.width, room.width - SettingsMetrics.screenMargin), height: min(size.height, room.height - SettingsMetrics.screenMargin))
    }

    /// The one Settings window of `style`.
    public static func shared(style: StyleModel) -> SettingsWindowController {
        if let current, current.model.style === style { return current }
        let made = SettingsWindowController(style: style)
        current = made
        return made
    }

    /// Opens the Settings window at its first page, or brings the open one forward as it is.
    public static func show(style: StyleModel) {
        let controller = shared(style: style)
        if controller.window?.isVisible != true {
            controller.model.query = ""
            controller.model.page = SettingsModel.firstPage
        }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// Opens the Settings window at `page`, in front, with no search. A page not built yet shows the Theme page.
    /// Card A960: `row` (a row's id) is brought into view and washed, as the web's palette does.
    public static func open(page: SettingsPageID, row: String? = nil, style: StyleModel) {
        let controller = shared(style: style)
        controller.model.show(page: page, row: row)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func openLinkedRow(page: SettingsPageID, row: String) {
        model.show(page: page, row: row, ring: ShowLinkRing(moves: Motion.moves))
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// "Settings…" (⌘,), for the Bastion menu. The item keeps the object that it calls.
    public static func menuItem(style: StyleModel) -> NSMenuItem {
        let opener = Opener(style: style)
        let item = NSMenuItem(title: "Settings…", action: #selector(Opener.open(_:)), keyEquivalent: ",")
        item.keyEquivalentModifierMask = .command
        item.target = opener
        item.representedObject = opener
        return item
    }

    /// The window alone as a PNG, at `size` (the window's own when nil), with no window on the screen.
    public static func picture(style: StyleModel, size: NSSize? = nil) throws -> Data {
        let controller = SettingsWindowController(style: style, drawsLights: true)
        return try controller.picture(size: size)
    }

    func picture(size: NSSize? = nil) throws -> Data {
        guard let window, let content = window.contentView else { throw Snapshotter.Failed() }
        let size = size ?? Self.size(on: nil)
        window.setContentSize(size)
        return try Snapshotter.png(of: content, size: size)
    }

    @objc private func styleChanged(_ note: Notification) {
        window?.appearance = model.style.tokens.controlAppearance
        window?.backgroundColor = model.style.tokens.sheet.color()
    }

    public func windowWillClose(_ notification: Notification) {
        model.endLink()
        model.stopPicking()
        model.confirmingRestore = false
    }

    /// The window's buttons sit in the middle of the header, where the web's dock draws its lights. AppKit
    /// lays the title bar out again now and then, so this runs after each layout (as the dock window does).
    private func placeButtons() {
        guard let window, let close = window.standardWindowButton(.closeButton), let container = close.superview?.superview else { return }
        var frame = container.frame
        frame.size.height = SettingsMetrics.header
        frame.origin.y = window.frame.height - SettingsMetrics.header
        container.frame = frame
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (index, kind) in kinds.enumerated() {
            guard let button = window.standardWindowButton(kind), let parent = button.superview else { continue }
            let middle = CGPoint(
                x: DockMetrics.lightsLead + DockMetrics.lightsSize / 2 + CGFloat(index) * DockMetrics.lightsSpacing,
                y: window.frame.height - SettingsMetrics.header / 2)
            let local = parent.convert(middle, from: nil)
            let size = button.frame.size
            button.setFrameOrigin(CGPoint(x: (local.x - size.width / 2).rounded(), y: (local.y - size.height / 2).rounded()))
        }
    }

    @MainActor
    private final class Opener: NSObject {
        let style: StyleModel

        init(style: StyleModel) {
            self.style = style
        }

        @objc func open(_ sender: Any?) {
            let controller = SettingsWindowController.shared(style: style)
            if let window = controller.window, window.isKeyWindow {
                guard window.attachedSheet == nil, NSApp?.modalWindow == nil else { return }
                window.performClose(sender)
            } else {
                SettingsWindowController.show(style: style)
            }
        }
    }
}
