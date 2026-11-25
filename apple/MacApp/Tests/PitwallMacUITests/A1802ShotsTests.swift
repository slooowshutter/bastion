import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A1802 (CONTRACTS-18.md 6.2 to 6.4): the pictures, from the
// fixture's host in memory (`DashboardXSampleHost`), drawn off the screen
// into /tmp/a1802-shots: the list of ideas and posts together, a post with
// four photos, a video, a long post, a post quoting another, the sheet of
// Build it, and the Asks page, wide and narrow.

private let a1802Shots = URL(fileURLWithPath: "/tmp/a1802-shots", isDirectory: true)

/// The fixture's window with its Dashboard on the Ideas page, drawn once: the page read the posts and synced X as it
/// came; then every picture of every post read.
@MainActor
private func a1802Fixture(size: NSSize = NSSize(width: 1280, height: 860)) async throws -> (DockWindowController, DashboardController) {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    let dashboard = try #require(window.dashboard)
    dashboard.model.refresh()
    window.window?.setContentSize(size)
    window.openDashboard(page: .ideas, alone: true)
    dashboard.view.layoutSubtreeIfNeeded()
    _ = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
    let x = DashboardX.of(dashboard.model)
    #expect(x.asked, "the page read the posts as it came")
    let media = DashboardXMedia.of(dashboard.model)
    for row in x.rows {
        for medium in row.content.media + (row.content.quoted?.media ?? []) { media.want(medium, of: row) }
    }
    try await a35Until("the pictures drawn") { !media.isBusy }
    return (window, dashboard)
}

/// The Dashboard of `window` on `page` at `size`, as a PNG in the shots' folder; the share of its pixels that are not
/// the tab's background.
@MainActor
private func a1802Draw(_ window: DockWindowController, _ dashboard: DashboardController, _ page: DashboardPageID, size: NSSize, name: String) async throws
    -> Double
{
    window.window?.setContentSize(size)
    // The tab is open already: a page shown, not the tab brought forward again (which reads and syncs anew).
    dashboard.model.page = page
    dashboard.view.layoutSubtreeIfNeeded()
    // Drawn twice: what the first drawing asked for (a list, a large picture, drawn off the main thread) is in the second.
    _ = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
    let media = DashboardXMedia.of(dashboard.model)
    try await a35Until("the large pictures drawn") { !media.isBusy }
    let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
    try FileManager.default.createDirectory(at: a1802Shots, withIntermediateDirectories: true)
    try png.write(to: a1802Shots.appendingPathComponent(name))
    return inkShare(of: png, background: dashboard.model.look.tokens.work.color())
}

@MainActor @Test func a1802_shotsOfTheIdeasPageFromTheFixture() async throws {
    let (window, dashboard) = try await a1802Fixture()
    defer { withExtendedLifetime(window) {} }
    let model = dashboard.model
    let ideas = DashboardIdeas.of(model)
    let x = DashboardX.of(model)
    #expect(x.rows.count == 7 && x.line == .newPosts(2), "the first sync brings the two newest")

    // The mixed list: the digest idea in front, posts and ideas together.
    #expect(try await a1802Draw(window, dashboard, .ideas, size: NSSize(width: 1280, height: 860), name: "mixed-list.png") > 0.05)
    #expect(try await a1802Draw(window, dashboard, .ideas, size: NSSize(width: 760, height: 900), name: "mixed-list-narrow.png") > 0.05)

    // Each kind of post in front.
    let shots: [(String, String)] = [
        ("2124118306529101824", "post-four-photos.png"), ("2124099901234567890", "post-video.png"), ("2124050001112223334", "post-long.png"),
        ("2124201234500000001", "post-quote.png"), ("2124160442118455296", "post-one-photo.png"), ("2124088790011223344", "post-gif.png"),
    ]
    for (id, name) in shots {
        ideas.pickPost(DashboardRowKey(hostID: Fixture.workHostID, id: id))
        #expect(try await a1802Draw(window, dashboard, .ideas, size: NSSize(width: 1280, height: 900), name: name) > 0.05, "\(name)")
    }

    // Only the posts, of one folder.
    ideas.show(folder: "1590000000000000001")
    #expect(try await a1802Draw(window, dashboard, .ideas, size: NSSize(width: 1280, height: 860), name: "folder.png") > 0.05)
    ideas.show(kind: .all)

    // The Asks page.
    #expect(try await a1802Draw(window, dashboard, .asks, size: NSSize(width: 1280, height: 720), name: "asks.png") > 0.03)
    #expect(try await a1802Draw(window, dashboard, .asks, size: NSSize(width: 760, height: 900), name: "asks-narrow.png") > 0.03)
}

@MainActor @Test func a1802_shotOfTheBuildItSheet() async throws {
    let (window, dashboard) = try await a1802Fixture()
    defer { withExtendedLifetime(window) {} }
    let model = dashboard.model
    let x = DashboardX.of(model)
    let asks = DashboardAsks.of(model)
    let row = try #require(x.row(DashboardRowKey(hostID: Fixture.workHostID, id: "2124050001112223334")))
    var draft = asks.draft(for: .post(row))
    draft.note = "Split the work into cards that own their files, and run the gate on a 30-minute train."
    let view = NSHostingView(rootView: DashboardBuildSheet(look: model.look, draft: draft, hostName: "Home Mac") { _ in })
    let size = view.fittingSize
    let hosted = host(view, size: size)
    let png = try Snapshotter.png(of: view, size: size)
    hosted.close()
    try FileManager.default.createDirectory(at: a1802Shots, withIntermediateDirectories: true)
    try png.write(to: a1802Shots.appendingPathComponent("build-it-sheet.png"))
    #expect(inkShare(of: png, background: model.look.tokens.work.color()) > 0.05)
}
