import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3650_shareUsesOnlyTheShownRevisionOnTheSelectedMac() throws {
    let hosts = A1802Hosts()
    let model = a1802Model(hosts)
    model.page = .ideas
    let ideas = DashboardIdeas.of(model)
    var home = a1802Idea("same", "Walk", minutesAgo: 1, body: "• Trails")
    home.summary = "Local routes."
    home.url = "https://example.org/routes"
    home.transcript = "Owner: A separate conversation"
    home.talkID = "private-talk"
    home.photos = [.with { $0.photoID = "photo" }]
    let work = a1802Idea("same", "Lunch", minutesAgo: 2, body: " ")
    ideas.refresh()
    try hosts.answerLast("home", a1802Ideas([home]), isListIdeasA1802)
    try hosts.answerLast("work", a1802Ideas([work]), isListIdeasA1802)
    let original = try #require(ideas.front)
    let count = hosts.sent.count
    #expect(ideas.shareText(of: original) == "Walk\n\n• Trails\n\nLocal routes.\n\nhttps://example.org/routes")
    let other = try #require(ideas.rows.first { $0.id.hostID == "work" })
    ideas.pick(other.id)
    #expect(ideas.shareText(of: original) == nil)
    #expect(ideas.shareText(of: other) == "Lunch")
    try #require(ideas.beginNewIdea(prefill: "An unsaved thought"))
    #expect(ideas.shareText(of: other) == nil)
    ideas.cancelNewIdea(try #require(ideas.newIdea))
    #expect(hosts.sent.count == count)
    ideas.pick(original.id)
    ideas.refresh()
    #expect(ideas.shareText(of: original) == nil)
    home.title = "Hike"
    home.editedMs = a1802NowMs
    try hosts.answerLast("home", a1802Ideas([home]), isListIdeasA1802)
    #expect(ideas.shareText(of: original) == nil)
    let fresh = try #require(ideas.front)
    #expect(ideas.shareText(of: fresh)?.hasPrefix("Hike\n") == true)
    hosts.ready.remove("home")
    #expect(ideas.shareText(of: fresh) == nil)
}

@MainActor @Test func a3650_shareLeavesOutUnshownAndUnsafeLinksAndMarksHiddenCharacters() throws {
    let hosts = A1802Hosts()
    hosts.ready = ["home"]
    let model = a1802Model(hosts)
    model.page = .ideas
    let ideas = DashboardIdeas.of(model)
    var idea = a1802Idea("a", "Walk", minutesAgo: 1, body: "East\u{202E}West")
    for link in ["file:///tmp/route", "not a link", "https://reader@example.org/route", "https://example.org/x#private", "https://example.org/%0A"] {
        idea.url = link
        ideas.refresh()
        try hosts.answerLast("home", a1802Ideas([idea]), isListIdeasA1802)
        let current = try #require(ideas.front)
        #expect(ideas.shareText(of: current) == "Walk\n\nEast⟨U+202E⟩West")
    }
}

@MainActor private func a3650Header(_ view: NSView) -> Set<String> {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: prior), with: key) }
    view.layoutSubtreeIfNeeded()
    var names = Set<String>()
    var stack: [AnyObject] = [view]
    while let node = stack.popLast() {
        if let name = node.accessibilityLabel?() { names.insert(name) }
        if let name = node.accessibilityTitle?() { names.insert(name) }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return names
}

@MainActor @Test func a3650_nativeShareIsAvailableBesideBuildItInBothLayoutsWithoutSharing() async throws {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { window.close() }
    window.attachDashboardSample()
    let dashboard = try #require(window.dashboard)
    let ideas = DashboardIdeas.of(dashboard.model)
    ideas.show(kind: .ideas)
    for (width, layout) in [(720, PageLayout.classic), (1280, .notion)] {
        dashboard.model.layout = { layout }
        window.window?.setContentSize(NSSize(width: width, height: 900))
        window.openDashboard(page: .ideas, alone: true)
        try await a35Until("Share and Build it in the displayed idea header") {
            let names = a3650Header(dashboard.view)
            return names.contains("Share idea") && names.contains("Build it")
        }
        let image = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size, scale: 1)
        Attachment.record(image, named: "a3650-\(layout.rawValue).png")
        #expect(inkShare(of: image, background: dashboard.model.look.tokens.work.color()) > 0.02)
    }
}
