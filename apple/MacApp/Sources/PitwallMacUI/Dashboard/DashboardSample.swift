import AppKit
import PitwallKit

// Card A955. The Dashboard of the fixture window (`PitwallApp --fixture`): the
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
    }

    /// `--dashboard [page]`: the Dashboard's tab on `page` (an id of the web's page list; Overview else),
    /// filling the window as a picture of the tab shows it.
    public func showDashboardSample(_ page: String?) {
        attachDashboardSample()
        openDashboard(page: page.flatMap(DashboardPageID.init(rawValue:)) ?? .overview, alone: true)
    }
}
