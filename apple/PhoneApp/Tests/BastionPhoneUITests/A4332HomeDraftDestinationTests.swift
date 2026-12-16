import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor @Test func a4332_homeShowsOnlyTheSelectedDraftsCurrentProjectAndMac() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    var other = snapshot.projects[0]
    other.projectID = "proj-2"
    snapshot.projects.append(other)
    await home.set(snapshot: snapshot)
    await office.set(snapshot: snapshot)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let a = try await pairedRecord(id: "home", host: home, keys: keys)
    let b = try await pairedRecord(id: "office", url: url, host: office, keys: keys)
    try folder.records.save([a, b])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: $0.port == url.port ? office : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let start = PhoneWorkspaceStart(model: model)
    let footer = PhoneHomeStart(start: start) { Issue.record("Displaying the draft must not open it") }
    await phoneEventually("paired projects") { start.projects.count == 4 }
    #expect(footer.draftDestination == nil && start.target == nil)
    let first = try #require(start.projects.first { $0.id.recordID == a.id && $0.id.projectID == other.projectID })
    let second = try #require(start.projects.first { $0.id.recordID == b.id && $0.id.projectID == other.projectID })
    start.select(first)
    #expect(footer.draftDestination == nil)
    start.draft = "For home"
    let label = try #require(footer.draftDestination)
    #expect(label == "bastion (2) · " + PhoneArchiveActions.live(model).machine(a.id, named: a.name))
    start.select(second)
    #expect(start.draft.isEmpty && footer.draftDestination == nil)
    start.draft = "For office"
    let officeLabel = try #require(footer.draftDestination)
    #expect(officeLabel != label && officeLabel == start.projectLabel(second, in: start.projects))
    start.select(first)
    #expect(start.draft == "For home" && footer.draftDestination == label)
    model.modelListsConnection[a.id, default: 0] += 1
    #expect(footer.draftDestination == nil && start.draft == "For home")
    start.select(second)
    try await office.pushHostEvent(.with { $0.projectRemoved.id = other.projectID })
    await phoneEventually("selected project removed") { start.projects.count == 3 }
    #expect(footer.draftDestination == nil && start.draft == "For office" && !start.canReview)
    for mac in [home, office] {
        #expect(await mac.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
    }
    await model.stop()
}

#if os(macOS)
@MainActor @Test func a4332_narrowFooterKeepsTheDraftReachableAfterAnAmbiguousReplacement() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let host = PhoneTestHost()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    await host.set(snapshot: snapshot)
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    let start = PhoneWorkspaceStart(model: model)
    await phoneEventually("project available") { start.projects.count == 1 }
    start.select(try #require(start.projects.first))
    start.draft = "Private message"
    var taps = 0
    let footer = PhoneHomeStart(start: start) { taps += 1 }
    func check(_ destination: String?) throws {
        let view = footer.frame(width: 320)
        let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let button = try #require(a3012Nodes(root).first { $0.id == "home.start" })
        let value: String? = button.object.accessibilityValue?() ?? nil
        #expect(button.object.accessibilityLabel?() == "Continue workspace draft")
        #expect((value ?? "") == (destination ?? ""))
        let before = taps
        #expect(button.press() && taps == before + 1)
    }
    try check("bastion · Home Mac")
    snapshot.projects.append(snapshot.projects[0])
    await host.set(snapshot: snapshot)
    model.add(record)
    await phoneEventually("ambiguous projects") { model.hosts.first?.work.projects.count == 2 }
    #expect(start.projects.isEmpty && footer.draftDestination == nil)
    try check(nil)
    #expect(start.draft == "Private message" && start.workspace == nil && start.chat == nil)
    #expect(await host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
    await model.stop()
}
#endif
