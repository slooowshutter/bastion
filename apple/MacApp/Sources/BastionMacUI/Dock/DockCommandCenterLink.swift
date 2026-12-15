import AppKit
import BastionKit
import SwiftUI

/// Keep AppKit hits on the search button, including the ring's border.
@MainActor
final class DockCommandCenterLink: NSView {
    let ring: ShowLinkRing
    private let content: NSHostingView<AnyView>

    init(frame: NSRect, accent: RGB) {
        let ring = ShowLinkRing(moves: Motion.moves)
        self.ring = ring
        content = NSHostingView(rootView: AnyView(ring.background(accent: accent)))
        super.init(frame: frame)
        setAccessibilityElement(false)
        autoresizingMask = [.width, .height]
        content.sizingOptions = []
        content.autoresizingMask = [.width, .height]
        content.frame = bounds
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(accent: RGB) {
        content.rootView = AnyView(ring.background(accent: accent))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
