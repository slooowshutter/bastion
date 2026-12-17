import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4584_retainedMenuRequiresTheSameMacProjectAndBothOrganizations() async throws {
    let rig = A927Rig.web()
    let server = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let menu = try a927Menu(window.root, ProjectSettingsID.organization)
    let original = rig.work.hosts
    @MainActor func reject(_ change: (inout [WorkHost]) -> Void) {
        var hosts = original()
        change(&hosts)
        rig.work.hosts = { [hosts] in hosts }
        menu.performActionForItem(at: 0)
        #expect(rig.actions.isEmpty)
        rig.work.hosts = original
    }
    reject { $0[0].chip.name = "Replacement Mac" }
    reject { $0.append(rig.hosts[0]) }
    reject { $0[0].work.projects[0].createdMs += 1 }
    reject { $0[0].work.projects[0].originURL = "https://example.org/other" }
    reject { $0[0].work.projects[0].organizationID = "o1" }
    reject { $0[0].work.projects.append(rig.hosts[0].work.projects[0]) }
    reject { $0[0].work.organizations[1].createdMs += 1 }
    reject { $0[0].work.organizations[0].createdMs += 1 }
    reject { $0[0].work.organizations[0].gitName = "New identity" }
    reject { $0[0].work.organizations.removeFirst() }
    reject { $0[0].work.organizations.removeLast() }
    reject { $0[0].work.organizations.append(makeOrganization("o1", "Other")) }
    reject { $0[0].work.organizations.append(makeOrganization("o2", "Other")) }
    reject { $0[0].work.organizations.append(makeOrganization("other", "Personal")) }
    let connection = rig.work.connection
    rig.work.connection = { _ in nil }
    menu.performActionForItem(at: 0)
    rig.work.connection = connection
    #expect(rig.actions.isEmpty)

    // A valid pick still uses the existing form. A second click cannot resubmit the pending move.
    menu.performActionForItem(at: 0)
    menu.performActionForItem(at: 0)
    #expect(rig.actions.count == 1)
    try await a35Until("the organization update") { await server.updates.count == 1 }
    let update = try #require(await server.updates.first)
    #expect(update.projectID == "p-fitfight" && update.organizationID == "o1")
    #expect(update.name == "fitfight" && update.branchPrefix == "bern/")
    #expect(!update.hasSettings && !update.approveSetup)
    await rig.stop()
}

@MainActor @Test func a4584_choosingAnOrganizationCommitsTheCurrentFieldFirst() async throws {
    let rig = A927Rig.web()
    let server = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    try a927Typing(window, .branchPrefix, "kept/")
    let menu = try a927Menu(window.root, ProjectSettingsID.organization)
    menu.performActionForItem(at: 0)
    #expect(rig.actions.count == 2)
    try await a35Until("the field and organization updates") { await server.updates.count == 2 }
    let updates = await server.updates
    #expect(updates.map(\.organizationID) == ["o2", "o1"])
    #expect(updates.allSatisfy { $0.branchPrefix == "kept/" && !$0.hasSettings && !$0.approveSetup })
    await rig.stop()
}

@MainActor @Test func a4584_aNewWelcomeOnTheSameConnectionRetiresAnOpenMenu() async throws {
    try await withFixApp { app, _ in
        let id = "rec-box"
        let link = A3997Fixture(kind: "fixture")
        var record = try #require(app.hosts[id]?.record)
        record.firstHostID = link.hostID
        app.dialer = { _ in link }
        try await app.addHost(record)
        try await a35Until("the initial project host") {
            guard let generation = app.dashboardGeneration(id) else { return false }
            return app.hosts[id]?.toolSnapshotGeneration == generation && LiveMachineTarget.resolve(id, in: app)?.welcome == link.hostID
        }
        let connection = try #require(app.hosts[id]?.connection)
        let visit = try #require(app.dashboardGeneration(id))
        @MainActor func offer() {
            app.hosts[id]?.work.organizations = [makeOrganization("o1", "Personal"), makeOrganization("o2", "Work")]
            app.hosts[id]?.work.projects = [a927Project("repo", "Notes")]
            app.work.render()
        }
        offer()
        let window = try A927Window(source: nil, app: app)
        defer { window.finish() }
        let old = try a927Menu(window.root, ProjectSettingsID.organization)
        let ref = try #require(app.work.settingsProject)
        await link.wire.cut(1)
        try await a35Until("a new welcome for the same host") {
            guard let generation = app.dashboardGeneration(id), generation != visit else { return false }
            return app.hosts[id]?.toolSnapshotGeneration == generation
                && LiveMachineTarget.resolve(id, in: app)?.welcome == link.hostID
        }
        offer()
        #expect(app.hosts[id]?.connection === connection)
        old.performActionForItem(at: 1)
        #expect(!app.work.isSaving(ref))
        window.layout()
        let current = try a927Menu(window.root, ProjectSettingsID.organization)
        current.performActionForItem(at: 1)
        #expect(app.work.isSaving(ref))
        func receivedUpdates() async -> [BNUpdateProject] {
            await link.wire.commands.compactMap { item in
                if case .updateProject(let update) = item.command.body { return update }
                return nil
            }
        }
        try await a35Until("only the new menu sends an update") { await receivedUpdates().count == 1 }
        let updates = await receivedUpdates()
        #expect(updates.count == 1 && updates.first?.organizationID == "o2")
    }
}
