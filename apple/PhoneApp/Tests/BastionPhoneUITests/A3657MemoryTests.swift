import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3657Model(_ temp: PhoneTempFolder, _ world: FixtureWorld) async throws -> PhoneModel {
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("current Mac") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    return model
}

@MainActor @Test func a3657_openExplicitlyAndKeepApprovalsIndependentOfNotes() async throws {
    let temp = try PhoneTempFolder().make()
    let world = FixtureWorld(ownerMemory: true)
    let model = try await a3657Model(temp, world)
    defer { Task { await model.stop(); temp.remove() } }
    let host = try #require(model.hosts.first)
    let source = try #require(PhoneMemorySource.live(model, recordID: host.id))
    #expect(source.name == host.record.name && source.target.expectedHostID == host.record.firstHostID)
    #expect(source.target.epoch == host.host.epoch)
    #expect(PhoneMemorySource.live(model, recordID: "different") == nil)
    model.watchChat("tab-rule", on: host.id)
    await phoneEventually("waiting approval") { model.chat?.state.approvals.isEmpty == false && !model.chatCatchingUp }
    let chat = try #require(model.chat)
    #if os(macOS)
    let home = PhoneHomeValues.of(rows: [], needsYou: 0, machines: [])
    for shown in [false, true] {
        let screen = PhoneHomeScreen(values: home, shown: shown, memoryModel: model)
        let (window, root) = PhoneSnapshot.laidOutView(of: screen.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let button = try #require(a3012Nodes(root).first { $0.id == "home.memory" })
        #expect(button.object.isAccessibilityEnabled?() == shown)
    }
    #endif
    #expect(await world.memoryReads == 0)
    let book = OwnerMemoryBook()
    source.show(book, on: model)
    await phoneEventually("empty") { book.loaded && !book.busy }
    #expect(book.entries.isEmpty)
    book.remember("A sample\nfixture", kind: .fact)
    await phoneEventually("remembered") { !book.busy && book.entries.count == 1 }
    let first = try #require(book.entries.first)
    #expect(first.words == "A sample fixture" && first.learnedMs > 0)
    book.revise(first, words: "Revised", kind: .idea)
    await phoneEventually("moved") { !book.busy && book.groups(matching: "idea").first?.entries.first?.words == "Revised" }
    let revised = try #require(book.entries.first)
    #expect(first.learnedMs == revised.learnedMs && first.memoryID == revised.memoryID)
    book.forget(revised)
    await phoneEventually("forgotten") { !book.busy && book.canUndo }
    #expect(book.entries.isEmpty)
    book.undo()
    await phoneEventually("restored") { !book.busy && book.entries.first?.words == "Revised" }
    #expect(model.chat === chat && !chat.state.approvals.isEmpty)
    book.close()
    #expect(book.entries.isEmpty && !book.canUndo && book.selectedID == nil)
}

@MainActor @Test func a3657_replacementAndDisconnectClearSelectionsDraftTargetsAndUndo() async throws {
    let first = try PhoneTempFolder().make()
    let second = try PhoneTempFolder().make()
    let home = try await a3657Model(first, FixtureWorld(ownerMemory: true))
    defer { Task { await home.stop(); first.remove() } }
    let other = try await a3657Model(second, FixtureWorld(ownerMemory: true))
    defer { Task { await other.stop(); second.remove() } }
    let id = FixtureHost.recordID
    let left = try #require(PhoneMemorySource.live(home, recordID: id))
    let right = try #require(PhoneMemorySource.live(other, recordID: id))
    #expect(left != right)
    let book = OwnerMemoryBook()
    left.show(book, on: home)
    await phoneEventually("loaded") { book.loaded && !book.busy }
    book.remember("First fixture", kind: .brief)
    await phoneEventually("saved") { !book.busy && !book.entries.isEmpty }
    let stale = try #require(book.entries.first)
    book.forget(stale)
    await phoneEventually("offer") { book.canUndo }
    right.show(book, on: other)
    #expect(book.target == right.target && !book.canUndo && book.selectedID == nil && book.entries.isEmpty)
    await phoneEventually("replacement") { book.loaded && !book.busy }
    book.undo()
    book.revise(stale, words: "Do not move this note", kind: .rule)
    #expect(book.problem != nil && book.entries.isEmpty && !book.busy)
    book.reload()
    other.modelListsConnection[id, default: 0] += 1
    await phoneEventually("stale read cleared") { book.target == nil && !book.busy }
    #expect(!book.loaded && book.entries.isEmpty && book.problem == nil)
    right.show(book, on: other)
    #expect(book.target == nil)
    await other.stop()
    #expect(PhoneMemorySource.live(other, recordID: id) == nil)
}

@MainActor @Test func a3657_unsupportedHostShowsNoFixtureOrFallbackData() async throws {
    let temp = try PhoneTempFolder().make()
    let world = FixtureWorld(ownerMemory: false)
    let model = try await a3657Model(temp, world)
    defer { Task { await model.stop(); temp.remove() } }
    let source = try #require(PhoneMemorySource.live(model, recordID: FixtureHost.recordID))
    let book = OwnerMemoryBook()
    source.show(book, on: model)
    await phoneEventually("unavailable") { !book.busy && book.problem != nil }
    book.remember("Unavailable", kind: .rule)
    #expect(!book.loaded && !book.busy && book.entries.isEmpty && !book.canUndo)
    #expect(await world.memoryReads == 1)
}
