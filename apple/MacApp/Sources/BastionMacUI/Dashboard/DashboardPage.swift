import SwiftUI

// Card A955. The pages of the Dashboard tab: the web's `dashboardPages`
// (testing-ui/app/dashboard/index.tsx), each described once in its own file
// under `Pages/` (`Dashboard<Name>Page.swift`), which the card that builds it
// owns, as the Settings pages do (card A931). Until its card, a page is the
// web's "This page is being built" with its words (pages/building.tsx).

/// A page of the Dashboard, by the web's id (`DashboardPageId`).
public enum DashboardPageID: String, CaseIterable, Sendable {
    case overview
    case needsYou = "needs-you"
    case agents, machines, tools, habits, usage, memory
    /// Card A1002 (CONTRACTS-10.md 7): the owner's ideas, and the agents' feedback. The web has no such pages: they
    /// come after its eight (`more`).
    case ideas, feedback
    /// Card A1102 (CONTRACTS-11.md 8): every talk with the voice agent, after Ideas.
    case talks
    /// Card A1802 (CONTRACTS-18.md 6.4): every Build it, from a post of X or an idea, and what it became. Last, after
    /// Feedback.
    case asks
    /// Card A3000 (CONTRACTS-30.md 10.5): the plans of Chief, built by card A3004. After every other page.
    case plans
}

/// One page: its title in the page list and the command bar, and what it draws.
struct DashboardPage: Identifiable, Sendable {
    let id: DashboardPageID
    let title: String
    /// False until its card builds it: it draws "This page is being built" (`building`).
    let isBuilt: Bool
    /// What a page not built yet will hold, in the web's words; and its mark (an SF Symbol).
    let building: (glyph: String, words: String)?
    /// The page, under the page list.
    let view: @MainActor @Sendable (DashboardModel) -> AnyView

    /// A built page.
    init(id: DashboardPageID, title: String, view: @escaping @MainActor @Sendable (DashboardModel) -> AnyView) {
        self.id = id
        self.title = title
        self.isBuilt = true
        self.building = nil
        self.view = view
    }

    /// A page not built yet: the web's "This page is being built", with what it will hold.
    init(building id: DashboardPageID, title: String, glyph: String, words: String) {
        self.id = id
        self.title = title
        self.isBuilt = false
        self.building = (glyph, words)
        self.view = { model in AnyView(DashboardBuildingPage(model: model, id: id, title: title, glyph: glyph, words: words)) }
    }

    /// Every page of the web, in its order.
    static let all: [DashboardPage] = [.overview, .needsYou, .agents, .machines, .tools, .habits, .usage, .memory]

    /// Card A1002. The pages the web does not have (CONTRACTS-10.md 7): after its eight. Card A1102: Talks after Ideas
    /// (CONTRACTS-11.md 8).
    /// Card A1802: Asks last (CONTRACTS-18.md 6.4).
    static let more: [DashboardPage] = [.ideas, .talks, .feedback, .asks]

    /// The web's pages, then the others: every page before part 30.
    static let listed: [DashboardPage] = all + more

    /// Card A3000. The pages of Chief (CONTRACTS-30.md 10.5), after every other page. A list of their own: two tests
    /// of parts 10 and 11 hold `more` and `listed` to the pages that were there before part 30.
    static let chief: [DashboardPage] = [.plans]

    /// Every page that the page list and the command bar show: `listed`, then Chief's.
    static let shown: [DashboardPage] = listed + chief

    static func of(_ id: DashboardPageID) -> DashboardPage {
        shown.first { $0.id == id } ?? .overview
    }
}
