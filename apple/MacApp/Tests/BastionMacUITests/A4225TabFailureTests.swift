import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private final class A4225Seen: UserDefaults {
    var receipts: [String: Int] = [:]
    override func integer(forKey defaultName: String) -> Int { receipts[defaultName] ?? 0 }
}

@MainActor private final class A4225Tabs {
    let shell: DockChatHost
    let dock: DockView
    let chat: ChatController
    let failed: BNChat
    var host: WorkHost
    var selection: WorkSelection

    init(seen: Bool = false) {
        _ = NSApplication.shared
        let project = BNProject.with { $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git }
        let workspace = a959Workspace(BastionID.make(), "Research")
        let front = a959Chat(BastionID.make(), workspace.workspaceID, state: .idle, minutesAgo: 0)
        var record = a959Chat(BastionID.make(), workspace.workspaceID, state: .exited, minutesAgo: 1)
        record.lastSeq = 10
        record.lastTurn.status = .failed
        record.lastTurn.seq = 8
        record.lastTurn.completedMs = record.activeMs
        record.failureSetAside = false
        failed = record
        var work = WorkState()
        work.projects = [project]
        work.workspaces = [workspace]
        work.chats = [front, record]
        host = WorkHost(chip: HostChip(id: "box", name: "Box", shortName: "box", colorHex: ""), work: work)
        selection = WorkSelection(hostID: "box", workspace: workspace, project: project)

        let defaults = A4225Seen()
        if seen { defaults.receipts["bastion.chat.seen.\(record.chatID)"] = Int(record.lastSeq) }
        let style = StyleModel(defaults: MemoryDefaults())
        shell = DockChatHost(chats: work.chats.map { ($0.chatID, $0.title) }, style: style)
        let panels = shell.panels
        let layout = DockLayout.standard(left: [], middle: panels.map(\.id), right: [], bottom: [])
        dock = DockView(panels: panels, layout: layout, style: style)
        chat = ChatController(shell: shell, defaults: defaults)
        shell.join(dock, chat: chat)
        // Only the connection's identity is needed. No stream or window is opened.
        let link = Connection(dialer: A929Dialer(host: A35Host(), slowSend: { _ in nil }),
                              credentials: Credentials(deviceID: "device", token: "", build: "fixture"))
        chat.connection = { _ in link }
        chat.hosts = { [weak self] in self.map { [$0.host] } ?? [] }
        chat.selection = { [weak self] in self?.selection }
    }

    func mark() -> AgentDot? {
        shell.setHeaderCenter(nil, width: 0)
        return dock.panel(DockChatHost.panelID(failed.chatID))?.mark
    }
}

@MainActor @Test func a4225_onlyTheFailedTabChangesAndSetAsideRestoresItsOriginalMark() {
    for seen in [false, true] {
        let tabs = A4225Tabs(seen: seen)
        let raw: AgentDot = seen ? .idle : .unread
        let before = tabs.chat.railDots()
        #expect(tabs.mark() == .error)
        #expect(tabs.dock.panel(DockChatHost.panelID(tabs.host.work.chats[0].chatID))?.mark == nil)
        #expect(tabs.chat.dot(of: tabs.failed) == raw)
        #expect(tabs.chat.dot(ofWorkspace: tabs.failed.workspaceID, onHost: "box") == raw)
        tabs.host.work.chats[1].failureSetAside = true
        #expect(tabs.mark() == (seen ? nil : .unread))
        #expect(tabs.chat.railDots() == before)
        #expect(tabs.chat.slots.isEmpty && tabs.chat.followedChats.isEmpty)
        #expect(tabs.dock.window == nil)
    }
}

@MainActor @Test func a4225_onlyTheCurrentUniqueHostRecordCanSupplyAnError() {
    let tabs = A4225Tabs()
    let original = tabs.host
    for change: (inout WorkState) -> Void in [
        { $0.chats[1].clearLastTurn() },
        { $0.chats[1].lastTurn.seq = 11 },
        { $0.chats[1].lastTurn.status = .completed },
        { $0.chats[1].queued = 1 },
        { $0.chats[1].retry = .init() },
        { $0.chats.append(tabs.failed) },
        { $0.workspaces[0].createdMs += 1 },
        { $0.projects[0].createdMs += 1 },
    ] {
        tabs.host = original
        #expect(tabs.mark() == .error)
        change(&tabs.host.work)
        #expect(tabs.mark() == .unread)
    }
    tabs.host = original
    var other = original
    other.chip.id = "other"
    tabs.chat.hosts = { [original, other] in [original, other] }
    #expect(tabs.mark() == .unread)
    tabs.chat.hosts = { [original] in [original] }
    tabs.chat.isReady = { _ in false }
    #expect(tabs.mark() == .unread)
}

@MainActor @Test func a4225_newWorkAndTheHeldSessionKeepTheirOwnMarks() {
    let tabs = A4225Tabs()
    #expect(tabs.mark() == .error)
    tabs.host.work.chats[1].state = .running
    #expect(tabs.mark() == .working)
    tabs.host.work.chats[1].pendingApprovals = 1
    #expect(tabs.mark() == .needsYou)
    tabs.host.work.chats[1] = tabs.failed
    let samples = A959States()
    tabs.chat.sampleState = { samples.states[$0] }
    var held = ChatState()
    held.chat = tabs.failed
    held.lastSeq = tabs.failed.lastSeq + 1
    samples.states[tabs.failed.chatID] = held
    #expect(tabs.mark() == .unread)
    samples.states[tabs.failed.chatID]?.chat.state = .running
    #expect(tabs.mark() == .working)
    samples.states[tabs.failed.chatID] = a959Failed(tabs.failed)
    tabs.host.work.chats[1].failureSetAside = true
    #expect(tabs.mark() == .error)
    #expect(tabs.chat.dot(of: tabs.host.work.chats[1]) == .error)
}
