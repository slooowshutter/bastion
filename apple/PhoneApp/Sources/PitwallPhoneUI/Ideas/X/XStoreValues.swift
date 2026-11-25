import Foundation
import PitwallKit

// Card A1803 (CONTRACTS-18.md 7). The values of the screens, from the posts,
// the asks and the work of the ideas host: the same functions for the store
// and for the pictures.

/// The tile of a picture at a size, as the screen has it.
typealias XTile = (_ id: String, _ width: Int, _ height: Int, _ size: PhotoSize) -> IdeaPhotoTile

/// A tile with no picture yet.
func xPlainTile(_ id: String, _ width: Int, _ height: Int, _: PhotoSize) -> IdeaPhotoTile {
    IdeaPhotoTile(id: id, width: width, height: height)
}

extension XPostRow {
    /// The row of `post` at `now`, with its pictures from `tile`.
    static func of(_ post: PhoneXPost, folders: [PhoneXFolder], now: Date, calendar: Calendar = .current, tile: XTile = xPlainTile) -> XPostRow {
        let content = post.content
        let first = content.media.first ?? content.quoted?.media.first
        let names = Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return XPostRow(
            id: post.id, savedMs: post.savedMs, section: IdeasScreen.sectionTitle(post.saved, now: now, calendar: calendar),
            name: content.authorName, username: content.username, verified: content.verified,
            date: XFormat.date(content.createdAt, now: now, calendar: calendar), text: content.shown,
            avatar: content.avatarURL.map { tile(XPictureID.avatar($0), 400, 400, .thumb) },
            thumb: first.map { tile(XPictureID.shown($0), $0.width, $0.height, .thumb) }, thumbKind: first?.kind,
            mediaCount: content.media.count, quoting: content.quoted.map { "Quoting @\($0.username)" },
            folders: post.folderIDs.compactMap { names[$0] }, folderIDs: post.folderIDs, link: content.link)
    }
}

extension XPostValues {
    /// The screen of `post` at `now`.
    static func of(
        _ post: PhoneXPost, folders: [PhoneXFolder], now: Date, ready: Bool, calendar: Calendar = .current, tile: XTile = xPlainTile
    ) -> XPostValues {
        let content = post.content
        let names = Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func tiles(_ media: [XPostContent.Media]) -> [IdeaPhotoTile] {
            media.map { tile(XPictureID.shown($0), $0.width, $0.height, .large) }
        }
        return XPostValues(
            post: content, avatar: content.avatarURL.map { tile(XPictureID.avatar($0), 400, 400, .thumb) }, media: tiles(content.media),
            quotedAvatar: content.quoted?.avatarURL.map { tile(XPictureID.avatar($0), 400, 400, .thumb) },
            quotedMedia: tiles(content.quoted?.media ?? []), posted: XFormat.posted(content.createdAt, calendar: calendar),
            saved: "Saved " + IdeaValues.date(post.saved, now: now, calendar: calendar),
            folders: post.folderIDs.compactMap { names[$0] }, quotedDate: XFormat.date(content.quoted?.createdAt, now: now, calendar: calendar),
            ready: ready)
    }
}

extension BuildItChoices {
    /// The git projects of `work` by name, and its agents in the order of
    /// the menus (the default first), with the last used picked when the
    /// host still has them.
    static func of(_ work: WorkState, host: String, ready: Bool, lastProject: String?, lastAgent: String?) -> BuildItChoices {
        let projects = work.projects
            .filter { $0.kind == .git }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { BuildChoice(id: $0.projectID, name: $0.name) }
        var agents = AgentChoices.ordered(work.agents).map { BuildChoice(id: $0.agentID, name: $0.name.isEmpty ? $0.agentID : $0.name) }
        // A host that lists no agent starts its default one.
        if agents.isEmpty { agents = [BuildChoice(id: "", name: "Default agent")] }
        return BuildItChoices(
            projects: projects, agents: agents,
            project: projects.first { $0.id == lastProject }?.id ?? projects.first?.id ?? "",
            agent: agents.first { $0.id == lastAgent }?.id ?? agents[0].id, host: host, ready: ready)
    }
}

extension AskRow {
    /// The asks by day, newest first, with the names of their project,
    /// agent and workspace as `work` has them.
    static func sections(_ asks: [PWAsk], work: WorkState, now: Date, calendar: Calendar = .current) -> [AskSection] {
        let projects = Dictionary(work.projects.map { ($0.projectID, $0.name) }, uniquingKeysWith: { first, _ in first })
        let agents = AgentChoices.ordered(work.agents)
        let spaces = Dictionary(work.workspaces.map { ($0.workspaceID, $0) }, uniquingKeysWith: { first, _ in first })
        var sections: [AskSection] = []
        for ask in asks.sorted(by: { $0.createdMs != $1.createdMs ? $0.createdMs > $1.createdMs : $0.askID > $1.askID }) {
            let created = Date(timeIntervalSince1970: Double(ask.createdMs) / 1000)
            let agent = ask.agent.isEmpty ? agents.first : agents.first { $0.agentID == ask.agent }
            let state: AskState
            switch ask.state {
            case "started":
                let space = spaces[ask.workspaceID]
                state = .started(workspace: space.map { $0.name.isEmpty ? $0.branch : $0.name } ?? "")
            case "failed": state = .failed(ask.problem.isEmpty ? "No cause was given." : ask.problem)
            default: state = .starting
            }
            let row = AskRow(
                id: ask.askID, fromPost: ask.door == "x_post", title: ask.sourceTitle,
                project: projects[ask.projectID] ?? "A project no longer on your Mac",
                agent: agent.map { $0.name.isEmpty ? $0.agentID : $0.name } ?? (ask.agent.isEmpty ? "Default agent" : ask.agent),
                note: ask.note, device: ask.deviceName,
                age: PhoneFormat.age(seconds: max(0, Int(now.timeIntervalSince(created)))), state: state, workspaceID: ask.workspaceID)
            let title = IdeasScreen.sectionTitle(created, now: now, calendar: calendar)
            if sections.last?.title == title {
                sections[sections.count - 1].rows.append(row)
            } else {
                sections.append(AskSection(title: title, rows: [row]))
            }
        }
        return sections
    }
}

extension XStore {
    /// The tile of the store's cache.
    var cachedTile: XTile {
        { [self] id, width, height, size in tile(id, width: width, height: height, size) }
    }

    /// The screen of one listed post, or nil when the list has it no more.
    func values(ofPost postID: String, now: Date) -> XPostValues? {
        post(postID).map { XPostValues.of($0, folders: folders, now: now, ready: host.isReady(), tile: cachedTile) }
    }

    /// Puts the posts, the folders, the line of the sync, the asks and the
    /// choices of Build it into the values of the Ideas tab.
    func fill(_ values: inout IdeasValues, now: Date) {
        let tile = cachedTile
        values.posts = posts.map { XPostRow.of($0, folders: folders, now: now, tile: tile) }
        values.morePosts = more
        values.moreFailure = moreFailure
        values.folders = folders
        values.postCount = Int(account?.postCount ?? 0)
        values.xLine = line
        values.postsNote = olderHost ? nil : IdeasScreen.note(list: list, hostReady: host.isReady(), hostName: host.name())
        values.asks = AskRow.sections(asks, work: host.work(), now: now)
        values.asksNote = olderHost ? nil : IdeasScreen.note(list: asksList, hostReady: host.isReady(), hostName: host.name())
        values.asksOlderHost = olderHost
        values.build = buildChoices
        values.asksRequest = asksRequest
    }
}

extension XStore {
    /// A post that the list has no more.
    nonisolated static let postGone = "This post is not on this phone any more. Pull the list of ideas to refresh it."

    /// What the Ideas tab does with the posts and the asks of this store.
    func fill(_ actions: inout IdeasActions) {
        actions.loadPicture = { [self] in await pictures.load($0, .thumb) }
        actions.morePosts = { [self] in await loadMore() }
        actions.refreshAsks = { [self] in await refreshAsks() }
        actions.startBuild = { [self] request, askID in try await startBuild(request, askID: askID) }
    }

    /// What the screen of a post does on this store.
    func postActions(back: @escaping @MainActor @Sendable () -> Void, showAsks: @escaping @MainActor @Sendable () -> Void) -> XPostActions {
        XPostActions(
            back: back, load: { [self] id, size in await pictures.load(id, size) }, videoFile: { [self] in try await videoFile($0) },
            startBuild: { [self] request, askID in try await startBuild(request, askID: askID) }, showAsks: showAsks,
            fullTile: { [self] tile in self.tile(tile.id, width: tile.width, height: tile.height, .full) })
    }
}
