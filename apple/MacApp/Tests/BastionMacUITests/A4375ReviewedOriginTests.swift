import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4375_newOriginRequiresReviewEvenIfTheProjectIsUnchanged() throws {
    let hosts = A1802Hosts()
    let (page, _) = try a1802Read(hosts, posts: [], ideas: [a1802Idea("id", "Notes", minutesAgo: 1)])
    let model = try #require(hosts.model)
    model.registeredApp = { nil }
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    let source = DashboardIdeasItem.idea(try #require(page.rows.first))
    var work = WorkState()
    work.projects = [.with {
        $0.projectID = "notes"
        $0.kind = .git
        $0.name = "Notes"
        $0.originURL = "https://example.invalid/café"
    }]
    hosts.works["home"] = work
    let original = asks.draft(for: source)
    hosts.sent = []
    for origin in ["https://example.invalid/cafe\u{301}", "https://example.invalid/other", ""] {
        hosts.works["home"]?.projects[0].originURL = origin
        asks.start(original)
        #expect(hosts.sent.isEmpty)
        #expect(asks.defaults.string(forKey: DashboardAsks.projectKey("home")) == nil)
    }
    let fresh = asks.draft(for: source)
    asks.start(fresh)
    let starts: [BNStartBuild] = hosts.commands { if case .startBuild(let start) = $0 { start } else { nil } }.map(\.value)
    #expect(starts.map(\.askID) == [fresh.askID])
}
