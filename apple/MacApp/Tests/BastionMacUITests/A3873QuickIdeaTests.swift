import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class QuickIdeaFixture {
    let model: DashboardModel
    let hosts = ["studio", "spare"].map {
        WorkHost(chip: HostChip(id: $0, name: "Mac", shortName: "Mac", colorHex: "#4ade80"), work: WorkState())
    }
    var online = true
    var pending: [(String, BNSaveIdea, @MainActor (DashboardCommands.Answer) -> Void)] = []
    var connection = NSObject()
    var ideas: DashboardIdeas { DashboardIdeas.of(model) }

    init() {
        let defaults = MemoryDefaults()
        model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
        model.page = .ideas
        let commands = DashboardCommands(
            hosts: { [weak self] in self?.hosts ?? [] },
            isReady: { [weak self] _ in self?.online == true },
            send: { [weak self] host, body, done in
                switch body {
                case .saveIdea(let request): self?.pending.append((host, request, done))
                case .listIdeas: done(.success(.ideas(BNIdeaList())))
                default: Issue.record("Unexpected command")
                }
            },
            connectionID: { [weak self] _ in self.map { ObjectIdentifier($0.connection) } })
        DashboardCommands.register(commands, for: model)
    }

    func answer() throws {
        let (_, save, respond) = try #require(pending.last)
        var row = BNIdea()
        row.title = save.title
        row.body = save.body
        row.createdMs = save.createdMs
        row.source = save.source
        row.ideaID = save.ideaID
        respond(.success(.idea(row)))
    }
}

@MainActor @Test func a3873_inlineSaveStaysOnItsChosenMacAndKeepsLaterSearch() throws {
    let fix = QuickIdeaFixture()
    let ideas = fix.ideas
    let draft = ideas.quickIdea
    let visit = fix.model.forward
    draft.edit("  Read this tomorrow  ")
    ideas.saveQuickIdea(draft, in: visit)
    #expect(fix.pending.isEmpty)
    let mac = try #require(ideas.newIdeaHosts.last)
    draft.choose(mac)
    ideas.saveQuickIdea(draft, in: visit)
    ideas.saveQuickIdea(draft, in: visit)
    draft.edit("ignored")
    let (to, save, _) = try #require(fix.pending.first)
    #expect(fix.pending.count == 1 && to == "spare" && save.source == "typed")
    #expect(draft.sending && save.title == "Read this tomorrow" && save.body.isEmpty)
    ideas.search("other")
    try fix.answer()
    #expect(ideas.quickIdea !== draft && ideas.quickIdea.text.isEmpty && ideas.quickIdea.host == mac)
    #expect(ideas.query == "other" && ideas.reveal == nil)
    ideas.saveQuickIdea(draft, in: visit)
    #expect(fix.pending.count == 1)
}

@MainActor @Test func a3873_saveRevalidatesPageSheetVisitAndConnection() throws {
    let fix = QuickIdeaFixture()
    let ideas = fix.ideas
    let draft = ideas.quickIdea
    let visit = fix.model.forward
    draft.edit("Keep me")
    draft.choose(try #require(ideas.newIdeaHosts.first))
    ideas.show(kind: .x)
    ideas.saveQuickIdea(draft, in: visit)
    ideas.show(kind: .ideas)
    try #require(ideas.beginNewIdea())
    ideas.saveQuickIdea(draft, in: visit)
    let sheet = try #require(ideas.newIdea)
    ideas.cancelNewIdea(sheet)
    fix.model.cameForward()
    ideas.saveQuickIdea(draft, in: visit)
    fix.online = false
    ideas.saveQuickIdea(draft, in: fix.model.forward)
    fix.online = true
    fix.connection = NSObject()
    ideas.saveQuickIdea(draft, in: fix.model.forward)
    #expect(fix.pending.isEmpty && draft.text == "Keep me" && !draft.sending)
    draft.choose(try #require(ideas.newIdeaHosts.first))
    ideas.saveQuickIdea(draft, in: fix.model.forward)
    try fix.answer()
    #expect(ideas.reveal?.id == fix.pending.first?.1.ideaID && ideas.quickIdea.text.isEmpty)
}

@MainActor @Test func a3873_unknownResultReusesIDAndConfirmsChanges() throws {
    let fix = QuickIdeaFixture()
    let ideas = fix.ideas
    let draft = ideas.quickIdea
    let visit = fix.model.forward
    draft.choose(try #require(ideas.newIdeaHosts.first))
    draft.edit("Retry me")
    ideas.saveQuickIdea(draft, in: visit)
    let (_, original, respond) = try #require(fix.pending.first)
    respond(.failure(.unexpected))
    #expect(draft.problem != nil && draft.text == original.title && !draft.sending)
    ideas.saveQuickIdea(draft, in: visit)
    let (_, again, retry) = try #require(fix.pending.last)
    #expect(fix.pending.count == 2 && original == again)
    retry(.success(.idea(BNIdea())))
    draft.edit("Separate")
    ideas.saveQuickIdea(draft, in: visit)
    #expect(draft.confirming && fix.pending.count == 2)
    draft.edit("Changed")
    ideas.saveQuickIdea(draft, in: visit, confirmed: true)
    #expect(fix.pending.count == 2)
    ideas.saveQuickIdea(draft, in: visit)
    ideas.saveQuickIdea(draft, in: visit, confirmed: true)
    #expect(fix.pending.count == 3 && fix.pending.last?.1.ideaID != original.ideaID)
    try fix.answer()
    #expect(ideas.quickIdea.text.isEmpty)
}

@MainActor @Test func a3873_ideaFieldAtBothWidthsWithARealFixtureHost() throws {
    let fix = QuickIdeaFixture()
    let sample = DashboardTalksSampleHost.fixture()
    DashboardCommands.register(.sample(sample, hosts: { fix.hosts }), for: fix.model)
    let ideas = fix.ideas
    let draft = ideas.quickIdea
    draft.choose(try #require(ideas.newIdeaHosts.first))
    draft.edit("Compare the branches")
    ideas.saveQuickIdea(draft, in: fix.model.forward)
    let saved = try #require(sample.ideasHost.ideas["studio"]?.first)
    #expect(saved.title == "Compare the branches" && ideas.reveal?.id == saved.ideaID)
    ideas.quickIdea.edit("Bring the key points into Home")
    for (width, layout) in [(480, PageLayout.classic), (1200, .notion)] {
        fix.model.layout = { layout }
        let view = NSHostingView(rootView: DashboardIdeasPage(model: fix.model))
        let frame = NSSize(width: width, height: 720)
        let window = host(view, size: frame)
        defer { window.close() }
        let shot = try Snapshotter.png(of: view, size: frame, scale: 1)
        #expect(!shot.isEmpty && ideas.quickIdea.text == "Bring the key points into Home")
        Attachment.record(shot, named: "a3873-\(layout.rawValue)-\(width).png")
    }
}
