import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a4453Hosts() -> A1802Hosts {
    let hosts = A1802Hosts()
    var work = WorkState()
    work.agents = AgentSamples.agents
    work.projects = ["Bastion", "FitFight"].map { name in
        BNProject.with {
            $0.name = name
            $0.kind = .git
            $0.projectID = "p-" + name.lowercased()
            $0.originURL = "https://example.test/unshown/\(name)"
        }
    }
    hosts.works["home"] = work
    hosts.works["work"] = work
    return hosts
}

@MainActor @Test func a4453_mountedReviewTracksTheChosenProjectAndLosesStaleLabels() async throws {
    let hosts = a4453Hosts()
    let (ideas, _) = try a1802Read(hosts, posts: [], ideas: [a1802Idea("i", "FitFight routes", minutesAgo: 1)])
    let model = try #require(hosts.model)
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    asks.defaults.set("p-bastion", forKey: DashboardAsks.projectKey("home"))
    asks.defaults.set("codex", forKey: DashboardAsks.agentKey("home"))
    let source = try #require(ideas.frontItem)
    var draft = asks.draft(for: source)
    draft.note = "Private planning details"
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    hosts.sent = []
    let root = NSHostingView(rootView: DashboardBuildSheet(look: model.look, draft: draft, hostName: "Home Mac") { asks.start($0) })
    let window = host(root, size: root.fittingSize)
    defer { window.close() }
    @MainActor func element(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let node = stack.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func summary() -> String {
        guard let node = element("build.summary") else { return "" }
        let read: (() -> Any?)? = node.accessibilityValue
        let value = read?()
        return [node.accessibilityLabel?(), value as? String, (value as? NSAttributedString)?.string]
            .compactMap { $0 }.joined(separator: " ")
    }
    try await a35Until("The reviewed destination") { summary().contains("Home Mac") && summary().contains("Bastion") }
    #expect(summary().contains("this idea") && summary().contains("Codex with your note"))
    #expect(!summary().contains(draft.note) && !summary().contains("unshown"))
    try #require(element("build.useProject")?.accessibilityPerformPress?() == true)
    try await a35Until("The new project") { summary().contains("FitFight") && !summary().contains("Bastion") }
    #expect(summary().contains("Codex") && hosts.sent.isEmpty)
    Attachment.record(try Snapshotter.png(of: root, size: root.frame.size), named: "a4453-build-summary.png")

    // Another project now has the same name. The other Mac still has a valid copy.
    hosts.works["home"]?.projects[0].name = "FitFight"
    model.objectWillChange.send()
    try await a35Until("Lost the ambiguous destination") { summary().contains(DashboardAsksWords.sheetText) }
    #expect(!summary().contains("FitFight") && !summary().contains("Work Mac") && hosts.sent.isEmpty)
}

@MainActor @Test func a4453_postSummaryChecksMachineAndLaunchWithoutReadingOrStarting() throws {
    let hosts = a4453Hosts()
    let post = a1802Post(#"{"data":{"id":"234","text":"A private post"}}"#, savedMinutesAgo: 1, seq: 1)
    let (ideas, _) = try a1802Read(hosts, posts: [post])
    let model = try #require(hosts.model)
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    let item = try #require(ideas.frontItem)
    var draft = asks.draft(for: item)
    hosts.sent = []
    func summary() -> String? { asks.buildSummary(draft, hostName: "Home Mac") }
    #expect(summary()?.contains("this post") == true && summary()?.contains("Claude Code") == true)
    #expect(summary()?.contains("private") == false && summary()?.contains("your note") == false)
    draft.agentID = "codex"
    #expect(summary()?.contains("Codex") == true)
    #expect(asks.buildSummary(draft, hostName: "Work Mac") == nil)
    hosts.ready.remove("home")
    #expect(summary() == nil)
    hosts.ready.insert("home")
    let home = try #require(hosts.works["home"])
    let index = try #require(home.agents.firstIndex { $0.agentID == "codex" })
    hosts.works["home"]?.agents[index].command.append("--changed")
    #expect(summary() == nil)
    hosts.works["home"] = home
    hosts.works["home"]?.projects[0].originURL += "/elsewhere"
    #expect(summary() == nil)
    hosts.works["home"] = home
    var changed = hosts.commands
    let connection = ObjectIdentifier(hosts)
    changed.connectionID = { _ in connection }
    DashboardCommands.register(changed, for: model)
    #expect(summary() == nil && hosts.sent.isEmpty)
}

@MainActor @Test func a4453_onlyAnExplicitCheckExplainsStartingAndUnavailableChats() throws {
    let hosts = a4453Hosts()
    let (ideas, _) = try a1802Read(hosts, posts: [], ideas: [a1802Idea("i", "A map", minutesAgo: 1)])
    let model = try #require(hosts.model)
    model.isFixture = true
    model.page = .ideas
    var opened = false
    model.openChat = { _ in opened = true }
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    let item = try #require(ideas.frontItem)
    let draft = asks.draft(for: item)
    hosts.sent = []
    asks.start(draft)
    var ask = BNAsk.with {
        $0.askID = draft.askID
        $0.door = "idea"
        $0.sourceID = item.id.key.id
        $0.projectID = draft.projectID
        $0.agent = draft.agentID
        $0.createdMs = 1
        $0.state = "starting"
    }
    try hosts.answerLast("home", .success(.ask(ask))) { if case .startBuild = $0 { true } else { false } }
    #expect(hosts.sent.count == 1 && !opened)
    func check(_ result: DashboardCommands.Answer) throws -> String {
        let count = hosts.sent.count
        let action = try #require(asks.receipt(for: item.id))
        action.open()
        #expect(hosts.sent.count == count + 1)
        try hosts.answerLast("home", result) { if case .listAsks = $0 { true } else { false } }
        #expect(hosts.sent.count == count + 1 && !opened && model.page == .ideas)
        return try #require(asks.receipt(for: item.id)?.message)
    }
    let waiting = try check(.success(.asks(.with { $0.asks = [ask] })))
    #expect(waiting.contains("Open chat again") && waiting.contains("Asks"))
    ask.state = "started"
    let missing = try check(.success(.asks(.with { $0.asks = [ask] })))
    #expect(missing.contains("Asks") && !missing.contains("Open chat again"))
    let refused = try check(.failure(DashboardCommandFailure("Private planning details")))
    #expect(refused.contains("Asks") && !refused.contains("Private"))
    asks.openAsks()
    #expect(model.page == .asks && !opened)
}
