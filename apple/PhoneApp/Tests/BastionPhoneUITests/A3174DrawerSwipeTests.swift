import BastionKit
import Foundation
import Testing

@testable import BastionPhoneUI

@Test func a3174_aFlickOnlyRevealsAndOnlyRealTravelCanCommit() {
    let button = PhoneTheme.X.swipeButton
    let width = PhoneTheme.Drawer.width - 2 * PhoneTheme.Drawer.rowInset
    let full = width * PhoneTheme.X.swipeFull
    var swipe = PhoneDrawerSwipe()
    func end(_ distance: CGFloat, speed: CGFloat = 0, archive: Bool = true) -> PhoneDrawerSwipe.End {
        swipe.settle(.close, archive: archive)
        swipe.drag(distance, width: width, archive: archive)
        return swipe.end(velocity: speed, width: width, archive: archive)
    }
    #expect(end(button / 2) == .close)
    #expect(end(-button / 2) == .close)
    #expect(end(button / 2, speed: width) == .leading)
    #expect(end(-button / 2, speed: -width) == .trailing)
    #expect(end(full) == .leading)
    #expect(end(-full) == .trailing)
    #expect(end(width) == .pin)
    #expect(end(-width) == .preview)
    #expect(end(-width, archive: false) == .trailing)
    #expect(swipe.offset == -button)
    swipe.settle(.trailing, archive: true)
    #expect(swipe.offset == -2 * button)
    swipe.drag(2 * button, width: width, archive: true)
    #expect(swipe.end(velocity: 0, width: width, archive: true) == .close)
    swipe.drag(-width, width: width, archive: true)
    swipe.settle(.close, archive: true)
    #expect(swipe.offset == 0 && swipe.end(velocity: -width, width: width, archive: true) == .close)
    swipe.drag(button, width: width, archive: true)
    swipe.settle(.leading, archive: true)
    swipe.drag(-button, width: width, archive: true)
    #expect(swipe.offset == 0)
}

@MainActor @Test func a3174_aSwipeIsBoundToOneLivePairingAndOneWorkspace() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    await host.set(snapshot: snapshot)
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    await phoneEventually("workspace is live") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let live = try #require(model.hosts.first)
    let row = try #require(PhoneRoot.drawerRows(hosts: [live], facts: [:], now: Date()).first)
    let owner = try #require(PhoneDrawerGroups.live(model).first)
    let target = try #require(PhoneDrawerSwipeTarget(row, on: owner, pinned: false))
    #expect(target.archive == row.archive && target.archive != nil)
    #expect(PhoneDrawerSwipeTarget(row, on: owner, pinned: true) != target)
    #expect(PhoneDrawerSwipeTarget(row, on: nil, pinned: false) == nil)
    var replaced = row
    replaced.workspace.created += 1
    #expect(PhoneDrawerSwipeTarget(replaced, on: owner, pinned: false) != target)
    #expect(replaced.currentHost(owner, in: model) == nil)
    replaced = row
    replaced.recordID = "elsewhere"
    #expect(PhoneDrawerSwipeTarget(replaced, on: owner, pinned: false) == nil)
    var moved = live
    moved.record.firstHostID = "another-pairing"
    func source(_ changed: PhoneHost) -> PhoneDrawerGroups {
        PhoneDrawerGroups(changed, machine: owner.machine, connection: model.connection(ofRecord: record.id))
    }
    #expect(PhoneDrawerSwipeTarget(row, on: source(moved), pinned: false) != target)
    #expect(row.currentHost(source(moved), in: model) == nil)
    moved.catchingUp = true
    #expect(PhoneDrawerSwipeTarget(row, on: source(moved), pinned: false) == nil)
    moved = live
    moved.work.workspaces[0].state = .archiving
    let busy = try #require(PhoneRoot.drawerRows(hosts: [moved], facts: [:], now: Date()).first)
    #expect(PhoneDrawerSwipeTarget(busy, on: owner, pinned: false) == nil)
    moved.work.workspaces[0].state = .archived
    #expect(PhoneRoot.drawerRows(hosts: [moved], facts: [:], now: Date()).isEmpty)
    await model.stop()
    #expect(row.currentHost(owner, in: model) == nil)
}
