import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a3237Row(_ request: BNSaveIdea) -> BNIdea {
    .with {
        $0.ideaID = request.ideaID
        $0.createdMs = request.createdMs
        $0.source = request.source
        $0.title = request.title
        $0.body = request.body
        $0.deviceID = "device-mac"
    }
}

@MainActor private func a3237Model(_ commands: DashboardCommands) -> DashboardModel {
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    model.page = .ideas
    DashboardCommands.register(commands, for: model)
    return model
}

@MainActor private final class A3237Hosts {
    var labels = ["a", "b"]
    var ready: Set<String> = ["a", "b"]
    var connection = NSObject()
    var requests: [(host: String, request: BNSaveIdea, answer: @MainActor (DashboardCommands.Answer) -> Void)] = []
    var lists: [String] = []
    var hosts: [WorkHost] {
        labels.map { WorkHost(chip: HostChip(id: $0, name: "Box", shortName: "Box", colorHex: "#4ade80"), work: WorkState()) }
    }
    var commands: DashboardCommands {
        DashboardCommands(
            hosts: { [weak self] in self?.hosts ?? [] },
            isReady: { [weak self] id in self?.ready.contains(id) == true },
            send: { [weak self] id, command, done in
                switch command {
                case .saveIdea(let request): self?.requests.append((id, request, done))
                case .listIdeas:
                    self?.lists.append(id)
                    done(.success(.ideas(BNIdeaList())))
                default: Issue.record("Unexpected command from typed idea")
                }
            },
            connectionID: { [weak self] _ in self.map { ObjectIdentifier($0.connection) } })
    }
}

@MainActor @Test func a3237_controllerRoundTripUsesOneExplicitMacAndOpensItsRow() async throws {
    let saves = Shared<[BNSaveIdea]>([])
    try await withFixApp(answer: { command in
        switch command.body {
        case .saveIdea(let request):
            saves.change { $0.append(request) }
            return .idea(a3237Row(request))
        case .listIdeas:
            return .ideas(.with { $0.ideas = saves.value.map(a3237Row) })
        default: return nil
        }
    }) { app, _ in
        let model = a3237Model(.controllers(work: app.work, chat: app.chat))
        let ideas = DashboardIdeas.of(model)
        ideas.show(kind: .x)
        ideas.search("other")
        try #require(ideas.beginNewIdea(prefill: "First draft"))
        let draft = try #require(ideas.newIdea)
        #expect(draft.text == "First draft" && draft.host == nil && !ideas.canBeginNewIdea)
        #expect(!ideas.beginNewIdea(prefill: "Replacement") && draft.text == "First draft")
        ideas.saveNewIdea(draft)
        #expect(saves.value.isEmpty && !draft.sending)
        draft.edit("\n  Keep this title  \r\n\n  First paragraph\n\nSecond paragraph \n")
        draft.choose(try #require(ideas.newIdeaHosts.first))
        ideas.saveNewIdea(draft)
        ideas.saveNewIdea(draft)
        ideas.cancelNewIdea(draft)
        draft.edit("Ignored")
        #expect(draft.sending && ideas.newIdea === draft)
        try await a35Until("The saved idea appeared") { ideas.newIdea == nil && ideas.rows.count == 1 }
        let saved = try #require(saves.value.first)
        #expect(saves.value.count == 1 && BastionID.isValid(saved.ideaID) && saved.createdMs > 0)
        #expect(saved.source == "typed" && saved.title == "Keep this title" && saved.body == "First paragraph\n\nSecond paragraph")
        #expect(saved.transcript.isEmpty && saved.summary.isEmpty && saved.photoIds.isEmpty && saved.editedMs == 0)
        let key = DashboardRowKey(hostID: "rec-box", id: saved.ideaID)
        #expect(ideas.reveal == key && ideas.frontItem?.id == .idea(key) && ideas.selection == .idea(key))
        #expect(ideas.query.isEmpty && ideas.kind == .all)
        try #require(ideas.beginNewIdea(prefill: "A second idea"))
        let next = try #require(ideas.newIdea)
        next.choose(try #require(ideas.newIdeaHosts.first))
        let old = app.work.connection
        ideas.saveNewIdea(next)
        app.work.connection = { _ in nil }
        try await a35Until("The stale save failed") { !next.sending }
        app.work.connection = old
        #expect(saves.value.count == 1 && next.problem != nil && next.text == "A second idea")
    }
}

@MainActor @Test func a3237_targetAndDraftMustStillMatchBeforeSendingOrAcceptingAReply() throws {
    let hosts = A3237Hosts()
    let model = a3237Model(hosts.commands)
    let ideas = DashboardIdeas.of(model)
    hosts.ready = []
    #expect(!ideas.canBeginNewIdea && !ideas.beginNewIdea())
    hosts.ready = ["a", "b"]
    hosts.labels = ["a", "a", "b"]
    #expect(ideas.newIdeaHosts.map(\.id) == ["b"])
    hosts.labels = ["a", "b"]
    #expect(ideas.newIdeaHosts.map(\.name) == ["Box (a)", "Box (b)"])
    try #require(ideas.beginNewIdea(prefill: "Draft"))
    let draft = try #require(ideas.newIdea)
    let first = try #require(ideas.newIdeaHosts.first)
    draft.choose(first)
    hosts.ready.remove("a")
    ideas.saveNewIdea(draft)
    #expect(draft.host == first && hosts.requests.isEmpty)
    hosts.ready.insert("a")
    hosts.connection = NSObject()
    ideas.saveNewIdea(draft)
    #expect(hosts.requests.isEmpty && draft.refusal(ideas.newIdeaHosts) != nil)
    draft.choose(try #require(ideas.newIdeaHosts.first))
    ideas.saveNewIdea(draft)
    let sent = try #require(hosts.requests.first)
    #expect(sent.host == "a")
    hosts.connection = NSObject()
    sent.answer(.success(.idea(a3237Row(sent.request))))
    #expect(draft.problem != nil && !draft.sending && ideas.selection == nil && hosts.lists.isEmpty)
    ideas.cancelNewIdea(draft)
    try #require(ideas.beginNewIdea(prefill: "New draft"))
    sent.answer(.success(.idea(a3237Row(sent.request))))
    ideas.saveNewIdea(draft)
    #expect(ideas.newIdea?.text == "New draft" && hosts.requests.count == 1)
}

@MainActor @Test func a3237_unconfirmedSaveReusesItsRequestAndRequiresConsentForAChange() throws {
    let hosts = A3237Hosts()
    let model = a3237Model(hosts.commands)
    let ideas = DashboardIdeas.of(model)
    try #require(ideas.beginNewIdea(prefill: "Original"))
    let draft = try #require(ideas.newIdea)
    draft.choose(try #require(ideas.newIdeaHosts.last))
    ideas.saveNewIdea(draft)
    let first = try #require(hosts.requests.first)
    first.answer(.failure(DashboardCommandFailure("Original")))
    #expect(draft.problem?.contains("Box (b)") == true && draft.problem?.contains("Original") == false && draft.text == "Original")
    ideas.saveNewIdea(draft)
    try #require(hosts.requests.count == 2)
    let retry = hosts.requests[1]
    #expect(first.request == retry.request && retry.host == "b")
    first.answer(.success(.idea(a3237Row(first.request))))
    #expect(draft.sending && ideas.newIdea === draft)
    var wrong = a3237Row(retry.request)
    wrong.body = "Mismatched"
    retry.answer(.success(.idea(wrong)))
    #expect(!draft.sending && draft.problem != nil && hosts.lists.isEmpty)
    draft.edit("Changed")
    ideas.saveNewIdea(draft)
    #expect(draft.confirming && hosts.requests.count == 2)
    draft.choose(try #require(ideas.newIdeaHosts.first))
    ideas.saveNewIdea(draft)
    #expect(draft.confirming && hosts.requests.count == 2)
    ideas.saveNewIdea(draft, confirmed: true)
    try #require(hosts.requests.count == 3)
    let changed = hosts.requests[2]
    #expect(changed.host == "a" && changed.request.ideaID != first.request.ideaID && changed.request.title == "Changed")
    ideas.search("Other")
    model.page = .overview
    changed.answer(.success(.idea(a3237Row(changed.request))))
    #expect(ideas.newIdea == nil && ideas.query == "Other" && model.page == .overview && ideas.selection == nil)
    #expect(hosts.lists == ["a", "b"])
}

@MainActor @Test func a3237_whitespaceUTF8LimitsAndCancellationNeverSilentlyChangeText() throws {
    let hosts = A3237Hosts()
    let model = a3237Model(hosts.commands)
    let ideas = DashboardIdeas.of(model)
    try #require(ideas.beginNewIdea())
    let draft = try #require(ideas.newIdea)
    draft.choose(try #require(ideas.newIdeaHosts.first))
    let title = String(repeating: "a", count: Limits.ideaTitleMaxBytes - "é".utf8.count) + "é"
    let body = String(repeating: "b", count: Limits.ideaTextMaxBytes - "🎊".utf8.count) + "🎊"
    for text in ["  \t\n ", title + "é", "Valid\n" + body + "a"] {
        draft.edit(text)
        ideas.saveNewIdea(draft)
        #expect(draft.text == text && draft.refusal(ideas.newIdeaHosts) != nil && hosts.requests.isEmpty)
    }
    draft.edit(title + "\n" + body)
    #expect(draft.refusal(ideas.newIdeaHosts) == nil)
    ideas.cancelNewIdea(draft)
    ideas.saveNewIdea(draft)
    #expect(ideas.newIdea == nil && hosts.requests.isEmpty)
}

@MainActor private func a3237Controls(_ root: NSView) -> Set<String> {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    root.layoutSubtreeIfNeeded()
    var labels: Set<String> = []
    var stack: [AnyObject] = [root]
    while let node = stack.popLast() {
        if let label = node.accessibilityLabel?() { labels.insert(label) }
        if let title = node.accessibilityTitle?() { labels.insert(title) }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return labels
}

@MainActor @Test func a3237_fixtureSavesAndRendersPageAndCompactEditorInBothLayouts() throws {
    let sample = DashboardTalksSampleHost.fixture()
    let hosts = A3237Hosts()
    let model = a3237Model(.sample(sample, hosts: { hosts.hosts }))
    let ideas = DashboardIdeas.of(model)
    try #require(ideas.beginNewIdea(prefill: "A status update at a glance\nShow the changes since I last checked."))
    let draft = try #require(ideas.newIdea)
    draft.choose(try #require(ideas.newIdeaHosts.first))
    let sheet = NSHostingView(rootView: DashboardNewIdeaSheet(model: model, ideas: ideas, draft: draft))
    let size = sheet.fittingSize
    let hosted = host(sheet, size: size)
    let editor = try Snapshotter.png(of: sheet, size: size, scale: 1)
    let controls = a3237Controls(sheet)
    #expect(controls.contains("Save to") && controls.contains("Save idea") && controls.contains("Cancel"))
    #expect(size.width == DashboardBuildSheet.width && !editor.isEmpty)
    Attachment.record(editor, named: "a3237-editor.png")
    hosted.close()
    ideas.saveNewIdea(draft)
    let saved = try #require(sample.ideasHost.ideas["a"]?.first)
    #expect(sample.ideasHost.ideas["b"] == nil && saved.title == "A status update at a glance")
    #expect(ideas.newIdea == nil && ideas.frontItem?.id == .idea(DashboardRowKey(hostID: "a", id: saved.ideaID)))
    ideas.show(kind: .ideas)
    for (width, layout) in [(760, PageLayout.classic), (1280, .notion)] {
        model.layout = { layout }
        let view = NSHostingView(rootView: DashboardIdeasPage(model: model))
        let frame = NSSize(width: width, height: 780)
        let window = host(view, size: frame)
        let shot = try Snapshotter.png(of: view, size: frame, scale: 1)
        #expect(a3237Controls(view).contains("New idea"))
        #expect(!shot.isEmpty && ideas.canBeginNewIdea)
        Attachment.record(shot, named: "a3237-\(layout.rawValue)-\(width).png")
        window.close()
    }
}
