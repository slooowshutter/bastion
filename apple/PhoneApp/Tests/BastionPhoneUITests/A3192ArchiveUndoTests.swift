import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A3192ArchiveFixture {
    var host = NeedsYouChiefSample.host
    var identity = NSObject()
    var rejected: String?
    var onRestore: (() async -> Void)?
    var restores = 0
    var archiveTime: UInt64 = 600
    let undo = PhoneArchiveUndo()
    let now = ContinuousClock.now

    init() {
        host.record.id = "one"
        host.record.firstHostID = "office"
        host.work.chief = ChiefState()
        host.work.projects = [.with { $0.projectID = "project"; $0.name = "IDE"; $0.kind = .git }]
        host.work.workspaces = [.with {
            $0.workspaceID = "shared"
            $0.projectID = "project"
            $0.state = .ready
            $0.name = "New navigation"
            $0.branch = "navigation"
            $0.createdMs = 100
        }]
        undo.active = true
    }

    var actions: PhoneArchiveActions {
        PhoneArchiveActions(hosts: { [self.host] }) { target in
            guard target.id.recordID == self.host.id && target.id.workspaceID == "shared" else { return nil }
            return PhoneArchiveConnection(
                id: ObjectIdentifier(self.identity), preview: { BNArchivePreview() },
                archive: { _ in try await self.archive() }, restore: { try await self.restore() })
        }
    }

    func archive() throws -> BNWorkspace {
        if let rejected { throw CommandError(code: .failedPrecondition, message: rejected) }
        archiveTime += 1
        host.work.workspaces[0].state = .archived
        host.work.workspaces[0].archivedMs = archiveTime
        return host.work.workspaces[0]
    }

    func restore() async throws -> BNWorkspace {
        restores += 1
        await onRestore?()
        if let rejected { throw CommandError(code: .failedPrecondition, message: rejected) }
        host.work.workspaces[0].state = .ready
        host.work.workspaces[0].archivedMs = 0
        return host.work.workspaces[0]
    }

    func confirm() async throws {
        let target = try #require(PhoneArchiveTarget(host.work.workspaces[0], on: host))
        let flow = PhoneArchiveFlow()
        await flow.preview(target, actions: actions)
        guard case .review(let review) = flow.step else { Issue.record("Missing preview"); return }
        #expect(undo.offer == nil)
        await flow.confirm(review, actions: actions) { saved, connection in
            #expect(target.accepts(saved, from: connection, actions: self.actions))
            self.undo.show(saved, source: connection, now: self.now)
        }
    }

    func saved() async throws -> PhoneArchiveUndo.Offer {
        try await confirm()
        return try #require(undo.offer)
    }
}

@MainActor @Test func a3192_confirmationOnlyAfterSuccessAndExplicitUndoOnlyOnce() async throws {
    let fixture = A3192ArchiveFixture()
    let undo = fixture.undo
    fixture.rejected = "Files changed"
    try await fixture.confirm()
    #expect(undo.offer == nil)
    fixture.rejected = nil
    let item = try await fixture.saved()
    #expect(item.target.archivedMs == fixture.archiveTime && fixture.restores == 0)
    #expect(item.current(fixture.actions))
    await undo.restore(item, actions: fixture.actions)
    #expect(fixture.restores == 0)
    undo.request(item, actions: fixture.actions, now: fixture.now)
    #expect(undo.offer == nil && undo.confirmation?.id == item.id && fixture.restores == 0)
    fixture.onRestore = { [weak fixture] in
        guard let fixture else { return }
        #expect(fixture.undo.restoring == item.target)
        await fixture.undo.restore(item, actions: fixture.actions)
    }
    await undo.restore(item, actions: fixture.actions)
    fixture.onRestore = nil
    await undo.restore(item, actions: fixture.actions)
    #expect(fixture.restores == 1 && undo.restoring == nil && undo.failure == nil)
    #expect(PhoneArchiveTarget.archived(on: fixture.host).isEmpty)
}

@MainActor @Test func a3192_newArchiveReplacesOldTimerAndExpiredRequestsCannotRestore() async throws {
    let fixture = A3192ArchiveFixture()
    let undo = fixture.undo
    let first = try await fixture.saved()
    #expect(first.deadline == fixture.now.advanced(by: .seconds(4)))
    undo.expire(first, now: fixture.now.advanced(by: .seconds(3)))
    #expect(undo.offer?.id == first.id)
    undo.show(first.target, source: first.source, now: fixture.now.advanced(by: .seconds(2)))
    let latest = try #require(undo.offer)
    undo.expire(first, now: first.deadline)
    undo.request(first, actions: fixture.actions, now: fixture.now)
    #expect(undo.offer?.id == latest.id && undo.confirmation == nil)
    undo.request(latest, actions: fixture.actions, now: latest.deadline)
    #expect(undo.offer == nil && undo.confirmation == nil)
    undo.show(first.target, source: first.source, now: fixture.now)
    let expires = try #require(undo.offer)
    undo.expire(expires, now: expires.deadline)
    #expect(undo.offer == nil && fixture.restores == 0)
}

@MainActor @Test func a3192_rejectsDifferentMacReconnectionLaterArchiveAndCancelledUndo() async throws {
    for change in ["pair", "record", "connection", "age", "move", "offline", "busy", "inactive", "cancel"] {
        let fixture = A3192ArchiveFixture()
        let undo = fixture.undo
        let item = try await fixture.saved()
        undo.request(item, actions: fixture.actions, now: fixture.now)
        switch change {
        case "pair": fixture.host.record.firstHostID = "other"
        case "record": fixture.host.record.id = "two"
        case "connection": fixture.identity = NSObject()
        case "age": fixture.host.work.workspaces[0].archivedMs += 1
        case "move": fixture.host.work.workspaces[0].state = .moved
        case "offline": fixture.host.state = .disconnected
        case "busy": fixture.host.work.workspaces[0].state = .restoring
        case "inactive": undo.active = false
        default: undo.clear()
        }
        await undo.restore(item, actions: fixture.actions)
        #expect(fixture.restores == 0 && undo.confirmation == nil && undo.offer == nil, "\(change)")
        if change != "inactive", change != "cancel" { #expect(undo.failure != nil) }
    }
}

@MainActor @Test func a3192_refusalKeepsTheArchivedRouteForAnExplicitRetry() async throws {
    let fixture = A3192ArchiveFixture()
    let item = try await fixture.saved()
    fixture.undo.request(item, actions: fixture.actions, now: fixture.now)
    fixture.rejected = "The branch changed"
    await fixture.undo.restore(item, actions: fixture.actions)
    #expect(fixture.undo.failure == fixture.rejected && fixture.undo.restoring == nil)
    #expect(PhoneArchiveTarget.archived(on: fixture.host) == [item.target])
    fixture.rejected = nil
    let archived = PhoneArchiveFlow()
    await archived.restore(item.target, actions: fixture.actions)
    #expect(archived.step == .restored(item.target) && fixture.restores == 2)
}

@MainActor @Test func a3192_waitsForThisArchiveOnTheHostStreamAndClearsWhenInactive() async throws {
    let fixture = A3192ArchiveFixture()
    let ready = fixture.host
    let original = try #require(PhoneArchiveTarget(ready.work.workspaces[0], on: ready))
    let item = try await fixture.saved()
    let archived = fixture.host
    fixture.host = ready
    #expect(original.accepts(item.target, from: item.source, actions: fixture.actions))
    #expect(!item.current(fixture.actions))
    fixture.host = archived
    #expect(item.current(fixture.actions))
    fixture.undo.active = false
    fixture.undo.active = true
    fixture.undo.request(item, actions: fixture.actions, now: fixture.now)
    #expect(fixture.undo.offer == nil && fixture.undo.confirmation == nil && fixture.restores == 0)
}

@MainActor @Test func a3192_returnOnlyForTheCurrentChatOnThatMacEvenWhenTheStreamArrivesFirst() async throws {
    let fixture = A3192ArchiveFixture()
    let pending = try #require(PhoneArchiveTarget(fixture.host.work.workspaces[0], on: fixture.host))
    let item = try await fixture.saved()
    let target = item.target
    let path: [PhoneLiveRoute] = [.chat(recordID: "one", workspaceID: "shared"), .terminal(recordID: "one", workspaceID: "shared")]
    let other: [PhoneLiveRoute] = [.chat(recordID: "two", workspaceID: "shared")]
    #expect(PhoneArchiveTarget.pruned(path, hosts: [fixture.host], sheet: .archive(pending)) == path)
    #expect(PhoneArchiveTarget.pruned(path, hosts: [fixture.host], sheet: nil).isEmpty)
    #expect(target.returnsHome(tab: .workspaces, path: path, needsPath: []))
    #expect(target.returnsHome(tab: .needsYou, path: [], needsPath: path))
    #expect(!target.returnsHome(tab: .workspaces, path: other, needsPath: []))
    #expect(!target.returnsHome(tab: .needsYou, path: [], needsPath: other))
    #expect(!target.returnsHome(tab: .needsYou, path: path, needsPath: []))
    #expect(!target.returnsHome(tab: .chief, path: path, needsPath: []))
    #expect(!target.returnsHome(tab: .ideas, path: path, needsPath: []))
    #expect(!target.returnsHome(tab: .workspaces, path: [], needsPath: []))
    fixture.host.work.workspaces[0].archivedMs += 1
    #expect(!pending.accepts(target, from: item.source, actions: fixture.actions))
}

#if os(macOS)
@MainActor @Test func a3192_undoIsAccessibleAtStandardAndLargeTextSizes() throws {
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let toast = PhoneArchiveToast(name: "An unusually long workspace name, with spaces and emoji 📚", available: true, undo: {})
        let (window, view) = PhoneSnapshot.laidOutView(of: toast, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let ids = a3012Nodes(view).compactMap(\.id)
        #expect(ids.contains("archive.toast.message") && ids.contains("archive.undo"))
    }
}
#endif
