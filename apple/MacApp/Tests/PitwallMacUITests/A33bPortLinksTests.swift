import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A33b: the port links of the header. The rules
// are in the doc comments of `Review/PortLinksView.swift`.

private typealias Look = Theme.Review

@Test func a33b_theTextsOfALink() {
    let plain = PortLink(port: 3000, command: "node")
    #expect(plain.title == "localhost:3000" && plain.url == nil && plain.help == "node on port 3000 of the host.")
    let open = PortLink(port: 3000, command: "node", localPort: 3000)
    #expect(open.title == "localhost:3000" && open.url?.absoluteString == "http://localhost:3000" && open.help == "node on port 3000 of the host.")
    let moved = PortLink(port: 3000, localPort: 3001)
    #expect(moved.title == "localhost:3001" && moved.url?.absoluteString == "http://localhost:3001")
    #expect(moved.help == "Port 3000 of the host. Port 3000 is taken on this Mac: the forward is on 3001. A dev server that names its own port can need the same number.")
    let failed = PortLink(port: 5173, command: "vite", error: "the host is not connected")
    #expect(failed.title == "localhost:5173" && failed.help == "vite on port 5173 of the host. The forward did not open: the host is not connected")
}

@MainActor
private final class Bench {
    let view: PortLinksView
    let seen = Seen<PortLinksAction>()
    private var window: NSWindow?

    init(_ links: [PortLink]) {
        view = PortLinksView(links: links)
        view.onAction = { [seen] in seen.actions.append($0) }
        window = host(view, size: NSSize(width: max(1, view.intrinsicContentSize.width), height: Look.chipHeight))
    }

    func set(_ links: [PortLink]) {
        view.links = links
        view.frame.size = NSSize(width: max(1, view.intrinsicContentSize.width), height: Look.chipHeight)
        view.layoutSubtreeIfNeeded()
    }
}

@MainActor @Test func a33b_theLinksOfAWorkspace() throws {
    let links = [PortLink(port: 3000, command: "node", localPort: 3000), PortLink(port: 5173, command: "vite"), PortLink(port: 8080, isOpening: true)]
    let bench = Bench(links)
    let view = bench.view
    #expect(shownText(find(view, PortLinksID.link(3000))).contains("localhost:3000") && shownText(find(view, PortLinksID.link(5173))).contains("localhost:5173"))
    #expect(find(view, PortLinksID.link(5173))?.toolTip == "vite on port 5173 of the host.")
    #expect(isOn(view, PortLinksID.link(3000)) && isOn(view, PortLinksID.link(5173)) && isShown(view, PortLinksID.link(8080)) && !isOn(view, PortLinksID.link(8080)))
    #expect(!isShown(view, PortLinksID.more))
    let first = try #require(find(view, PortLinksID.link(3000))).frame
    let second = try #require(find(view, PortLinksID.link(5173))).frame
    let third = try #require(find(view, PortLinksID.link(8080))).frame
    #expect(first.minX <= 0.5 && abs(first.height - Look.chipHeight) <= 0.5 && abs(second.minX - first.maxX - Look.chipGap) <= 0.5 && abs(view.intrinsicContentSize.width - third.maxX) <= 0.5)
    let title = ("localhost:5173" as NSString).size(withAttributes: [.font: Theme.Font.mono(Look.chipSize)]).width
    #expect(abs(second.width - (title + 2 * Look.chipPaddingX)) <= 2.5 && first.width > second.width + 8, "an open forward has its dot")
    #expect(cutLabels(view).isEmpty)

    #expect(press(view, PortLinksID.link(5173)) && press(view, PortLinksID.link(3000)) && !press(view, PortLinksID.link(8080)))
    #expect(bench.seen.actions == [.open(port: 5173), .open(port: 3000)] && view.links == links)

    // "Stop forwarding" only for an open forward.
    let openMenu = try #require(find(view, PortLinksID.link(3000))?.menu)
    #expect(openMenu.items.map(\.title) == ["Stop forwarding"] && openMenu.items[0].isEnabled)
    openMenu.performActionForItem(at: 0)
    #expect(bench.seen.actions.last == .close(port: 3000))
    #expect(find(view, PortLinksID.link(5173))?.menu?.items.first?.isEnabled == false)

    let (page, size) = blackPage(view, size: NSSize(width: view.intrinsicContentSize.width, height: Look.chipHeight), inset: 12)
    let png = try shoot(page, size: size, as: "a33b-ports.png")
    #expect(pixelCount(in: png, near: Theme.Color.add, tolerance: 12) > 10, "the dot of the open forward")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 12 + second.minX + 3, y: 12 + Look.chipHeight / 2)), Theme.Color.raised))
}

@MainActor @Test func a33b_manyPortsAndNone() throws {
    let bench = Bench((0..<6).map { PortLink(port: UInt16(3000 + $0)) })
    let view = bench.view
    #expect(findAll(view, prefix: "ports.link.").filter { !$0.isHidden }.count == 3 && PortLinksView.shown == 3)
    #expect(shownText(find(view, PortLinksID.more)).contains("+3") && !isOn(view, PortLinksID.more))
    #expect(find(view, PortLinksID.more)?.toolTip == "localhost:3003, localhost:3004, localhost:3005")
    let more = try #require(find(view, PortLinksID.more)).frame
    #expect(abs(view.intrinsicContentSize.width - more.maxX) <= 0.5)

    bench.set([PortLink(port: 3000, error: "no free port")])
    #expect(isOn(view, PortLinksID.link(3000)) && !isShown(view, PortLinksID.more), "a failed forward can be tried again")
    bench.set([])
    #expect(view.intrinsicContentSize.width == 0 && findAll(view, prefix: "ports.").allSatisfy { $0.isHidden })
    #expect(bench.seen.actions.isEmpty)
}
