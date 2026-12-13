import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3197Key = PhoneGitKey(recordID: "home", workspaceID: "work")
private let a3197Added = BNDiffEntry.with {
    $0.path = "Deep folder/Δ/Read [me] #1.txt"
    $0.status = .added
    $0.added = 5
    $0.removed = 0
}

@Test func a3197_workspaceCardUsesHostTotalsAndAnInlinePreview() throws {
    #expect(PhoneChangesSummary(.init()) == nil)
    var diff = BNWorkspaceDiff()
    diff.files = [a3197Added]
    diff.added = 5
    let one = try #require(PhoneChangesSummary(diff))
    #expect(one.title == "1 file changed")
    #expect(one.rows.first?.name == "Read [me] #1.txt" && one.rows.first?.folder == "Deep folder/Δ/")
    #expect(one.rows.first?.isNew == true && one.rows.first?.green == 5)
    let rename = BNDiffEntry.with {
        $0.path = "New.txt"; $0.oldPath = "Old name.txt"; $0.status = .renamed
        $0.added = 1; $0.removed = 4
    }
    diff.files = Array(repeating: rename, count: 2_000)
    diff.added = UInt64(diff.files.count)
    diff.removed = 4 * diff.added
    let large = try #require(PhoneChangesSummary(diff))
    #expect(large.rows.count == PhoneTheme.Steps.blockLines)
    #expect(large.rows[0].folder.isEmpty && large.rows[0].green == 1)
    #expect(large.spoken.contains("Renamed from Old name.txt") && large.notes.contains("more listed"))
    #expect(large.totals?.removed == diff.removed && large.totals?.added == diff.added)
}

@Test func a3197_cutSkippedBinaryAndMissingLinesStayDistinct() throws {
    var diff = BNWorkspaceDiff()
    diff.skipped = [.with { $0.path = "large.bin" }]
    let skipped = try #require(PhoneChangesSummary(diff))
    #expect(skipped.totals == nil && skipped.notes.contains("1 skipped"))
    diff.cut = true
    diff.files = [.with { $0.path = "bad\u{202e}name.png"; $0.status = .modified; $0.binary = true }]
    let binary = try #require(PhoneChangesSummary(diff))
    #expect(binary.title == "1 file listed" && binary.notes.contains("Partial"))
    #expect(binary.rows[0].name == "Invalid path" && binary.rows[0].detail == "Binary")
    #expect(binary.rows[0].green == nil && binary.totals == nil)
    diff.files.append(a3197Added)
    diff.added = 720
    let text = try #require(PhoneChangesSummary(diff))
    #expect(text.totals?.added == 720 && text.notes.contains("Binary"))
    diff.files[1].clearRemoved()
    let unknown = try #require(PhoneChangesSummary(diff))
    #expect(unknown.totals == nil && unknown.rows[1].green == nil && unknown.notes.contains("unavailable"))
    diff.files[1].added = .max
    diff.files[1].removed = .max
    #expect(PhoneChangesSummary(diff)?.rows[1].green == 3)
    diff.files[1].added = 0
    diff.files[1].removed = 0
    #expect(PhoneChangesSummary(diff)?.rows[1].green == nil)
}

@MainActor @Test func a3197_ignoreOtherHostsBranchesAndUnrelatedProgress() throws {
    var host = NeedsYouChiefSample.host
    host.record.id = a3197Key.recordID
    host.work.chief = ChiefState()
    host.work.projects = [.with { $0.projectID = "p"; $0.kind = .git }]
    host.work.workspaces = [.with {
        $0.workspaceID = "work"; $0.projectID = "p"; $0.branch = "feature"; $0.state = .ready
    }]
    host.work.chats = [.with { $0.chatID = "tab"; $0.workspaceID = "work"; $0.state = .idle }]
    host.work.progress["work"] = .with { $0.workspaceID = "work"; $0.linesAdded = 5; $0.linesRemoved = 0 }
    var other = host
    other.record.id = "other"
    other.work.progress["work"]?.linesAdded = 1
    let source = PhoneChangesSource(key: a3197Key, machine: "Home", list: { BNWorkspaceDiff() }, file: { _, _ in BNFileDiff() })
    func revision(_ git: PhoneGit? = nil) -> PhoneChangesPreview.ID? {
        PhoneChangesPreview.revision(source: source, chat: "tab", hosts: [other, host], git: git)
    }
    let id = try #require(revision())
    #expect(id.added == 5)
    host.work.progress["work"]?.updatedMs = 501
    host.work.progress["work"]?.stage = .inReview
    host.work.chats[0].lastSeq = 10
    #expect(revision() == id)
    host.work.progress["work"]?.linesAdded = 6
    #expect(revision() != id)
    #expect(revision(.init(state: .with { $0.branch = "wrong" })) == nil)
    #expect(revision(.init(ended: "closed")) == nil)
    host.catchingUp = true
    #expect(revision() == nil)
    host.catchingUp = false
    host.work.chats[0].state = .running
    #expect(revision() == nil)
    host.work.chats[0].state = .idle
    host.work.progress["work"]?.workspaceID = "another"
    #expect(revision() == nil)
    host.work.progress["work"]?.workspaceID = "work"
    host.work.projects[0].kind = .folder
    #expect(revision() == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3197_workspacePreviewIsOneAccessibleButtonAtLargeText() throws {
    let summary = try #require(PhoneChangesSummary(.with { $0.files = [a3197Added]; $0.added = 5 }))
    var opened = false
    let card = PhoneChangesCard(summary: summary) { opened = true }
    let (window, view) = PhoneSnapshot.laidOutView(of: card.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { withExtendedLifetime(window) {} }
    let button = try #require(a3012Nodes(view).first { $0.id == "chat.changes" })
    let label = button.object.accessibilityLabel?() ?? ""
    #expect(label.contains("Workspace changes") && label.contains("5 added, 0 removed") && label.contains(a3197Added.path))
    #expect(button.press() && opened)
}
#endif

@MainActor @Test func a3197_onlyTheLiveChatCanUseTheWorkspaceEntry() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { _ in NeedsYouFixture.dialer(FixtureDialer(), setupFailed: false) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let record = FixtureHost.recordID
    let key = PhoneGitKey(recordID: record, workspaceID: "ws-admin")
    await phoneEventually("Admin charts is ready") { PhoneChangesEntry.live(model, key) != nil }
    let chat = FixtureContent.chatID(ofWorkspace: key.workspaceID)
    model.watchChat(chat, on: record)
    func values() -> ChatValues? { PhoneRoot.chatValues(of: model, recordID: record, workspaceID: key.workspaceID) }
    await phoneEventually("selected chat is current") { !model.chatCatchingUp && values()?.blocks.isEmpty == false }
    var selected = try #require(values())
    let entry = try #require(PhoneChangesEntry.live(model, key))
    let live = try #require(PhoneChangesPreview.live(model, entry: entry, values: selected))
    let summary = await live.read()
    #expect(summary?.title == "2 files changed" && summary?.totals?.added == 412)
    #expect(model.gitWatchers.isEmpty)
    selected.recordID = "elsewhere"
    #expect(PhoneChangesPreview.live(model, entry: entry, values: selected) == nil)
    selected.recordID = record
    selected.workspace.branch = "old-branch"
    #expect(PhoneChangesPreview.live(model, entry: entry, values: selected) == nil)
    model.unwatchChat()
    #expect(live.entry.source() == nil)
    #expect(await live.read() == nil)
    await model.stop()
}
