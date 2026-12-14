import AppKit
import SwiftUI

struct DataWindowButton: View {
    let detached: Bool
    let move: @MainActor () -> Void

    var body: some View {
        let title = detached ? "Return Data to its tab" : "Open Data in a new window"
        Button(action: move) {
            Image(systemName: detached ? "rectangle.portrait.and.arrow.forward" : "arrow.up.forward.app")
                .frame(width: DataLook.row, height: DataLook.row)
                .foregroundStyle(DataLook.mute)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(detached ? "data.return" : "data.popOut")
    }
}

/// The dock retains its slot when the browser moves. In particular there
/// must never be two copies of a console's editor, undo stack or monitors.
@MainActor final class DataWindowSlot: NSView {
    func place(_ content: NSView) {
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        subviews = [content]
    }

    func waiting(for presentation: DataWindow) {
        let button = NSButton(title: "Show Data window", target: presentation, action: #selector(DataWindow.bringForward))
        button.identifier = NSUserInterfaceItemIdentifier("data.bringForward")
        button.sizeToFit()
        button.frame.origin = CGPoint(x: bounds.midX - button.frame.midX, y: bounds.midY - button.frame.midY)
        button.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        subviews = [button]
    }
}

@MainActor final class DataWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private weak var parent: NSWindow?
    private let returnToDock: @MainActor (DataWindow) -> Void

    init(parent: NSWindow, title: String, browser: NSView, onClose: @escaping @MainActor (DataWindow) -> Void) {
        self.parent = parent
        self.returnToDock = onClose
        let size = parent.contentLayoutRect.size
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.title = title
        window.appearance = parent.effectiveAppearance
        window.minSize = parent.minSize
        window.delegate = self
        browser.removeFromSuperview()
        window.contentView = browser
        window.center()
        NotificationCenter.default.addObserver(self, selector: #selector(parentClosed),
                                               name: NSWindow.willCloseNotification, object: parent)
    }

    @objc private func parentClosed() {
        window.close()
    }

    func hosts(_ browser: NSView, for owner: NSWindow) -> Bool {
        parent === owner && window.delegate === self && window.contentView === browser
            && browser.window === window && !browser.isHiddenOrHasHiddenAncestor
    }

    func allowsInteraction(with browser: NSView, for owner: NSWindow) -> Bool {
        hosts(browser, for: owner) && owner.isVisible && !owner.isMiniaturized
            && window.isVisible && !window.isMiniaturized && window.attachedSheet == nil
            && owner.attachedSheet == nil && NSApp.modalWindow == nil
    }

    @objc func bringForward() {
        guard parent?.isVisible == true, window.delegate === self else { return }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window.delegate = nil
        NotificationCenter.default.removeObserver(self)
        window.contentView = nil
        returnToDock(self)
    }
}
