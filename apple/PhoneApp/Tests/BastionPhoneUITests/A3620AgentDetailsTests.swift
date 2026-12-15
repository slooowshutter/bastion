import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3620Model(_ temp: PhoneTempFolder) async throws -> PhoneModel {
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("current fixture") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    return model
}

@MainActor private func a3620Home(_ host: PhoneHost) -> PhoneHomeValues {
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())
    return PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
}

@MainActor @Test func a3620_workspaceTeamAndAgentChangesInvalidateThePreciseSelection() async throws {
    let temp = try PhoneTempFolder().make()
    let model = try await a3620Model(temp)
    defer { Task { await model.stop(); temp.remove() } }
    var host = try #require(model.hosts.first)
    let connection = try #require(model.connection(ofRecord: host.id))
    let child = try #require(host.work.chats.firstIndex { $0.chatID == "tab-review" })
    let parent = try #require(host.work.chats.firstIndex { $0.chatID == "tab-rule" })
    let space = try #require(host.work.workspaces.firstIndex { $0.workspaceID == "ws-tie" })
    host.work.chats[child].parentChatID = "tab-rule"
    let initial = host
    func details() -> PhoneAgentDetails {
        let source = PhoneDrawerGroups(host, machine: "Home", connection: connection)
        return PhoneAgentDetails(home: a3620Home(host), hosts: [host], sources: [source], generations: [:])
    }
    let list = details()
    let target = try #require(list.working[host.id]?.first { $0.chat.id == "tab-review" }?.target)
    let selected = try #require(list.current(target))
    #expect(selected.target.parent?.id == "tab-rule" && selected.state == "Running")
    #expect(list.agents(selected.row).count == 3)
    host.work.chats[child].state = .idle
    #expect(details().current(target)?.state == "Idle")
    host.work.chats[child].state = .exited
    #expect(details().current(target) == nil)
    host = initial
    host.work.chats[child].parentChatID = "tab-badge"
    #expect(details().current(target) == nil)
    host = initial
    host.work.chats[parent].createdMs += 1
    #expect(details().current(target) == nil)
    host = initial
    host.work.chats[child].nativeSessionID = "other"
    #expect(details().current(target) == nil)
    host = initial
    host.work.chats[child].agent = "codex"
    #expect(details().current(target) == nil)
    host = initial
    host.work.chats.append(host.work.chats[child])
    #expect(details().current(target) == nil)
    host = initial
    host.work.workspaces[space].branch = "moved"
    #expect(details().current(target) == nil)
    host = initial
    host.work.workspaces[space].state = .archived
    #expect(details().current(target) == nil)
    host = initial
    host.host.epoch = target.epoch &+ 1
    #expect(details().current(target) == nil)
    host = initial
    host.record.firstHostID = "replacement"
    #expect(details().current(target) == nil)
    host = initial
    host.catchingUp = true
    #expect(details().current(target) == nil)
    host.catchingUp = false
    host.state = .disconnected
    #expect(details().current(target) == nil)
}

@MainActor @Test func a3620_choosingFromAMacNeverReplacesTheWatchedChatOrApproval() async throws {
    let temp = try PhoneTempFolder().make()
    let model = try await a3620Model(temp)
    defer { Task { await model.stop(); temp.remove() } }
    let host = try #require(model.hosts.first)
    model.watchChat("tab-rule", on: host.id)
    await phoneEventually("current approval") { model.chat?.state.approvals.isEmpty == false && !model.chatCatchingUp }
    let watch = try #require(model.chat)
    let home = a3620Home(host)
    let controls = PhoneAgentControls(model)
    let details = controls.details(in: home)
    let working = try #require(details.working[host.id])
    let agent = try #require(working.first { $0.row.workspace.id == "ws-ide" })
    #expect(working.count > 1)
    #if os(macOS)
    var choice: PhoneAgentDetails.Target?
    let item = PhoneAgentDetailButton(agents: [agent], id: "working", context: agent.row.workspace.name) {
        choice = controls.details(in: home).current($0.target)?.target
    }
    let (window, root) = PhoneSnapshot.laidOutView(of: item.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let button = try #require(a3012Nodes(root).first { $0.id == "inspect.working" })
    #expect(button.object.accessibilityLabel?()?.contains("Open in Agents") == true)
    #expect(button.press())
    #expect(choice == agent.target)
    #endif
    model.modelListsConnection[host.id, default: 0] += 1
    #expect(controls.details(in: home).current(agent.target) == nil)
    #expect(model.chat === watch && !watch.state.approvals.isEmpty)
}
