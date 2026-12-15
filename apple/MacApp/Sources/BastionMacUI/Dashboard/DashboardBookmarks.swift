/// Several words in the strip open different views of the same saved page.
extension DashboardPageFocus {
    static let words: [Self] = DashboardPage.shown.flatMap { page in
        switch page.id {
        case .agents: [Self.page(page.id), .projects]
        case .ideas: [Self.page(page.id), .bookmarks]
        case .machines: [Self.page(page.id), .artifacts]
        default: [Self.page(page.id)]
        }
    }

    @MainActor static func selected(in model: DashboardModel) -> Self {
        if model.artifacts != nil { return .artifacts }
        if model.page == .overview, model.showingProjects { return .projects }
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
        if self == .projects {
            // Reopening the current word must keep an explicit title selection.
            if model.page != .overview { show(.overview) }
            model.showProjects()
            return
        }
        show(pageID)
        if self == .artifacts, model.page == .machines {
            let page = DashboardArtifacts(model)
            model.artifacts = page
            page.refresh()
        }
    }
}
