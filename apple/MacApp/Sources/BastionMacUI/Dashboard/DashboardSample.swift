import AppKit
import BastionKit

// Card A955. The Dashboard of the fixture window (`BastionApp --fixture`): the
// fixture's own data, at the fixture's moment (2:23 PM on 12 November 2026, in
// UTC, as its chats and its archive are pinned), so a picture is the same on
// every Mac and on every day.

extension DockWindowController {
    /// The fixture's moment.
    static let dashboardSampleNow = Date(timeIntervalSince1970: 1_794_493_380)

    /// Gives the fixture window its Dashboard, at the fixture's moment.
    public func attachDashboardSample() {
        attachDashboard()
        guard let model = dashboard?.model else { return }
        // Card A974: chosen here, never inferred: the pages show the fixture's sample.
        model.isFixture = true
        model.clock = { Self.dashboardSampleNow }
        model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        // Card A1002: the ideas and feedback of a host in memory, read at once, so the first picture shows them.
        // Card A1102: its talks too.
        let sample = DashboardTalksSampleHost.fixture()
        // Card A3000: the nine commands of Chief, by the fixture's Chief once `--chief` turned its sample on.
        DashboardCommands.register(.sample(sample, chief: chiefSample, hosts: { [weak work = self.work] in work?.hosts() ?? [] }), for: model)
        let ideas = DashboardIdeas.of(model)
        ideas.refresh()
        if let front = ideas.front { ideas.read(front.id) }
        DashboardFeedback.of(model).refresh()
        let talks = DashboardTalks.of(model)
        talks.refresh()
        if let front = talks.front { talks.read(front.id) }
    }

    /// `--dashboard [page]`: the Dashboard's tab on `page` (an id of the web's page list; Overview else),
    /// filling the window as a picture of the tab shows it.
    public func showDashboardSample(_ page: String?) {
        attachDashboardSample()
        openDashboard(page: page.flatMap(DashboardPageID.init(rawValue:)) ?? .overview, alone: true)
    }

    /// Part 22, card A2206. `--home [page]`: Home on `page` (Overview else), beside the Sidebar.
    public func showHomeSample(_ page: String?) {
        attachDashboardSample()
        home.show(page: page.flatMap(DashboardPageID.init(rawValue:)) ?? .overview)
    }
}
