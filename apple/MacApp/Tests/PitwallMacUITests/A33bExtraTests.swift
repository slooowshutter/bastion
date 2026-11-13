import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A33b: the cases that the acceptance tests do not
// reach. The rules are in `Review/PortLinksView.swift`.

private typealias Look = Theme.Review

/// Puts a fresh view into a window of its own size, so it lays out with
/// no window on the screen (the rule of the card).
@MainActor
private func makeView(_ links: [PortLink]) -> PortLinksView {
    let view = PortLinksView(links: links)
    _ = host(view, size: NSSize(width: max(1, view.intrinsicContentSize.width), height: Look.chipHeight))
    return view
}

/// The title label inside a chip, for its color.
@MainActor
private func chipLabel(_ chip: NSView) -> NSTextField? {
    chip.subviews.compactMap { $0 as? NSTextField }.first
}

@MainActor @Test func a33b_anErrorChipIsDelAndClicks() throws {
    let view = makeView([PortLink(port: 5173, command: "vite", error: "no free port")])
    let seen = Seen<PortLinksAction>()
    view.onAction = { seen.actions.append($0) }

    let chip = try #require(find(view, PortLinksID.link(5173)))
    let field = try #require(chipLabel(chip))
    #expect(close(field.textColor, Theme.Color.del), "an error is del")
    #expect(isOn(view, PortLinksID.link(5173)), "a failed forward can be tried again")

    #expect(press(view, PortLinksID.link(5173)))
    #expect(seen.actions == [.open(port: 5173)])
}

@MainActor @Test func a33b_threePortsShowNoMore() {
    let view = makeView((0..<3).map { PortLink(port: UInt16(3000 + $0)) })
    #expect(findAll(view, prefix: "ports.link.").filter { !$0.isHidden }.count == 3)
    #expect(!isShown(view, PortLinksID.more))
}

@MainActor @Test func a33b_fourPortsShowOneMore() throws {
    let view = makeView((0..<4).map { PortLink(port: UInt16(3000 + $0)) })
    let more = try #require(find(view, PortLinksID.more))
    #expect(shownText(more).contains("+1"))
    #expect(more.toolTip == "localhost:3003")
    #expect(!isOn(view, PortLinksID.more))
    #expect(findAll(view, prefix: "ports.link.").filter { !$0.isHidden }.count == 3)
}

@MainActor @Test func a33b_widthShrinksWhenAPortGoesAway() {
    let view = makeView([PortLink(port: 3000), PortLink(port: 5173)])
    let wide = view.intrinsicContentSize.width
    view.links = [PortLink(port: 3000)]
    #expect(view.intrinsicContentSize.width < wide)
}
