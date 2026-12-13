import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

/// A local state machine. Only the fixture's workspace changes.
@MainActor
private final class A3124Fixture {
    var host = NeedsYouChiefSample.host
    var other = NeedsYouChiefSample.host
    var identity = NSObject()
    var files = BNArchivePreview.with {
        $0.lost = [
            .with { $0.path = "data/notes.txt"; $0.why = .ignored; $0.bytes = 400 },
            .with { $0.path = "data/backup/"; $0.why = .nestedRepo; $0.bytes = 1_200 },
            .with { $0.path = "logo.png"; $0.why = .changedCopy; $0.bytes = 200 },
        ]
        $0.runningChats = ["chat"]
        $0.liveTerminals = ["Build log"]
    }
    var onPreview: (() -> Void)?
    var onArchive: (() async -> Void)?
    var refused: String?
    var previews = 0
    var sent: [[ChosenEntry]] = []
    var restores = 0
    var targets: [PhoneGitKey] = []

    init() {
        host.record.id = "one"
        host.record.firstHostID = "host-one"
        host.work.chief = ChiefState()
        host.work.projects = [.with { $0.projectID = "repo"; $0.name = "Bastion"; $0.kind = .git }]
        host.work.workspaces = [.with {
            $0.workspaceID = "shared-id"
            $0.projectID = "repo"
            $0.name = "Launch page"
            $0.branch = "feature/launch"
            $0.state = .ready
            $0.createdMs = 100
        }]
        host.work.chats = [.with { $0.chatID = "chat"; $0.workspaceID = "shared-id"; $0.title = "Update the timeline" }]
        other = host
        other.record.id = "two"
        other.record.firstHostID = "host-two"
    }

    var target: PhoneArchiveTarget? { PhoneArchiveTarget(host.work.workspaces[0], on: host) }

    var actions: PhoneArchiveActions {
        PhoneArchiveActions(hosts: { [self.other, self.host] }) { target in
            self.targets.append(target.id)
            return PhoneArchiveConnection(
                id: ObjectIdentifier(self.identity),
                preview: { await self.preview() },
                archive: { try await self.archive($0) },
                restore: { try await self.restore() })
        }
    }

    private func preview() -> BNArchivePreview {
        previews += 1
        onPreview?()
        return files
    }

    private func archive(_ choices: [ChosenEntry]) async throws -> BNWorkspace {
        sent.append(choices)
        await onArchive?()
        if let refused { throw CommandError(code: .failedPrecondition, message: refused) }
        host.work.workspaces[0].state = .archived
        host.work.workspaces[0].archivedMs = 700
        return host.work.workspaces[0]
    }

    private func restore() throws -> BNWorkspace {
        restores += 1
        if let refused { throw CommandError(code: .failedPrecondition, message: refused) }
        host.work.workspaces[0].state = .ready
        host.work.workspaces[0].archivedMs = 0
        return host.work.workspaces[0]
    }
}

@MainActor
@Test func a3124_menuPreviewAndCancelNeverArchiveOrRestore() async throws {
    let fixture = A3124Fixture()
    let rows = PhoneRoot.drawerRows(hosts: [fixture.host], facts: [:], now: Date())
    let target = try #require(rows.first?.archive)
    let flow = PhoneArchiveFlow()
    await flow.preview(target, actions: fixture.actions)
    guard case .review(let review) = flow.step else { Issue.record("No preview"); return }
    #expect(review.plan.choices.allSatisfy { $0.choice == .keep })
    #expect(review.preview.runningChats == ["chat"] && review.preview.liveTerminals == ["Build log"])
    flow.cancel()
    await flow.confirm(review, actions: fixture.actions)
    #expect(fixture.previews == 1 && fixture.sent.isEmpty && fixture.restores == 0)
    fixture.host.work.projects[0].chief = true
    #expect(fixture.target == nil)
    fixture.host.work.projects[0].chief = false
    fixture.host.work.projects[0].kind = .folder
    #expect(fixture.target == nil)
}

@MainActor
@Test func a3124_keepMoveAndIncompletePreviewNeverDropEntries() throws {
    let fixture = A3124Fixture()
    let target = try #require(fixture.target)
    func review() throws -> PhoneArchiveReview {
        try PhoneArchiveReview(fixture.files, target: target, connectionID: ObjectIdentifier(fixture.identity))
    }
    var full = try review()
    full.choose(.moveToShared, for: "data/notes.txt")
    full.choose(.delete, for: "logo.png")
    #expect(full.plan.choices.map(\.choice) == [.moveToShared, .moveToShared, .keep])
    #expect(!full.canMove("logo.png"))
    fixture.files.lost.append(.with { $0.path = ArchivePlan.restPath; $0.count = 30 })
    var cut = try review()
    cut.choose(.moveToShared, for: "data/notes.txt")
    #expect(cut.plan.choices.count == 4 && cut.plan.choices.allSatisfy { $0.choice == .keep })
    fixture.files.lost.removeLast()
    let first = fixture.files.lost[0]
    for bad in [
        first, .with { $0.path = "../bad"; $0.why = .ignored }, .with { $0.path = "unknown" },
        .with { $0.path = ArchivePlan.restPath }, .with { $0.path = "big"; $0.why = .tooLarge; $0.bytes = .max },
    ] {
        fixture.files.lost.append(bad)
        #expect(throws: PhoneCreateError.self) { try review() }
        fixture.files.lost.removeLast()
    }
}

@MainActor
@Test func a3124_previewAndConfirmationRejectChangedHostOfflineAndMovedTargets() async throws {
    for change in ["offline", "reconnected", "moved", "replaced", "catching up", "cancelled"] {
        let fixture = A3124Fixture()
        let target = try #require(fixture.target)
        let flow = PhoneArchiveFlow()
        await flow.preview(target, actions: fixture.actions)
        guard case .review(let review) = flow.step else { Issue.record("No preview"); return }
        fixture.onPreview = { [weak fixture] in
            switch change {
            case "offline": fixture?.host.state = .disconnected
            case "reconnected": fixture?.identity = NSObject()
            case "moved": fixture?.host.work.workspaces[0].state = .moved
            case "replaced": fixture?.host.record.firstHostID = "different"
            case "catching up": fixture?.host.catchingUp = true
            default: flow.cancel()
            }
        }
        await flow.confirm(review, actions: fixture.actions)
        #expect(fixture.sent.isEmpty, "\(change)")
        #expect(flow.message != nil || flow.step == .cancelled)
    }
}

@MainActor
@Test func a3124_reviewMustMatchCurrentFilesAndRunningChats() async throws {
    let fixture = A3124Fixture()
    let target = try #require(fixture.target)
    let flow = PhoneArchiveFlow()
    await flow.preview(target, actions: fixture.actions)
    flow.choose(.moveToShared, for: "data/notes.txt")
    guard case .review(let old) = flow.step else { Issue.record("No preview"); return }
    fixture.files.runningChats.append("new")
    await flow.confirm(old, actions: fixture.actions)
    guard case .review(let fresh) = flow.step else { Issue.record("No updated preview"); return }
    #expect(fixture.sent.isEmpty && fresh.plan.choices.allSatisfy { $0.choice == .keep })
    await flow.confirm(old, actions: fixture.actions)
    #expect(fixture.sent.isEmpty)
    fixture.refused = "files changed since the preview"
    await flow.confirm(fresh, actions: fixture.actions)
    #expect(fixture.previews == 4 && fixture.sent.count == 1)
    #expect(flow.message?.contains("Files changed") == true)
}

@MainActor
@Test func a3124_staleArchiveAndInProgressRestoreAreRejectedButAFailedRestoreCanRetry() async throws {
    let fixture = A3124Fixture()
    let name = fixture.host.record.name
    let actions = fixture.actions
    #expect(actions.machine(fixture.host.id, named: name) != actions.machine(fixture.other.id, named: name))
    let flow = PhoneArchiveFlow()
    fixture.host.work.workspaces[0].state = .archived
    fixture.host.work.workspaces[0].archivedMs = 700
    let old = try #require(fixture.target)
    fixture.host.work.workspaces[0].archivedMs = 701
    await flow.restore(old, actions: actions)
    #expect(fixture.restores == 0 && flow.message != nil)
    let target = try #require(fixture.target)
    fixture.host.work.workspaces[0].state = .restoring
    await flow.restore(target, actions: actions)
    #expect(fixture.restores == 0 && flow.message != nil)
    fixture.host.work.workspaces[0].error.message = "Restore interrupted"
    await flow.restore(target, actions: actions)
    #expect(flow.step == .restored(target) && fixture.restores == 1)
}

@MainActor
@Test func a3124_busyArchiveUndoAndErrorsStayOnTheExactRecord() async throws {
    let fixture = A3124Fixture()
    let target = try #require(fixture.target)
    let flow = PhoneArchiveFlow()
    await flow.preview(target, actions: fixture.actions)
    guard case .review(let review) = flow.step else { Issue.record("No preview"); return }
    let started = AsyncStream<Void>.makeStream()
    let finish = AsyncStream<Void>.makeStream()
    fixture.onArchive = {
        started.continuation.finish()
        for await _ in finish.stream {}
    }
    let first = Task { await flow.confirm(review, actions: fixture.actions) }
    for await _ in started.stream {}
    #expect(flow.busy)
    await flow.confirm(review, actions: fixture.actions)
    flow.cancel()
    #expect(flow.step == .archiving)
    finish.continuation.finish()
    await first.value
    guard case .archived(let saved) = flow.step else { Issue.record("Not archived"); return }
    #expect(fixture.sent == [review.plan.choices])
    #expect(PhoneArchiveTarget.archived(on: fixture.host) == [saved])
    #expect(PhoneArchiveTarget.archived(on: fixture.other).isEmpty)
    fixture.refused = "The branch has new commits"
    await flow.restore(saved, actions: fixture.actions)
    #expect(flow.message == fixture.refused && flow.step == .archived(saved))
    fixture.refused = nil
    await flow.restore(saved, actions: fixture.actions)
    await flow.restore(saved, actions: fixture.actions)
    #expect(flow.step == .restored(saved) && fixture.restores == 2)
    #expect(fixture.targets.allSatisfy { $0 == target.id })
    #expect(PhoneArchiveTarget.archived(on: fixture.host).isEmpty)
}

#if os(macOS)
import AppKit

@MainActor
@Test func a3124_previewAndArchivedListAtBothTextSizes() async throws {
    let fixture = A3124Fixture()
    let target = try #require(fixture.target)
    fixture.other.work.workspaces[0].state = .archived
    fixture.other.work.workspaces[0].archivedMs = 800
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let sheet = PhoneArchiveSheet(target: target, actions: fixture.actions)
        let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        for _ in 0..<100 {
            await Task.yield()
            view.layoutSubtreeIfNeeded()
            if a3012Nodes(view).contains(where: { $0.id == "archive.review" }) { break }
        }
        let ids = a3012Nodes(view).compactMap(\.id)
        try #require(ids.contains("archive.review"))
        #expect(ids.contains("archive.chats") && ids.contains("archive.terminals"))
        let list = try PhoneSnapshot.png(drawing: PhoneArchiveSheet(target: nil, actions: fixture.actions), dynamicTypeSize: size)
        if let folder = ProcessInfo.processInfo.environment["A3124_SHOTS"], !folder.isEmpty {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            let path = URL(fileURLWithPath: folder, isDirectory: true)
            let suffix = size == .large ? "normal" : "large"
            try png.write(to: path.appendingPathComponent("preview-\(suffix).png"))
            try list.write(to: path.appendingPathComponent("archived-\(suffix).png"))
        }
    }
    #expect(fixture.sent.isEmpty && fixture.restores == 0)
}
#endif
