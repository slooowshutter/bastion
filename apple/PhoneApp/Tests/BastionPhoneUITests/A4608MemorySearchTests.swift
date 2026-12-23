#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4608_compactMemorySearchIsLocalAndKeepsTheOriginalSaveTime() async throws {
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld(ownerMemory: true)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); temp.remove() } }
    let id = FixtureHost.recordID
    await phoneEventually("the pinned Mac") { PhoneMemorySource.live(model, recordID: id) != nil }
    let source = try #require(PhoneMemorySource.live(model, recordID: id))
    let book = OwnerMemoryBook()
    defer { book.close() }
    source.show(book, on: model)
    await phoneEventually("verified memory") { book.loaded && !book.busy }
    book.remember("Previous wording", kind: .idea)
    await phoneEventually("note created") { !book.busy && book.entries.count == 1 }
    let original = try #require(book.entries.first)
    book.revise(original, words: "Updated wording", kind: .fact)
    await phoneEventually("note changed") { !book.busy && book.entries.first?.kind == .fact }
    let reads = await world.memoryReads
    let note = try #require(book.entries.first)
    #expect(original.learnedMs == note.learnedMs)
    #expect(book.groups(matching: " YOU said it ").first?.entries == [note])
    #expect(book.groups(matching: "  previous ").isEmpty)
    #expect(book.groups(matching: "facts").first?.entries == [note])

    let scene = PhoneMemoryLibrary(book: book, name: source.name, machine: Text(verbatim: source.name))
    let frame = NSRect(x: 0, y: 0, width: 284, height: PhoneSnapshot.points.height)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let root = NSHostingView(rootView: scene.dynamicTypeSize(PhoneTheme.largestTextSize))
    root.sizingOptions = []
    root.frame = frame
    window.contentView = root
    defer { window.orderOut(nil) }
    root.layoutSubtreeIfNeeded()
    @MainActor func node(_ suffix: String) -> A3012Node? {
        // On macOS List exposes proxy outline rows. Read the mounted cell controls.
        func lookup(_ view: NSView) -> A3012Node? {
            if view is NSTableCellView {
                return a3012Nodes(view).first { $0.id == "memory." + suffix }
            }
            for child in view.subviews {
                if let match = lookup(child) { return match }
            }
            return nil
        }
        return lookup(root)
    }
    let open = try #require(node("openSearch"))
    try #require(open.press())
    await phoneEventually("active search field") { node("search") != nil && node("clear") != nil }
    #expect(node("clear")?.press() == true)
    await phoneEventually("compact search restored") { node("openSearch") != nil }
    #expect(book.selectedID == note.memoryID && !book.busy)
    #expect(await world.memoryReads == reads)
    window.contentView = nil
    model.modelListsConnection[id, default: 0] += 1
    source.show(book, on: model)
    #expect(book.target == nil && book.entries.isEmpty)
    #expect(await world.memoryReads == reads)
}
#endif
