#if os(macOS)
import AppKit
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4396_sameNamedProjectsShowTheMacAndStableProjectNumberOnTheButton() async throws {
    let name = "A project name that wraps onto several lines"
    let first = PhoneProject(recordID: "a", projectID: "one", name: name, machine: .home)
    let second = PhoneProject(recordID: "a", projectID: "two", name: name, machine: .home)
    let other = PhoneProject(recordID: "b", projectID: "two", name: name, machine: .home)
    let unique = PhoneProject(recordID: "b", projectID: "only", name: "Unique", machine: .home)
    var picked: [PhoneProject] = []
    let sheet = NewWorkspaceSheet(
        projects: [other, second, first, unique], hostsAway: [], hosts: ["Home Mac", "Home Mac"],
        make: { picked.append($0) })
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let buttons = a3012Nodes(root).filter { $0.id?.hasPrefix("newWorkspace.project.") == true }
    let labels: [String] = buttons.compactMap { $0.object.accessibilityLabel?() ?? nil }
    #expect(labels == ["\(name) · Home Mac (2)", "\(name) (2) · Home Mac (1)",
                       "\(name) (1) · Home Mac (1)", "Unique, on Home Mac"])
    #expect(picked.isEmpty)
    let button = try #require(buttons.first { $0.object.accessibilityLabel?() == "\(name) (2) · Home Mac (1)" })
    #expect(button.id == "newWorkspace.project.two")
    #expect(button.press())
    await phoneEventually("explicit project selection") { !picked.isEmpty }
    #expect(picked == [second])
}

@MainActor @Test func a4396_aRetainedChoiceCannotUseAChangedNumberEvenIfItsProjectStillExists() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let other = PhoneTestHost()
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let a = try await pairedRecord(id: "home", host: home, keys: keys)
    let b = try await pairedRecord(id: "other", url: url, host: other, keys: keys)
    try folder.records.save([a, b])
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    var second = snapshot.projects[0]
    second.projectID = "proj-2"
    snapshot.projects.append(second)
    await home.set(snapshot: snapshot)
    await other.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: $0.port == url.port ? other : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let start = PhoneWorkspaceStart(model: model)
    await phoneEventually("both Macs have both projects") { start.projects.count == 4 }
    let target = try #require(start.projects.first { $0.id.recordID == b.id && $0.id.projectID == second.projectID })
    var picked: [PhoneProject] = []
    func show() -> (NSWindow, NSView) {
        let sheet = NewWorkspaceSheet(
            projects: start.projects.reversed().map(\.choice), hostsAway: [], hosts: [a.name, b.name],
            make: { picked.append($0) }, model: model)
        return PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    }
    let (oldWindow, oldRoot) = show()
    defer { oldWindow.orderOut(nil) }
    let oldLabel = start.projectLabel(target, in: start.projects)
    let retained = try #require(a3012Nodes(oldRoot).first { $0.object.accessibilityLabel?() == oldLabel })
    #expect(retained.id == "newWorkspace.project.proj-2")
    #expect(picked.isEmpty)

    try await other.pushHostEvent(.with { $0.projectRemoved.id = snapshot.projects[0].projectID })
    await phoneEventually("sibling removed") { start.projects.count == 3 }
    #expect(target.current(model) != nil)
    _ = retained.press()
    let (window, root) = show()
    defer { window.orderOut(nil) }
    let updated = start.projectLabel(target, in: start.projects)
    #expect(updated != oldLabel && picked.isEmpty)
    let fresh = try #require(a3012Nodes(root).first { $0.object.accessibilityLabel?() == updated })
    #expect(fresh.press())
    await phoneEventually("current row is accepted") { !picked.isEmpty }
    #expect(picked == [target.choice])
    for host in [home, other] {
        #expect(await host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
    }
    await model.stop()
}
#endif
