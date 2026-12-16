import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4320Board(_ test: @MainActor (DockWindowController, DashboardModel) throws -> Void) async throws {
    try await withFixApp { app, dock in
        let owner = dock.controller
        let model = try #require(owner.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        defer {
            owner.palette.close()
            _ = model.takeOverviewTalk()
        }
        owner.home.show(page: .overview)
        owner.root.layoutSubtreeIfNeeded()
        try await a35Until("the in-memory Mac") { app.hosts["rec-box"]?.state.epoch != nil }
        try #require(owner.window?.isVisible == false && owner.window?.attachedSheet == nil)
        try test(owner, model)
        #expect(!model.talkRoom.ready && model.talkRoom.session.phase == .idle)
        #expect(owner.window?.isVisible == false && owner.window?.attachedSheet == nil)
    }
}

@MainActor private func a4320Offer(_ bar: PaletteController, suggested: Bool) throws -> PaletteItem {
    bar.open(suggested ? ">suggested and recent" : ">Talk", animated: false)
    if suggested {
        try #require(bar.items.first?.key == "palette.suggested")
        bar.runSelected()
    }
    let index = try #require(bar.items.firstIndex { $0.key == "overview.talk" })
    bar.move(index - bar.selected)
    let item = bar.items[index]
    try #require(item.contentAvailable?() == true)
    return item
}

@MainActor @Test func a4320_organizationAndSidebarVisitsRetireBothOffers() async throws {
    try await a4320Board { owner, model in
        let bar = owner.palette
        let sidebar = try #require((owner.workShell?.view.list as? WorkPanelView)?.sidebar)
        for suggested in [false, true] {
            sidebar.sections = [OrganizationSection(id: "north", name: "Team", projects: [])]
            let visit = sidebar.workspaceVisit
            let previous = try a4320Offer(bar, suggested: suggested)
            sidebar.sections = [OrganizationSection(id: "south", name: "Team", projects: [])]
            try #require(sidebar.workspaceVisit == visit && sidebar.organization?.id == "south")
            previous.run()
            #expect(!model.takeOverviewTalk() && model.page == .overview && bar.isOpen)
            bar.close()

            let next = try a4320Offer(bar, suggested: suggested)
            let connection = sidebar.workspaceConnection
            sidebar.workspaceConnection = ObjectIdentifier(sidebar)
            sidebar.workspaceConnection = connection
            try #require(sidebar.workspaceVisit != visit)
            next.run()
            #expect(!model.takeOverviewTalk() && model.page == .overview && bar.isOpen)
            bar.close()
        }
    }
}

@MainActor private final class A4320Responder: NSView {
    var restored: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool {
        let action = restored
        restored = nil
        action?()
        return true
    }
}

@MainActor @Test func a4320_aBriefPaletteReopeningDuringCloseRetiresTheOldHandoff() async throws {
    try await a4320Board { owner, model in
        let window = try #require(owner.window)
        let bar = owner.palette
        let responder = A4320Responder(frame: .zero)
        owner.root.addSubview(responder)
        defer { responder.removeFromSuperview() }
        for suggested in [false, true] {
            try #require(window.makeFirstResponder(responder))
            let offer = try a4320Offer(bar, suggested: suggested)
            let generation = bar.rowGeneration
            responder.restored = {
                bar.open(">Talk", animated: false)
                bar.close()
            }
            offer.run()
            let requested = model.takeOverviewTalk()
            #expect(responder.restored == nil && bar.rowGeneration != generation && !bar.isOpen)
            #expect(!requested && model.page == .overview)
        }
        let current = try a4320Offer(bar, suggested: false)
        current.run()
        let requested = model.takeOverviewTalk()
        #expect(requested && model.page == .talks && !bar.isOpen)
        #expect(!model.takeOverviewTalk())
    }
}

@MainActor @Test func a4320_anOfferCannotOutliveItsQueryOrPaletteOwner() async throws {
    try await a4320Board { owner, model in
        let bar = owner.palette
        let offer = try a4320Offer(bar, suggested: false)
        bar.setText(">Tal")
        offer.run()
        #expect(!model.takeOverviewTalk() && model.page == .overview && bar.isOpen)
        let next = try a4320Offer(bar, suggested: false)
        defer { owner.palette = bar }
        owner.palette = PaletteController(owner: owner, style: bar.style, defaults: nil)
        next.run()
        #expect(!model.takeOverviewTalk() && model.page == .overview && bar.isOpen)
    }
}
