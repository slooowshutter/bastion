import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor private func a3746Setup() async throws -> A710Setup {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    var snapshot = phoneSnapshot(workspace: "ws-blend")
    snapshot.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = "org"
    snapshot.projects[0].originURL = "git@github.com:bern/bastion.git"
    snapshot.workspaces[0].createdMs = 1
    let mock = NeedsYouFixture.progress(nowMs: NeedsYouFixture.updatedMs)
    snapshot.workspaceProgress = mock.filter { $0.workspaceID == "ws-blend" }
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    await phoneEventually("A current branch with requested changes") {
        setup.model.hosts.first?.work.progress["ws-blend"] != nil && setup.model.hosts.first?.catchingUp == false
    }
    return setup
}

@MainActor @Test func a3746_outstandingReviewsRequireAnExactLiveReasonAndRepository() async throws {
    let setup = try await a3746Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let mac = try #require(model.hosts.first)
    let connection = try #require(model.connection(ofRecord: mac.id))
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let key = PhoneGitKey(recordID: mac.id, workspaceID: "ws-blend")
    let targets = NeedsYouShipping.live(rows, model: model)
    let changes = try #require(targets[key])
    #expect(changes.review?.number == 181 && changes.review?.reason == "Changes asked")
    #expect(changes.sheet(in: model) == .ship(key))
    #expect(NeedsYouShipping.live(rows + rows, model: model).isEmpty)
    let progress = try #require(mac.work.progress[key.workspaceID])
    let index = try #require(progress.left.firstIndex { $0.id == "reviews" })
    let step = progress.left[index]
    let id = key.workspaceID
    func item(_ host: PhoneHost) -> NeedsYouShipping? {
        guard let link = PhoneMachineLink(host.id, hosts: [host], connection: connection, generation: 1),
              let row = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first else { return nil }
        return NeedsYouShipping(row, on: link)
    }
    let invalid: [(inout PhoneHost) -> Void] = [
        { $0.work.progress[id]?.left.remove(at: index) }, { $0.work.progress[id]?.left.append(step) },
        { $0.work.progress[id]?.left[index].state = .unknown }, { $0.work.progress[id]?.left[index].state = .done },
        { $0.work.progress[id]?.left[index].who = .github }, { $0.work.progress[id]?.left[index].who = .you },
        { $0.work.progress[id]?.left[index].text = "" }, { $0.work.progress[id]?.left[index].url = "" },
        { $0.work.progress[id]?.left[index].url = "https://github.com/other/bastion/pull/181" },
        { $0.work.progress[id]?.left[index].url = "https://github.com/bern/bastion/pull/182" },
        { $0.work.progress[id]?.stage = .merged }, { $0.work.projects[0].originURL = "git@github.com:other/bastion.git" },
        { $0.work.workspaces += $0.work.workspaces }, { $0.work.chats[0].pendingApprovals = 1 },
        { $0.work.chats[0].state = .running }, { $0.catchingUp = true }, { $0.state = .disconnected }
    ]
    for edit in invalid {
        var changed = mac
        edit(&changed)
        #expect(item(changed) == nil)
    }
    var office = mac
    office.record.id = "office"
    office.record.name = "Office Mac"
    office.record.firstHostID = "paired-office"
    office.work.progress[id]?.left[index].who = .github
    office.work.progress[id]?.left[index].text = "Waits for a review"
    let waiting = try #require(item(office))
    #expect(waiting.review?.reason == "Waits for a review")
    let queue = NeedsYouValues.of(hosts: [mac, office], facts: [:], answers: .init(), now: Date(),
                                  shipping: [changes.id: changes, waiting.id: waiting])
    #expect(queue.manyMachines && queue.reviews.count == 2 && !queue.isEmpty)
    #expect(queue.count == 0 && queue.shippingCount == 0)
    #expect(NeedsYouFilter(kind: .decide).apply(to: queue).visible.isEmpty)
    #expect(NeedsYouFilter(kind: .test).apply(to: queue).visible.isEmpty)
    let onMac = NeedsYouFilter(kind: .do, recordID: mac.id).apply(to: queue)
    #expect(onMac.visible.reviews == [changes] && onMac.counts[.all] == 1)
    let project = try #require(onMac.projects.first)
    #expect(NeedsYouFilter(projectID: project.id).apply(to: queue).visible.reviews == [changes])
    let home = PhoneHomeNeeds(queue, machines: [])
    #expect(home.total == 2 && home.items.allSatisfy { $0.kind == .review })
    #expect(model.gitWatchers.isEmpty && model.chat == nil)
    model.modelListsConnection[mac.id, default: 0] += 1
    #expect(changes.sheet(in: model) == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3746_staleButtonDoesNotInspectAnotherReviewOrIssueACommand() async throws {
    let setup = try await a3746Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let targets = NeedsYouShipping.live(rows, model: model)
    let values = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date(), shipping: targets)
    let item = try #require(values.reviews.first)
    var inspected: [PhoneRootSheet] = []
    var actions = NeedsYouActions.none
    actions.showReview = { if let sheet = $0.sheet(in: model) { inspected.append(sheet) } }
    let screen = NeedsYouScreen(values: values, actions: actions).frame(width: PhoneTheme.Drawer.width)
    let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    let action = try #require(nodes.first { $0.id == "needsYou.review.\(item.id.recordID).\(item.id.workspaceID)" })
    let label = action.object.accessibilityLabel?() ?? ""
    #expect(label.contains("Changes asked") && label.contains("pull request 181") && label.contains("bastion"))
    #expect(label.contains("bern/standings-tie-break") && !label.contains("waiting for you"))
    #expect(!nodes.contains { $0.id == "needsYou.shipping" } && inspected.isEmpty)
    #expect(action.press())
    #expect(inspected == [.ship(item.id)])
    var progress = try #require(model.hosts.first?.work.progress[item.id.workspaceID])
    let index = try #require(progress.left.firstIndex { $0.id == "reviews" })
    progress.left[index].who = .github
    progress.left[index].text = "Waits for a review"
    progress.updatedMs += 1
    let changed = progress
    try await setup.host.pushHostEvent(.with { $0.workspaceProgressUpserted = changed })
    await phoneEventually("A new review at the same address") { model.hosts.first?.work.progress[item.id.workspaceID] == changed }
    #expect(item.sheet(in: model) == nil)
    #expect(action.press())
    #expect(inspected == [.ship(item.id)] && model.gitWatchers.isEmpty && model.chat == nil)
}
#endif
#endif
