import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3718_verifyEachProjectAndEachArchiveThroughConfirmation() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    var archived = snapshot.projects[0]
    archived.projectID = "archive-only"
    archived.originURL = "git@github.com:team/archive.git"
    var empty = archived
    empty.projectID = "empty"
    empty.originURL = "https://github.com/team/other?query"
    snapshot.projects += [archived, empty]
    var saved = snapshot.workspaces[0]
    saved.projectID = archived.projectID
    saved.workspaceID = "saved"
    saved.state = .archived
    saved.archivedMs = 1_000
    var other = saved
    other.projectID = snapshot.projects[0].projectID
    other.workspaceID = "other"
    snapshot.workspaces += [saved, other]
    await home.set(snapshot: snapshot)
    await office.set(snapshot: snapshot)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let local = try await pairedRecord(id: "home", name: "Mac", host: home, keys: keys)
    let remote = try await pairedRecord(id: "office", name: "Mac", url: url, host: office, keys: keys)
    try folder.records.save([local, remote])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: $0 == url ? office : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop() } }
    await phoneEventually("Both Macs ready") {
        model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp }
    }
    func contents() -> PhoneDrawerValues {
        PhoneDrawerValues(
            rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()),
            place: .workspace(recordID: local.id, workspaceID: "ws-1", chatID: "chat-1"), groupHosts: PhoneDrawerGroups.live(model))
    }
    let values = contents()
    let projects = PhoneRailProject.list(values, hosts: model.hosts)
    #expect(projects.count == 6)
    let panel = try #require(projects.first { $0.id.record == remote.id && $0.id.project == archived.projectID })
    #expect(panel.scoped(values).rows.isEmpty)
    #expect(panel.id.repository == "team/archive")
    let blank = try #require(projects.first { $0.id.record == remote.id && $0.id.project == empty.projectID })
    #expect(blank.id.repository == nil && blank.state == nil)
    let project = try #require(panel.startTarget(in: model, busy: false))
    let emptyProject = try #require(blank.startTarget(in: model, busy: false))
    let connection = try #require(model.connection(ofRecord: remote.id))
    let epoch = try #require(panel.id.epoch)
    let now = Date(timeIntervalSince1970: 3601)
    var host = try #require(project.current(model))
    typealias Row = PhoneRailArchive.Row
    #expect(Row.list(emptyProject, on: host, now: now)?.isEmpty == true)
    let otherMac = try #require(model.hosts.first { $0.id == local.id })
    #expect(Row.list(project, on: otherMac, now: now) == nil)
    let rows = try #require(Row.list(project, on: host, now: now))
    #expect(rows.map(\.id) == [PhoneGitKey(recordID: remote.id, workspaceID: saved.workspaceID)])
    let item = try #require(rows.first)
    #expect(item.eligible && item.detail(now).contains("1h ago"))
    let choice = PhoneRailArchive.Choice(row: item, project: project, epoch: epoch, connection: connection)
    #expect(choice.current(model))
    #expect(Row.list(project, on: host, now: Date(timeIntervalSince1970: 0))?.first?.eligible == false)
    var progress = BNWorkspaceProgress()
    progress.workspaceID = saved.workspaceID
    progress.left = [.with { $0.id = "pr_open"; $0.url = "https://github.com/team/archive/pull/42" }]
    host.work.progress[saved.workspaceID] = progress
    #expect(Row.list(project, on: host, now: now)?.first?.number == 42)
    host.work.progress[saved.workspaceID]?.left[0].url = "https://github.com/team/elsewhere/pull/42"
    #expect(Row.list(project, on: host, now: now)?.first?.number == nil)
    host.work.workspaces.append(saved)
    #expect(Row.list(project, on: host, now: now) == nil)

    #if os(macOS)
    let view = PhoneRailArchive(project: project, epoch: epoch, model: model, undo: PhoneArchiveUndo(),
                                restoring: .constant(nil), active: { true }).frame(width: 260)
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let toggle = try #require(a3012Nodes(root).first { $0.id == "rail.archived" })
    #expect(toggle.object.accessibilityLabel?()?.contains("1") == true)
    #expect(!a3012Nodes(root).contains { $0.id == "rail.restore.office.saved" })
    #expect(toggle.press())
    await phoneEventually("Only this archive can be restored") {
        a3012Nodes(root).contains { $0.id == "rail.restore.office.saved" }
    }
    #endif
    saved.archivedMs += 1
    try await office.pushHostEvent(.with { $0.workspaceUpserted = saved })
    await phoneEventually("A newer archive invalidates the old answer") { !choice.current(model) }
    let changed = try #require(project.current(model))
    let entries = try #require(Row.list(project, on: changed, now: now))
    let latest = try #require(entries.first)
    let pending = PhoneRailArchive.Choice(row: latest, project: project, epoch: epoch, connection: connection)
    #expect(pending.current(model))
    model.modelListsConnection[remote.id, default: 0] += 1
    #expect(!pending.current(model))
    for mac in [home, office] {
        let writes = await mac.commands.filter { if case .restoreWorkspace = $0 { return true }; return false }
        #expect(writes.isEmpty)
    }
}
