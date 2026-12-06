import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Card A3002. Its pictures, for the lead and the owner: a thread with a held
// action, a draft and a plan in its strip; a chat of the fixture window with
// a draft of Chief above its message box, and the same draft being edited;
// the prompts of each author; a wake opened; and the level chip's menu. In
// `apple/MacApp/.build/shots` (and the card's `shots/` folder when there is
// one), each also checked here for what it must hold.

/// The fixture window at the reference size, the chat of "Tie-break rule"
/// in front, with Chief's sample on its host, the stage "In review", and
/// the workspace at `level`. `draft`: a draft of Chief waits for that chat.
@MainActor
private func a3002Window(level: BNWorkspaceLevel, draft: Bool) throws -> DockWindowController {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.window?.setContentSize(Theme.Metric.referenceSize)
    window.attachChiefSample()
    var set = BNSetWorkspaceLevel()
    set.workspaceID = Fixture.chatWorkspaceID
    set.level = level
    var answered = false
    window.sendChief(.setWorkspaceLevel(set), toHost: Fixture.workHostID) { answer in
        if case .success = answer { answered = true }
    }
    #expect(answered)
    window.showStageSample("in-review", now: Date(timeIntervalSince1970: Double(ChiefSamples.nowMs) / 1000))
    let chat = try #require(window.chat)
    if draft {
        var action = BNChiefAction()
        action.actionID = "act-tie-draft"
        action.threadID = ChiefSamples.threadID
        action.kind = .send
        action.state = .draft
        action.projectName = "fitfight"
        action.workspaceName = "Standings tie-break"
        action.chatTitle = "Tie-break rule"
        action.workspaceID = Fixture.chatWorkspaceID
        action.chatID = Fixture.chatIDs[0]
        action.text =
            "Add a test for three people tied at 9,000 steps: all three show #1, and the next person shows #4.\n"
            + "Done is: the test passes, and the standings route sends `tied` for all three."
        action.createdMs = ChiefSamples.nowMs - 90_000
        let hosts = chat.hosts
        chat.hosts = {
            hosts().map { host in
                guard host.chip.id == Fixture.workHostID else { return host }
                var work = host.work
                work.chief.actions.append(action)
                return WorkHost(chip: host.chip, work: work)
            }
        }
    }
    // Chief's project is in no list of workspaces: card A3001 leaves it out of the Sidebar. Its picture here too.
    if let work = window.work {
        let hosts = work.hosts
        work.hosts = {
            hosts().map { host in
                var state = host.work
                let chief = Set(state.projects.filter(\.chief).map(\.projectID))
                let places = Set(state.workspaces.filter { chief.contains($0.projectID) }.map(\.workspaceID))
                state.projects.removeAll { chief.contains($0.projectID) }
                state.workspaces.removeAll { places.contains($0.workspaceID) }
                state.chats.removeAll { places.contains($0.workspaceID) }
                return WorkHost(chip: host.chip, work: state)
            }
        }
        work.render()
        window.workShell?.render()
    }
    chat.render()
    window.root.layoutSubtreeIfNeeded()
    chat.pane.applyOffScreen()
    return window
}

@MainActor
private func a3002Picture(_ window: DockWindowController) throws -> Data {
    let content = try #require(window.window?.contentView)
    content.layoutSubtreeIfNeeded()
    window.chat?.pane.applyOffScreen()
    return try Snapshotter.png(of: content, size: Theme.Metric.referenceSize)
}

@MainActor @Test func a3002_shotsOfAChatWithADraft_beingEdited_andTheChipsMenu() throws {
    defer { Theme.style = Theme.defaultStyle }
    // A chat at "Chief drafts", its draft above the box.
    let window = try a3002Window(level: .chiefDrafts, draft: true)
    defer { window.close() }
    let chat = try #require(window.chat)
    #expect(chat.pane.chiefRows.map(\.key.id) == ["act-tie-draft"])
    #expect(chat.pane.levelChip.text == "Chief drafts" && find(chat.pane, StageID.line) != nil)
    let drafted = try a3002Picture(window)
    try a3002Write(drafted, "a3002-chat-draft.png")
    #expect(inkShare(of: drafted, background: Theme.Color.bg) > 0.05)

    // Edit: Chief's text in the box, the row says so, Send sends the box.
    let slot = try #require(chat.frontSlot)
    chat.send(.edit(ChiefStripKey(hostID: Fixture.workHostID, id: "act-tie-draft")), in: slot)
    chat.render()
    #expect(chat.pane.composerText?.string.hasPrefix("Add a test for three people") == true)
    #expect(chat.pane.chiefRows.first?.state == .editing)
    try a3002Write(try a3002Picture(window), "a3002-chat-draft-editing.png")

    // At "Chief steers", the chip's menu open: "Take back" first.
    let steered = try a3002Window(level: .chiefSteers, draft: false)
    defer { steered.close() }
    let pane = try #require(steered.chat?.pane)
    #expect(pane.levelChip.text == "Chief steers")
    pane.toggleLevelMenu(animated: false)
    let menu = try #require(pane.levelMenu)
    #expect(menu.card.choices.map(\.title) == ["Take back", "You steer", "Chief drafts", "Chief steers"])
    try a3002Write(try a3002Picture(steered), "a3002-chip-menu.png")
    pane.closeLevelMenu(animated: false)
}

@MainActor @Test func a3002_shotsOfAThread_thePromptsOfEachAuthor_andAWakeOpened() throws {
    let host = A3002Host()
    // The thread: its strip with the plans, the failure, the draft and the held action; the wake folded.
    let thread = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID, size: NSSize(width: 1000, height: 940), host: host)
    defer { thread.close() }
    thread.states[ChiefSamples.threadID] = a3002ThreadState(host)
    thread.render()
    #expect(thread.rowIDs.count == 5 && thread.pane.levelChip.superview == nil && thread.pane.progress == nil)
    try a3002Write(try thread.picture(), "a3002-thread.png")

    // The same thread higher up: the voice message, its two passages of speech, and the wake opened; in the
    // app's dark theme and in a light one.
    defer { Theme.style = Theme.defaultStyle }
    for (theme, name) in [(Theme.defaultStyle, "a3002-thread-voice-and-wake.png"), (a3002LightStyle(), "a3002-thread-voice-and-wake-light.png")] {
        Theme.style = theme
        let tall = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID, size: NSSize(width: 1000, height: 1240), host: host)
        defer { tall.close() }
        tall.states[ChiefSamples.threadID] = a3002ThreadState(host)
        tall.render()
        #expect(press(tall.pane.list, ChiefStripID.fold("prompt-t-p3")))
        tall.render()
        #expect(find(tall.pane.list, ChiefStripID.voicePassage("prompt-t-p2", 0)) != nil)
        let png = try tall.picture()
        try a3002Write(png, name)
        #expect(inkShare(of: png, background: Theme.Color.bg) > 0.02, "\(name)")
    }
    Theme.style = Theme.defaultStyle

    // The chat of a lane: Bastion's task, the owner, the command line and Chief, and Chief's next message waiting.
    let lane = A3002Chat(A3002Place.sessions, A3002Place.sessionsChat, size: NSSize(width: 1000, height: 1060), host: host)
    defer { lane.close() }
    lane.states[A3002Place.sessionsChat] = a3002AuthorsState(host)
    lane.render()
    try a3002Write(try lane.picture(), "a3002-authors.png")

    // An agent's prompt, in the nested chat that its tool made.
    let nested = A3002Chat(A3002Place.sessions, A3002Place.reviewChat, size: NSSize(width: 1000, height: 480), host: host)
    defer { nested.close() }
    nested.states[A3002Place.reviewChat] = a3002NestedState(host)
    nested.render()
    try a3002Write(try nested.picture(), "a3002-nested-agent.png")
}

/// A light theme, as the owner can make one (no theme of the app is light): graphite with light colors, as cards
/// A1711 and A1712 picture it.
@MainActor
func a3002LightStyle() -> StyleTokens {
    let style = StyleModel(defaults: MemoryDefaults())
    style.select("graphite")
    style.setCustom(
        ThemeCustom(colors: [
            .window: RGB(red: 233, green: 230, blue: 223), .sheet: RGB(red: 246, green: 244, blue: 239), .raised: RGB(red: 255, green: 255, blue: 255),
            .text: RGB(red: 31, green: 30, blue: 27), .soft: RGB(red: 110, green: 106, blue: 98), .accent: RGB(red: 61, green: 111, blue: 180),
        ]), for: "graphite")
    return style.tokens
}
