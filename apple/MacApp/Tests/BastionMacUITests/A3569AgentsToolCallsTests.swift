import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a3569Entry(_ number: Int, status: BNToolStatus = .completed) -> ChatEntry {
    let item = BNItem.with {
        $0.itemID = "item-\(number)"
        $0.kind = .toolCall
        $0.toolKind = .read
        $0.status = status
        $0.title = "file-\(number).swift"
        $0.inputJson = #"{"file_path":"file-\#(number).swift"}"#
        $0.output = "Result \(number)"
    }
    return ChatEntry(id: item.itemID, turnID: "turn", tsMs: DashboardState.knownFrom + UInt64(number), body: .item(item))
}

@MainActor private final class A3569Scene {
    let dock: FixtureDock
    let model: DashboardModel
    let link: AgentsLink
    let agent: DashboardAgent
    var state = ChatState()

    init() throws {
        let fixture = try FixtureDock.chat()
        dock = fixture
        model = DashboardModel(style: fixture.style, defaults: MemoryDefaults())
        model.page = .agents
        let shown = try #require(fixture.chat.shown)
        let record = try #require(fixture.chat.record(of: shown))
        let front = DashboardAgent(id: shown.chatID, hostID: shown.hostID, workspaceID: shown.workspaceID,
                                   name: "First agent", model: record.model, task: "Inspect scores", status: .idle)
        agent = front
        link = AgentsLink(chat: dock.chat)
        state.chat = record
        state.entries = (0...7).map { a3569Entry($0) }
        dock.chat.sampleState = { [weak self] id in id == front.id ? self?.state : nil }
        model.read = { DashboardState(leads: [front]) }
        model.refresh()
        link.pin(front.id)
    }

    var detail: AgentsDetail { link.detail(of: agent, timeZone: model.timeZone, locale: model.locale) }
    func calls(_ kind: AgentsToolKind = .read) throws -> [AgentsToolCall] {
        try #require(link.toolSource(agent)).calls(of: kind, model: model)
    }
}

@MainActor @Test func a3569_loadedHistoryKeepsMoreThanTheSixStepSummaryAndFreshReplacements() throws {
    let scene = try A3569Scene()
    #expect(scene.detail.steps.count == AgentsData.stepCount)
    #expect(scene.detail.tools.first?.calls == 8)
    #expect(try scene.calls().map(\.id) == (0...7).reversed().map { "item-\($0)" })
    #expect(try scene.calls(.terminal).isEmpty)
    scene.state.entries[7] = a3569Entry(7, status: .running)
    #expect(try scene.calls().first?.output == "Waiting for the result…")
    scene.state.entries[7] = a3569Entry(7, status: .failed)
    let replaced = try #require(try scene.calls().first)
    #expect(replaced.failed && replaced.output == "Result 7")
    #expect(replaced.when == DashboardState.knownFrom + 7)
    scene.state.entries += [a3569Entry(8, status: .awaitingApproval), a3569Entry(9, status: .cancelled)]
    #expect(try scene.calls().first?.status == "stopped")
    #expect(try !scene.calls().contains { $0.id == "item-8" })
    scene.state.entries.append(a3569Entry(9))
    #expect(try !scene.calls().contains { $0.id == "item-9" })
}

@MainActor @Test func a3569_duplicateNamesDoNotMergeDifferentTools() throws {
    let scene = try A3569Scene()
    var other = a3569Entry(8)
    guard case .item(var item) = other.body else { Issue.record("Missing fixture tool"); return }
    item.toolKind = .other
    item.title = "Read"
    other.body = .item(item)
    scene.state.entries.append(other)
    #expect(scene.detail.tools.map(\.kind.name) == ["Read", "Read"])
    #expect(try scene.calls().count == 8)
    #expect(try scene.calls(.other("Read")).map(\.id) == ["item-8"])
}

@MainActor @Test func a3569_hostWorkspaceChatAndProjectGuardTheExactHeldRecord() throws {
    let scene = try A3569Scene()
    let source = try #require(scene.link.toolSource(scene.agent))
    #expect(scene.link.showsTools(source.id, in: scene.model))
    let original = scene.state.chat
    for change: (inout BNChat) -> Void in [
        { $0.workspaceID = "elsewhere" }, { $0.chatID = "changed" }, { $0.createdMs += 1 },
        { $0.agent = "another" }, { $0.nativeSessionID = "new" }, { $0.parentChatID = "parent" }
    ] {
        change(&scene.state.chat)
        #expect(!scene.link.showsTools(source.id, in: scene.model))
        scene.state.chat = original
    }
    let hosts = scene.dock.chat.hosts()
    var another = try #require(hosts.first { $0.chip.id == scene.agent.hostID })
    another.chip.id = "another"
    let duplicate = hosts + [another]
    scene.dock.chat.hosts = { duplicate }
    #expect(scene.link.toolSource(scene.agent) == nil)
    scene.dock.chat.hosts = { hosts }
    scene.link.focus(.init(hostID: scene.agent.hostID, projectID: "different"))
    #expect(!scene.link.showsTools(source.id, in: scene.model))
    #expect(scene.link.projectID?.projectID == "different")
}

@Test func a3569_inputOutputAndPrivacyRespectCutsAndMissingFields() {
    var line = ToolLine(id: "tool", verb: "Ran", name: "Run", isPath: false, status: .done,
                        command: "", output: "", outputCut: false, inputJSON: "")
    func call(_ cut: Bool = false) -> AgentsToolCall { AgentsToolCall(line: line, when: 0, inputCut: cut) }
    #expect(call().input == "No input recorded." && call().output == "No output recorded.")
    line.output = "A large message"
    line.outputCut = true
    #expect(call(true).input.contains("cut") && call().output.contains("cut"))
    line.outputCut = false
    line.status = .declined
    line.inputJSON = #"{"nested":[{"\u0063ookie":"hidden"}]}"#
    line.output = "Read .env in this folder"
    #expect(call().input == "Sensitive content hidden.")
    #expect(call().output == "Sensitive content hidden.")
    #expect(call().status == "denied")
    line.output = String(repeating: "z", count: AgentsRequest.mostShown + 1)
    #expect(call().output.contains("Too long"))
    line.output = "See [link](file)"
    line.inputJSON = #"{"query":"rank"}"#
    #expect(call().output == line.output && call().input == line.inputJSON)
}

@Test func a3569_keyboardOrderAndBoundaries() {
    for (key, result): (KeyEquivalent, Int) in [(.downArrow, 3), (.upArrow, 1), (.home, 0), (.end, 6)] {
        #expect(AgentsToolCall.destination(key, current: 2, count: 7) == result)
    }
    #expect(AgentsToolCall.destination(.upArrow, current: 0, count: 2) == 0)
    #expect(AgentsToolCall.destination(.downArrow, current: 1, count: 2) == 1)
    #expect(AgentsToolCall.destination(.downArrow, current: 0, count: 0) == nil)
}

@MainActor
private func a3569Node(_ root: NSView, _ suffix: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var queue: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let item = queue.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if item.accessibilityIdentifier?() == "dashboard.agents." + suffix { return item }
        queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3569_realTilesOpenAnInertCallAndCanReturnAtBothWidths() async throws {
    let scene = try A3569Scene()
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for width in [340, 548] {
        let tools = AgentsTools(model: scene.model, link: scene.link, state: scene.model.state,
                                front: scene.agent, detail: scene.detail, select: { _ in Issue.record("Unexpected agent change") })
        let root = NSHostingView(rootView: tools.padding().background(scene.model.look.well))
        let owner = host(root, size: NSSize(width: width, height: 560))
        defer { owner.close() }
        @MainActor func result() -> String {
            guard let node = a3569Node(root, "calls.output") else { return "" }
            let value: (() -> Any?)? = node.accessibilityValue
            return value?() as? String ?? node.accessibilityLabel?() ?? ""
        }
        try #require(a3569Node(root, "tool.0")?.accessibilityPerformPress?() == true)
        try await a923Until("newest loaded call") { result() == "Result 7" }
        try #require(a3569Node(root, "call.1")?.accessibilityPerformPress?() == true)
        try await a923Until("the previous call") { result() == "Result 6" }
        Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3569-\(width).png")
        try #require(a3569Node(root, "calls.back")?.accessibilityPerformPress?() == true)
        try await a923Until("back to the tool map") { a3569Node(root, "tool.0") != nil && a3569Node(root, "calls.output") == nil }
    }
}
