import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a3228Feed(_ next: String? = "next: allow `npm run check` on Home Mac") throws -> WorkspaceFeed {
    let now = WorkspaceStages.ms(.now)
    let project = BNProject.with { $0.projectID = "p"; $0.name = "Bastion" }
    let space = BNWorkspace.with {
        $0.workspaceID = "w"; $0.projectID = "p"; $0.state = .ready
        $0.name = "Weekly sales"; $0.createdMs = now
    }
    var work = WorkState()
    work.projects = [project]
    work.workspaces = [space]
    work.chats = ["a", "b", "c"].map { id in
        .with {
            $0.chatID = id; $0.workspaceID = "w"; $0.agent = "codex"
            $0.title = "Handle a missing price in the chart"; $0.createdMs = now
        }
    }
    if let next {
        work.progress["w"] = .with {
            $0.workspaceID = "w"; $0.stage = .inReview; $0.waitsOn = .you
            $0.next = next; $0.updatedMs = now; $0.linesAdded = 30; $0.linesRemoved = 14
        }
    }
    let host = WorkHost(chip: HostChip(id: "desk", name: "Home Mac", shortName: "Home", colorHex: ""), work: work)
    let selected = WorkSelection(hostID: "desk", workspace: space, project: project)
    let agents = ["a", "b"].map { id in
        DashboardAgent(id: id, hostID: "desk", workspaceID: "w", name: "Weekly sales", model: "", task: "",
                       status: id == "a" ? .needsYou : .running)
    }
    return try #require(WorkspaceFeed(selection: selected, hosts: [host], agents: agents))
}

@MainActor @Test func a3228_duplicateChatNamesUseRealStatusWhenKnown() throws {
    let feed = try a3228Feed()
    let day = try #require(feed.laneDays().first)
    let chats = day.lanes.filter { $0.id != nil }
    try #require(chats.count == 3)
    #expect(Set(chats.map(\.title)).count == 1)
    #expect(chats.map(\.status) == [.needsYou, .running, nil])
    #expect(Set(chats.map(\.caption)).count == 3)
    #expect(chats[2].caption == chats[2].title)
    #expect(chats.flatMap(\.events).compactMap(\.agent).map(\.id) == ["a", "b"])
}

@MainActor @Test func a3228_onlyCodeMarksFormatCommandsAndNoLinksSurvive() throws {
    let look = DashboardLook(Theme.style)
    let raw = "next: allow `echo [here](https://example.com)` then `npm test` for [this](file:///path)"
    let text = try #require(WorkspaceTimeline.guidance(raw, look: look))
    #expect(String(text.characters) == "allow echo [here](https://example.com) then npm test for [this](file:///path)")
    let code = text.runs.compactMap { run in
        run.swiftUI.font == nil ? nil : String(text[run.range].characters)
    }
    #expect(code == ["echo [here](https://example.com)", "npm test"])
    let linked = text.runs.contains { $0.link != nil }
    #expect(!linked)
    for plain in ["[check](https://example.com)", "run `unfinished", "test your chart"] {
        #expect(WorkspaceTimeline.guidance(plain, look: look) == AttributedString(plain))
    }
    #expect(WorkspaceTimeline.guidance("next:  ", look: look) == nil)
    #expect(WorkspaceTimeline.guidance("", look: look) == nil)
}

@MainActor
private func a3228Frames(_ root: NSView) -> [String: CGRect] {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    root.layoutSubtreeIfNeeded()
    var frames: [String: CGRect] = [:]
    var stack: [AnyObject] = [root]
    while let node = stack.popLast() {
        if let id = node.accessibilityIdentifier?() ?? nil, id.hasPrefix("feed.") {
            frames[id] = node.accessibilityFrame?()
        }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return frames
}

@MainActor @Test func a3228_allViewsShowRealGuidanceAndWideLanesGiveTitlesMoreRoom() throws {
    let feed = try a3228Feed()
    var widths: [CGFloat] = []
    for layout in WorkspaceFeed.Layout.allCases {
        for width in layout == .lanes ? [320, 820] : [320] {
            let view = NSHostingView(rootView: WorkspaceTimeline(feed: feed, show: { _ in }, openTest: { _ in }, live: false, layout: layout))
            let size = NSSize(width: width, height: 860)
            let window = host(view, size: size)
            defer { window.close() }
            let png = try Snapshotter.png(of: view, size: size, scale: 1)
            Attachment.record(png, named: "a3228-\(layout.rawValue)-\(width).png")
            let frames = a3228Frames(view)
            #expect(frames["feed.stage"] != nil && frames["feed.waits"] != nil && frames["feed.next"] != nil)
            if layout == .lanes {
                let frame = try #require(frames["feed.lane.chat.a"])
                widths.append(frame.width)
                #expect(frames["feed.mark.start/a"] != nil && frames["feed.open.start/a"] != nil)
            }
        }
    }
    #expect(widths[1] > widths[0])
    for next in [String?.none, ""] {
        let view = NSHostingView(rootView: WorkspaceTimeline(feed: try a3228Feed(next), show: { _ in }, needsYou: {}))
        let window = host(view, size: NSSize(width: 320, height: 720))
        defer { window.close() }
        let frames = a3228Frames(view)
        #expect(frames["feed.next"] == nil)
        #expect((frames["feed.stage"] != nil) == (next != nil))
    }
}
