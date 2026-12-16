import SwiftUI
import Testing
@testable import BastionKit

private typealias FamilyReader68 = WorkspaceFamilyReader<UUID>

@MainActor private final class Family68 {
    let host = BastionID.make()
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = BastionID.make()
        $0.createdMs = 1
        $0.state = .ready
    }
    let interval: Range<UInt64> = 100..<200
    var chats = [BNChat]()
    let visit = UUID()
    var reads = 0

    init() {
        @MainActor func chat(_ created: UInt64, parent: String = "") -> BNChat {
            .with {
                $0.workspaceID = workspace.workspaceID
                $0.chatID = BastionID.make()
                $0.parentChatID = parent
                $0.createdMs = created
                $0.state = .idle
                $0.model = "configured"
                $0.title = "Worker"
            }
        }
        for n: UInt64 in [10, 30, 50] {
            let root = chat(n)
            let helper = chat(n + 1, parent: root.chatID)
            chats += [root, helper, chat(n + 2, parent: helper.chatID)]
        }
    }

    var root: String { chats[0].chatID }
    var scope: FamilyReader68.Scope {
        .init(visit: visit, host: Data(host.utf8), interval: interval, workspace: workspace.workspaceID)
    }

    var branches: WorkspaceUsageBranches {
        let rows = WorkspaceUsageTask.rows(workspaceID: workspace.workspaceID, interval: interval, chats: chats, running: [])
        return WorkspaceUsageBranches(rows: rows, chats: chats)
    }

    func request(_ id: String) -> AgentBranchReport.Request? {
        guard let root = chats.first(where: { $0.chatID == id }) else { return nil }
        return .init(root: root, chats: chats, workspace: workspace, interval: interval)
    }

    func report(_ request: AgentBranchReport.Request, on other: String? = nil) throws -> AgentBranchReport {
        @MainActor func row(_ id: String, tokens: UInt64, priced: Bool) -> BNUsageRow {
            .with {
                $0.chatID = id
                $0.turnID = "turn"
                $0.keys = [workspace.workspaceID, id + "/turn", "completed", priced ? "reported" : "missing", "reported"]
                $0.costReportedUsd = priced ? 0.25 : 0
                $0.turns = 1
                $0.tsMs = 140
                $0.durationMs = 12
                $0.inputNew.value = tokens
                $0.inputNew.reported = 1
                $0.cacheRead.reported = 1
                $0.cacheWrite.reported = 1
                $0.output.reported = 1
                $0.reasoning.reported = 1
            }
        }
        let rows = [row(root, tokens: 4, priced: true), row(chats[1].chatID, tokens: 7, priced: false)]
        return try #require(AgentBranchReport(.with { $0.rows = rows }, request: request, hostID: other ?? host))
    }
}

@MainActor @Test func a4568_oneReadShowsOwnTotalsForEachMemberAndLeavesSingleTurnsOpen() async throws {
    let f = Family68()
    let family = FamilyReader68()
    let single = WorkspaceUsageTurnsReader<UUID>()
    let source = WorkspaceFamilyRead(prepare: f.request, read: { request in
        f.reads += 1
        return try f.report(request)
    })
    let rows = f.branches.members
    single.open(rows[1].task.request, in: f.scope, current: { _ in true }) { request in
        try #require(AgentTurnReport(.init(), request: request, hostID: f.host))
    }
    let singleTask = try #require(single.task)
    await singleTask.value
    let revision = family.revision
    for _ in 0..<2 {
        family.open(f.root, in: f.scope, branches: f.branches, source: source, revision: revision)
    }
    family.open(f.root, in: f.scope, branches: f.branches, source: source, revision: family.revision)
    let task = try #require(family.task)
    await task.value
    let shown = try #require(family.shown(in: f.scope, branches: f.branches, folded: [], source: source))
    #expect(f.reads == 1)
    #expect(shown.summary(for: rows[0]) == "1 reported turn this period · Agent time 12 ms · Cost $0.25 · 4 reported tokens")
    #expect(shown.summary(for: rows[1]) == "1 reported turn this period · Agent time 12 ms · Cost not reported · 7 reported tokens")
    #expect(shown.summary(for: rows[2]) == "No turns reported this period.")
    #expect(shown.summary(for: rows[3]) == nil)
    #expect(family.shown(in: f.scope, branches: f.branches, folded: [f.root], source: source) == nil)
    #expect(family.shown(in: f.scope, branches: f.branches, folded: [], source: nil) == nil)
    let next = FamilyReader68.Scope(visit: UUID(), host: f.scope.host, interval: f.interval, workspace: f.scope.workspace)
    #expect(family.shown(in: next, branches: f.branches, folded: [], source: source) == nil)
    f.chats[2].lastSeq += 1
    #expect(family.shown(in: f.scope, branches: f.branches, folded: [], source: source) == nil)
    family.close()
    #expect(single.selection?.request == rows[1].task.request)
}

@MainActor @Test func a4568_changedMemberDuringReadAndDismissedScopesDiscardReplies() async throws {
    let f = Family68()
    let family = FamilyReader68()
    let source = WorkspaceFamilyRead(prepare: f.request, read: { request in
        f.reads += 1
        let value = try f.report(request)
        await Task.yield()
        f.chats[1].lastSeq += 1
        return value
    })
    family.open(f.root, in: f.scope, branches: f.branches, source: source, revision: family.revision)
    let first = try #require(family.task)
    await first.value
    #expect(family.selection == nil && f.reads == 1)
    family.open(f.root, in: f.scope, branches: f.branches, source: source, revision: family.revision)
    let next = try #require(family.task)
    family.close()
    await next.value
    #expect(next.isCancelled && family.selection == nil && f.reads == 1)
}

@MainActor @Test func a4568_wrongMacOrIncompleteFamilyShowsNoTotalsAndAllowsRetry() async throws {
    let f = Family68()
    let family = FamilyReader68()
    let branches = f.branches
    let source = WorkspaceFamilyRead(prepare: f.request, read: { request in
        f.reads += 1
        if f.reads == 1 { throw CommandError(code: .failedPrecondition, message: "Private") }
        return try f.report(request, on: f.reads == 2 ? BastionID.make() : f.host)
    })
    let before = f.chats
    f.chats[2].parentChatID = f.root
    family.open(f.root, in: f.scope, branches: branches, source: source, revision: family.revision)
    #expect(family.task == nil && f.reads == 0)
    f.chats = before
    for _ in 0..<2 {
        family.open(f.root, in: f.scope, branches: branches, source: source, revision: family.revision)
        let task = try #require(family.task)
        await task.value
        let shown = try #require(family.shown(in: f.scope, branches: branches, folded: [], source: source))
        guard case .unavailable = shown.phase else { Issue.record("Expected unconfirmed family"); return }
        #expect(shown.summary(for: branches.members[0]) == nil)
    }
    family.open(f.root, in: f.scope, branches: branches, source: source, revision: family.revision)
    let task = try #require(family.task)
    await task.value
    #expect(family.selection?.summary(for: branches.members[0]) != nil)
}

@MainActor @Test func a4568_foldingNavigationAndRenderingNeverPrepareOrRead() throws {
    let f = Family68()
    let branches = f.branches
    let third = f.chats[6].chatID
    #expect(branches.initiallyFolded == [third])
    #expect(branches.move(.rightArrow, from: third, folded: branches.initiallyFolded) == .fold(third, false))
    #expect(branches.move(.leftArrow, from: f.chats[1].chatID, folded: []) == .focus(f.root))
    let source = WorkspaceFamilyRead(prepare: { id in
        f.reads += 1
        return f.request(id)
    }, read: { _ in f.reads += 1; throw ConnectionError.stopped })
    let page = WorkspaceUsageTurns(
        visit: f.visit, hostID: f.host, workspaceID: f.workspace.workspaceID, interval: f.interval,
        chats: f.chats, family: source, current: { _ in f.reads += 1; return true },
        readTurns: { _ in f.reads += 1; throw ConnectionError.stopped },
        readCalls: { _ in f.reads += 1; throw ConnectionError.stopped },
        readPreview: { _ in f.reads += 1; throw ConnectionError.stopped })
    let view = try #require(page)
    let image = try #require(ImageRenderer(content: view.frame(width: 220).environment(\.dynamicTypeSize, .accessibility2)).cgImage)
    #expect(image.width == 220 && image.height > 100)
    #expect(f.reads == 0)
}
