/// Bookmarks and Ideas have separate positions in the strip but share the
/// same saved page, selection, and host subscriptions.
extension DashboardPageFocus {
    static let words: [Self] = DashboardPage.shown.flatMap { page in
        page.id == .ideas ? [Self.page(page.id), .bookmarks] : [Self.page(page.id)]
    }

    @MainActor static func selected(in model: DashboardModel) -> Self {
        if model.page == .ideas, DashboardIdeas.existing(model)?.kind == .x { return .bookmarks }
        return .page(model.page)
    }

    /// Keep a focused word inert until an explicit activation. Only the
    /// existing Ideas view owns the normal on-appear and forward refresh.
    @MainActor func open(in model: DashboardModel, show: (DashboardPageID) -> Void) {
        guard let pageID else { return }
        let current = DashboardIdeas.existing(model)
        if current?.newIdea != nil {
            // A retained draft can be revisited, never replaced by a filter change.
            if self == .page(.ideas) { show(.ideas) }
            return
        }
        if self == .bookmarks || (pageID == .ideas && current?.kind == .x) {
            let ideas = DashboardIdeas.of(model)
            if !ideas.query.isEmpty { ideas.search("") }
            if let x = ideas.x, x.syncs.values.contains(.running) {
                x.choose(DashboardXFilter())
            } else {
                ideas.x?.clearFiltersForBookmarks()
            }
            ideas.show(kind: self == .bookmarks ? .x : .all)
        }
        show(pageID)
    }
}
