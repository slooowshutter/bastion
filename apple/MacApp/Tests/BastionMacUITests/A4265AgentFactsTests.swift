import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4265Text(_ key: String, on board: DashboardController) -> String? {
    board.view.layoutSubtreeIfNeeded()
    var nodes: [AnyObject] = [board.view]
    var seen = Set<ObjectIdentifier>()
    while let item = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if item.accessibilityIdentifier?() == "agents.facts." + key {
            let value: (() -> Any?)? = item.accessibilityValue
            return value?() as? String ?? item.accessibilityLabel?()
        }
        nodes += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a4265_pinnedDetailsIdentifyTheDirectParentVerifiedWorkspaceAndLocalClock(_ layout: PageLayout) async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: prior), with: key) }

    let org = BastionID.make(), project = BastionID.make(), space = BastionID.make()
    let root = BastionID.make(), parent = BastionID.make(), child = BastionID.make()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let stamp: UInt64 = 1_800_000_000_000
    var snapshot = BNHostSnapshot()
    snapshot.organizations = [.with { $0.organizationID = org; $0.name = "Studio" }]
    snapshot.agents = [.with { $0.agentID = "review"; $0.kind = .codex; $0.name = "Reviewer" }]
    snapshot.projects = [.with {
        $0.projectID = project; $0.organizationID = org; $0.name = "Calendar"; $0.kind = .git
        $0.createdMs = stamp - 300_000; $0.icon.lookedMs = stamp
    }]
    snapshot.workspaces = [.with {
        $0.projectID = project; $0.workspaceID = space; $0.name = "Schedule"
        $0.state = .ready; $0.createdMs = stamp - 200_000
    }]
    snapshot.chats = [root, parent, child].map { id in
        .with {
            $0.chatID = id; $0.agent = "review"; $0.workspaceID = space
            $0.parentChatID = id == child ? parent : (id == parent ? root : "")
            $0.title = id == child ? "Check dates" : (id == parent ? "Update calendar" : "Plan trip")
            $0.state = .running; $0.lastSeq = 2; $0.createdMs = stamp - 150_000
            $0.turnStartedMs = stamp - 30_000; $0.activeMs = stamp - 10_000
        }
    }
    let requests = Shared<[BNCommand]>([])
    try await withFixApp(snapshot: snapshot, answer: { command in
        requests.change { $0.append(command) }
        return nil
    }) { app, dock in
        let host = "rec-box"
        try await a35Until("the in-memory Mac's three chats") { app.hosts[host]?.work.chats.count == 3 }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { layout }
        model.clock = { now }
        model.timeZone = .gmt
        app.hosts[host]?.clockOffset = 60
        dock.controller.window?.setContentSize(NSSize(width: 1152, height: 1600))
        dock.controller.openDashboard(page: .agents, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let link = AgentsLink.of(model)
        let lead = try #require(AgentsData.agent(root, in: model.state))
        try #require(link.pin(lead, in: model.state))
        let local = model.clock(of: now.addingTimeInterval(-90))
        try await a923Until("the selected agent's workspace and local start") {
            a4265Text("workspace", on: board) == "Workspace · Schedule" &&
                a4265Text("start", on: board) == "Started at \(local)"
        }
        #expect(a4265Text("role", on: board) == "Reviewer · Codex on Box")
        #expect(a4265Text("parent", on: board) == nil)
        let watches = app.chat.followedChats
        let nested = try #require(AgentsData.agent(child, in: model.state))
        try #require(link.pin(nested, in: model.state))
        try await a923Until("the direct parent instead of the flattened root") {
            a4265Text("parent", on: board) == "Started by Update calendar"
        }
        #expect(AgentsDetailFacts(lead, in: model, link: link) == nil)
        let original = try #require(app.hosts[host])
        let parentIndex = try #require(original.work.chats.firstIndex { $0.chatID == parent })
        let childIndex = try #require(original.work.chats.firstIndex { $0.chatID == child })
        for change: (inout WorkState) -> Void in [
            { $0.workspaces += $0.workspaces }, { $0.projects += $0.projects },
            { $0.agents += $0.agents }, { $0.chats += $0.chats },
            { $0.workspaces[0].name = space }, { $0.workspaces[0].name = "Bad\u{202e}label" },
            { $0.workspaces[0].createdMs += 1 }, { $0.workspaces[0].moveID = "moving" },
            { $0.chats[parentIndex].workspaceID = BastionID.make() }, { $0.chats[parentIndex].title = "Renamed" },
            { $0.chats[childIndex].parentChatID = root }, { $0.chats[childIndex].pendingApprovals = 1 },
        ] {
            var updated = original
            change(&updated.work)
            app.hosts[host] = updated
            #expect(AgentsDetailFacts(nested, in: model, link: link) == nil)
            app.hosts[host] = original
        }
        app.hosts[host]?.verifiedClockOffset = nil
        model.refresh()
        try await a923Until("lost host timing removes the local time, preserving verified context") {
            a4265Text("start", on: board) == nil && a4265Text("parent", on: board) == "Started by Update calendar"
        }
        #expect(app.chat.followedChats == watches)
        #expect(!requests.value.contains {
            switch $0.body {
            case .usageQuery, .checkedChatAction: true
            default: false
            }
        })
        #expect(dock.controller.window?.isVisible != true && dock.controller.window?.attachedSheet == nil)
    }
}
