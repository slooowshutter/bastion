import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A3552Setup {
    let temp: PhoneTempFolder
    let store: IdeasStore
    let host = A1001Host()
    let draft = PhoneRailIdeaDraft()
    var mac = NeedsYouChiefSample.host
    var visible = true
    var live = true
    var micFree = true
    var talked = 0
    var pages: [IdeasPage] = []
    var opened: [String] = []

    init() throws {
        temp = try PhoneTempFolder().make()
        store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
        mac.record.firstHostID = "paired"
        mac.record.deviceID = "device"
        mac.state = .ready
        mac.row = nil
        mac.catchingUp = false
        store.x.selectHost(mac.id)
        host.answer = A1803Host.samples
    }

    var panel: PhoneRailIdeas {
        let source = PhoneDrawerSearchIdea(
            store: store, owner: PhoneDrawerGroups(mac, machine: "Home", connection: nil),
            version: store.x.hostVersion, live: { [self] _ in live }, confirm: { _ in Issue.record("Unexpected search save") })
        return PhoneRailIdeas(
            source: source, draft: draft, host: { [self] in mac }, active: { [self] in visible },
            canTalk: { [self] in micFree }, talk: { [self] in talked += 1; micFree = false },
            back: { [self] in visible = false }, page: { [self] in pages.append($0) },
            open: { [self] in opened.append($0.title) })
    }
}

@MainActor @Test func a3552_offlineReturnAndSendShareTheQueueWithoutTruncationOrDuplicates() async throws {
    let s = try A3552Setup()
    defer { s.temp.remove() }
    s.host.ready = false
    s.mac.state = .disconnected
    s.mac.row = .unreachable
    let panel = s.panel
    let target = try #require(panel.target)
    #expect(!target.online)
    panel.startTalk(at: target)
    panel.edit("   ", at: target)
    panel.submit(at: target)
    let long = String(repeating: "a", count: Limits.ideaTitleMaxBytes + 1)
    panel.edit(long, at: target)
    panel.submit(at: target)
    #expect(s.draft.error != nil && s.draft.text == long)
    #expect(s.talked == 0 && s.host.woken == 0 && s.store.pending.isEmpty)
    let text = "  🎿\n\n  A first line\nSecond line  "
    panel.edit(text, at: target)
    s.visible = false
    panel.submit(at: target)
    #expect(s.store.pending.isEmpty && s.draft.text == text)
    s.visible = true
    panel.submit(at: target)
    panel.submit(at: target)
    panel.edit(text, at: target)
    panel.submit(at: target)
    let queued = try #require(s.store.pending.first)
    #expect(queued.title == "🎿" && queued.body == "A first line\nSecond line")
    #expect(s.draft.text.isEmpty && s.host.woken == 1)
    #expect(try PendingIdeasFile(folder: s.temp.folder).load() == [queued])
    let list = panel.preview(at: target)
    let row = try #require(list.rows.first)
    #expect(list.rows.count == 1 && row.pending && !list.current && list.total == nil)
    #expect(list.summary.contains("1 not sent yet"))
    panel.show(row, at: target)
    #expect(s.opened == ["🎿"])
    await a1001_until("The ordinary save attempted delivery") { s.host.saves.count == 1 }
    s.host.answer = A1001Host.stores
    s.host.ready = true
    s.mac.state = .ready
    s.mac.row = nil
    s.store.send()
    await a1001_until("The stored idea is acknowledged") { s.store.saved == [queued] }
    #expect(s.host.saves.map(\.ideaID) == [queued.ideaID, queued.ideaID])
    #expect(s.panel.source.state(s.draft.receipt) == .saved)
}

@MainActor @Test func a3552_theSameFiveRowsAsIdeasAndAccurateTotalsEvenWithPagedBookmarks() async throws {
    let s = try A3552Setup()
    defer { s.temp.remove() }
    let panel = s.panel
    let loading = panel.preview(at: try #require(panel.target))
    #expect(loading.total == nil && loading.talks == nil && loading.asks == nil && !loading.current)
    await s.store.refreshAll()
    let initial = panel.preview(at: try #require(panel.target))
    #expect(initial.current && initial.rows.isEmpty && initial.talks == 0)
    #expect(initial.total == Int(PhoneXSample.account().postCount))
    #expect(initial.asks == PhoneXSample.asks().count)
    s.host.answer = { body in
        if case .listXPosts = body {
            var page = PhoneXSample.page()
            page.more = true
            page.posts = Array(page.posts.prefix(1))
            return .xPosts(page)
        }
        return A1803Host.samples(body)
    }
    await s.store.x.refreshPosts()
    for index in 1...7 {
        s.store.keep(talkIdea: a1001_idea(a1001_sample("Idea \(index)", id: "\(index)", ms: Int64(index)).command))
    }
    let shown = try #require(panel.target)
    let preview = panel.preview(at: shown)
    #expect(preview.rows.map(\.title) == ["Idea 7", "Idea 6", "Idea 5", "Idea 4", "Idea 3"])
    #expect(preview.total == 7 + Int(PhoneXSample.account().postCount))
    #expect(s.talked == 0 && s.opened.isEmpty && s.pages.isEmpty && s.host.saves.isEmpty)
    let row = try #require(preview.rows.first)
    panel.show(row, at: shown)
    s.store.keep(talkIdea: a1001_idea(a1001_sample("Changed", id: row.id, ms: row.createdMs).command))
    panel.show(row, at: shown)
    #expect(s.opened == ["Idea 7"])
    for page in IdeasPage.allCases { panel.show(page, at: shown) }
    #expect(s.pages == IdeasPage.allCases)
    panel.startTalk(at: shown)
    panel.startTalk(at: shown)
    #expect(s.talked == 1)
}

@MainActor @Test func a3552_unsupportedStaleAndCancelledActionsNeverCaptureOrOpen() async throws {
    let s = try A3552Setup()
    defer { s.temp.remove() }
    let panel = s.panel
    let shown = try #require(panel.target)
    panel.edit("Private", at: shown)
    s.mac.catchingUp = true
    #expect(panel.target == nil)
    s.mac.catchingUp = false
    s.mac.row = .unverified
    #expect(panel.target == nil)
    s.mac.row = nil
    s.mac.record.firstHostID = nil
    #expect(s.panel.target == nil)
    s.mac.record.firstHostID = "changed"
    #expect(panel.target == nil)
    s.mac.record.firstHostID = "paired"
    s.live = false
    panel.submit(at: shown)
    s.live = true
    let cancelled = Task { @MainActor in
        panel.submit(at: shown)
        panel.startTalk(at: shown)
        panel.show(.ideas, at: shown)
    }
    cancelled.cancel()
    await cancelled.value
    s.mac.record.deviceID = "new"
    panel.submit(at: shown)
    s.mac.record.deviceID = "device"
    await s.store.x.refreshPosts()
    #expect(panel.target != shown)
    panel.submit(at: shown)
    panel.startTalk(at: shown)
    panel.show(.asks, at: shown)
    #expect(s.pages.isEmpty && s.talked == 0 && s.store.pending.isEmpty && s.host.woken == 0)
    #expect(s.draft.text == "Private")
    s.host.answer = { body in
        if case .listXPosts = body { return a1803_error(.invalidArgument, "the command has no body") }
        return A1803Host.samples(body)
    }
    await s.store.refreshAll()
    let old = try #require(s.panel.target)
    let list = s.panel.preview(at: old)
    #expect(s.store.x.olderHost && list.total == nil && list.asks == nil && list.talks == 0)
    s.panel.show(.asks, at: old)
    s.panel.show(.talks, at: old)
    #expect(s.pages == [.talks])
}

@MainActor @Test func a3552_changedOwnerLeavesNoOldUnsentTextOrCountsInThePanel() async throws {
    let s = try A3552Setup()
    defer { s.temp.remove() }
    await s.store.refreshAll()
    let first = s.panel
    let target = try #require(first.target)
    first.edit("First Mac", at: target)
    first.submit(at: target)
    first.edit("Keep private", at: target)
    let row = try #require(first.preview(at: target).rows.first)
    await a1001_until("The first Mac receives a single save") { s.host.saves.count == 1 }
    s.mac.record.id = "second"
    s.store.x.selectHost(s.mac.id)
    s.draft.ownerChanged(pending: s.store.pending)
    first.edit("Stale", at: target)
    first.submit(at: target)
    first.show(row, at: target)
    let second = s.panel
    let current = try #require(second.target)
    let list = second.preview(at: current)
    #expect(s.opened.isEmpty && s.host.saves.count == 1 && s.draft.text.isEmpty && s.draft.receipt == nil)
    #expect(list.rows.isEmpty && !list.summary.contains("not sent yet"))
    #expect(list.total == nil && list.asks == nil && list.talks == nil)
    await s.store.refreshAll()
    #expect(second.preview(at: try #require(second.target)).total == Int(PhoneXSample.account().postCount))
}

@MainActor @Test func a3552_searchAndRailReuseOnlyThisOwnersExactPendingNote() async throws {
    let s = try A3552Setup()
    defer { s.temp.remove() }
    let first = s.panel
    let text = "Winter notes\nLake loop"
    s.host.holding = true
    defer { s.host.release() }
    let receipt = try first.source.save(text, query: text, previous: nil)
    await a1001_until("The original save is in flight") { s.host.saves.count == 1 }
    let target = try #require(first.target)
    first.edit(text, at: target)
    first.submit(at: target)
    #expect(s.draft.receipt == receipt && s.host.woken == 1)
    first.edit("Winter notes\nDifferent loop", at: target)
    first.submit(at: target)
    #expect(s.store.pending.count == 2 && s.draft.receipt != receipt)
    await a1001_until("Only the changed body needs another save") { s.host.saves.count == 2 }
    s.mac.record.id = "new pairing"
    s.store.x.selectHost(s.mac.id)
    s.draft.ownerChanged(pending: s.store.pending)
    let second = s.panel
    let current = try #require(second.target)
    second.edit(text, at: current)
    second.submit(at: current)
    let other = try #require(s.draft.receipt)
    #expect(other.idea.ideaID != receipt.idea.ideaID && other.recordID == s.mac.id)
    #expect(second.preview(at: current).rows.map(\.id) == [other.idea.ideaID])
    await a1001_until("The new owner gets a fresh ID") { s.host.saves.count == 3 }
}

@MainActor @Test func a3552_talksIgnoreOldSuccessesAndFailuresEvenAfterSwitchingBack() async throws {
    let s = try A3552Setup()
    defer { s.temp.remove() }
    let id = s.mac.id
    let store = s.store
    for fail in [false, true] {
        s.host.answer = { _ in .talks(.with { $0.talks = [.with { $0.talkID = "before" }] }) }
        await store.refreshTalks()
        #expect(store.talks.map(\.talkID) == ["before"])
        let previous = s.host.commands.count
        s.host.holding = true
        let stale = Task { await store.refreshTalks() }
        await a1001_until("The old read starts") { s.host.commands.count > previous }
        store.x.selectHost("elsewhere")
        #expect(store.talks.isEmpty && store.talksList == .notLoaded)
        s.host.holding = false
        s.host.answer = { _ in .talks(BNTalkList()) }
        await store.refreshTalks()
        #expect(store.talks.isEmpty && store.talksList == .loaded)
        store.x.selectHost(id)
        #expect(store.talks.isEmpty && store.talksList == .notLoaded)
        s.host.answer = { _ in .talks(.with { $0.talks = [.with { $0.talkID = "fresh" }] }) }
        await store.refreshTalks()
        s.host.answer = { _ in fail ? nil : .talks(BNTalkList()) }
        s.host.release()
        await stale.value
        #expect(store.talksList == .loaded && store.talks.map(\.talkID) == ["fresh"])
    }
}

#if os(macOS)
import AppKit

@MainActor @Test func a3552_narrowPanelKeepsTalkAndNavigationAccessibleWithoutAutomaticActions() async throws {
    let s = try A3552Setup()
    defer { s.temp.remove() }
    await s.store.refreshAll()
    let (window, view) = PhoneSnapshot.laidOutView(
        of: s.panel.frame(width: PhoneTheme.Drawer.width - PhoneTheme.Rail.width - PhoneTheme.Metric.tap, height: 480),
        dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    for id in ["talk", "send", "ideas", "talks", "asks"] {
        #expect(nodes.contains { $0.id == "rail.ideas." + id })
    }
    #expect(s.talked == 0 && s.host.woken == 0 && s.pages.isEmpty)
    let back = try #require(nodes.first { $0.id == "rail.back" })
    #expect(back.press())
    #expect(!s.visible)
}
#endif
