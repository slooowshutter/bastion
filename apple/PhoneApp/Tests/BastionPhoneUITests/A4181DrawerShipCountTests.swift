import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a4181_shipNoteNeverInflatesTheUrgentBadgeOrSurvivesAStaleSnapshot() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    var mac = try #require(setup.model.hosts.first)
    mac.work.projects[0].kind = .git
    let workspace = try #require(mac.work.workspaces.first { $0.projectID == mac.work.projects[0].projectID })
    let target = try #require(PhoneArchiveTarget(workspace, on: mac))
    var queue = NeedsYouChiefSample.values()
    let urgent = queue.count
    #expect(urgent > 0)
    queue.merges = []
    queue.proposals = []
    queue.stale = false
    #expect(queue.shippingNote == nil)
    queue.merges = [NeedsYouMerge(target: target, machine: .home, number: 7)]
    #expect(queue.count == urgent)
    #expect(queue.shippingNote == "1 ready to ship")
    #expect(PhoneDrawer.placeLabel("Needs you", badge: queue.count, note: queue.shippingNote)
            == "Needs you, \(urgent) to answer, 1 ready to ship")
    queue.stale = true
    #expect(queue.shippingNote == nil)
    #expect(queue.count == urgent)
}
#endif

@MainActor @Test func a4181_voiceOverKeepsPlacesAndUrgentOnlyLabels() {
    #expect(PhoneDrawer.placeLabel("Needs you", badge: 0, note: "3 ready to ship") == "Needs you, 3 ready to ship")
    #expect(PhoneDrawer.placeLabel("Needs you", badge: 2, note: nil) == "Needs you, 2")
    #expect(PhoneDrawer.placeLabel("Needs you", badge: 0, note: nil) == "Needs you")
    #expect(PhoneDrawer.placeLabel("Chief", badge: 0, note: "Working") == "Chief, Working")
}
