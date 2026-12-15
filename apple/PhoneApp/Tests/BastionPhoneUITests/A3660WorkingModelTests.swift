import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private struct A3660Running {
    var values = ChatValues.sample
    var host = NeedsYouChiefSample.host
    var state = ChatState()
    var lists = ModelLists()

    init() {
        host.record = FixtureHost.record
        host.host.epoch = 1
        host.state = .ready
        host.row = nil
        host.catchingUp = false
        let snapshot = phoneSnapshot(workspace: values.workspace.id, chatState: .running, lastSeq: 1)
        host.work = WorkState()
        host.work.agents = AgentSamples.agents
        host.work.workspaces = snapshot.workspaces
        var chat = snapshot.chats[0]
        chat.agent = "claude"
        chat.model = "opus"
        host.work.chats = [chat]
        state.chat = chat
        state.lastSeq = chat.lastSeq
        values.recordID = host.id
        values.chatID = chat.chatID
        values.modelID = chat.model
        values.tabs = [PhoneChatTab(id: chat.chatID, title: chat.title, state: .working, selected: true)]
        values.blocks = []
        values.running = true
        lists.remember(AgentSamples.claudeModels, host: host.id, agent: chat.agent)
    }

    var label: String? {
        var chat = values
        chat.workingModel = PhoneWorkingModel.resolve(chat, state: state, host: host, lists: lists)
        return PhoneWorkingLine.label(for: chat)
    }

    mutating func item(_ id: String, kind: BNItemKind, model: String = "") {
        var item = BNItem()
        item.kind = kind
        item.itemID = id
        item.model = model
        var entry = ChatEntry(id: id, turnID: "turn", tsMs: 1, body: .item(item))
        entry.isStreaming = kind == .assistantText
        state.entries.append(entry)
    }
}

@MainActor @Test func a3660_explicitSelectionIsDifferentFromALiveStreamingModel() throws {
    var running = A3660Running()
    #expect(running.label == "Working… · Selected model: Opus 5.5")
    running.item("owner", kind: .userMessage)
    running.item("answer", kind: .assistantText, model: "opus")
    let active = try #require(running.label)
    #expect(active == "Opus 5.5 is working")
    #if os(macOS)
    let line = PhoneWorkingLine(label: active).frame(width: 284).environment(\.phoneStillPicture, true)
    let (window, root) = PhoneSnapshot.laidOutView(of: line, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let node = try #require(a3012Nodes(root).first { $0.id == "chat.working" })
    // AppKit exposes static text through AXValue, buttons through AXLabel.
    let value = NSSelectorFromString("accessibilityValue")
    let object = try #require(node.object as? NSObject)
    let text = object.responds(to: value) ? object.perform(value)?.takeUnretainedValue() as? String : nil
    let label = node.object.accessibilityLabel?() ?? nil
    #expect(label == active || text == active)
    #endif
    let original = running
    running.state.entries[0].turnID = "previous"
    #expect(running.label == "Working… · Selected model: Opus 5.5")
    running = original
    running.state.entries[1].isStreaming = false
    #expect(running.label == "Working… · Selected model: Opus 5.5")
    running = original
    running.item("other", kind: .assistantText, model: "sonnet")
    #expect(running.label == "Working…")
    running = original
    let step = PhoneStep(id: "step", kind: .read, label: "", preview: "", status: .running)
    running.values.blocks = [PhoneChatEntry(id: "steps", block: .tool(title: "", status: "running", steps: [step]))]
    #expect(running.label == "Reading the code…")
    running.values.blocks.append(PhoneChatEntry(id: "answer", block: .agentText([])))
    #expect(running.label == nil)
}

@MainActor @Test func a3660_fallbackWhenTheCurrentModelOrSourceIsUncertain() {
    let changes: [(inout A3660Running) -> Void] = [
        { $0.values.recordID = "other" }, { $0.values.tabs[0].selected = false },
        { $0.values.modelID = "" }, { $0.state.chat.model = "sonnet" },
        { $0.state.chat.agent = "codex" }, { $0.state.chat.state = .starting },
        { $0.state.chat.state = .compacting }, { $0.state.chat.pendingApprovals = 1 },
        { $0.state.lastSeq = 0 }, { $0.host.host.epoch = nil }, { $0.host.state = .disconnected },
        { $0.host.catchingUp = true }, { $0.host.work.chats.removeAll() },
        { $0.host.work.chats.append($0.state.chat) }, { $0.lists.markStale(host: $0.host.id) }
    ]
    for apply in changes {
        var running = A3660Running()
        apply(&running)
        #expect(running.label == "Working…")
    }
}
