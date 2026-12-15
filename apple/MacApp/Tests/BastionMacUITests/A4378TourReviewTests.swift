import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

extension A962TourTests {
    @Test func a4378_onlyTheVerifiedProjectOffersReviewAndStartStillRequiresConfirmation() async throws {
        let owner = BNOrganization.with { $0.organizationID = BastionID.make(); $0.name = "Studio"; $0.createdMs = 1 }
        let project = BNProject.with {
            $0.projectID = BastionID.make()
            $0.organizationID = owner.organizationID
            $0.createdMs = 2
            $0.kind = .git
            $0.name = "Scoreboard"
        }
        let snapshot = BNHostSnapshot.with { $0.organizations = [owner]; $0.projects = [project] }
        let writes = Shared(0)
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .checkAgent(let check):
                return .agentStatus(.with { $0.agentID = check.agentID; $0.found = true; $0.login = .loggedIn })
            case .createWorkspace, .createChat, .sendPrompt, .openTerminal:
                writes.change { $0 += 1 }
                return nil
            default: return nil
            }
        }) { app, dock in
            let suite = "a4378." + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            let previous = TourPresenter.presentation
            let style = Theme.style
            TourPresenter.presentation = .init(show: { _, _ in }, hide: { _, _ in })
            defer {
                TourPresenter.current?.end()
                TourPresenter.presentation = previous
                Theme.style = style
                defaults.removePersistentDomain(forName: suite)
            }
            let commands = AppCommands(model: app, style: StyleModel(defaults: defaults))
            let mac = "rec-box"
            let setup = app.getStarted
            try await a35Until("the project is current") { app.hosts[mac]?.work.projects == [project] }
            setup.send(.choose(machineID: mac))
            setup.send(.open(.project))
            try await a35Until("the first workspace choice is available") { setup.firstWorkspace != nil }
            let original = try #require(app.hosts[mac])

            @MainActor func line(_ host: AppModel.Host) throws -> String? {
                app.hosts[mac] = host
                setup.refresh()
                commands.startTour(handOff: false)
                let presenter = try #require(TourPresenter.current)
                defer { presenter.end() }
                return presenter.tour.destination
            }
            var changed = original
            changed.record.name = "machine.example.invalid"
            #expect(try line(changed) == "Review a new workspace in Scoreboard.")
            changed = original
            changed.work.projects.append(project)
            #expect(try line(changed) == nil)
            changed = original
            changed.work.workspaces = [.with {
                $0.workspaceID = BastionID.make()
                $0.projectID = project.projectID
                $0.state = .archived
            }]
            #expect(try line(changed) == nil)
            changed = original
            changed.connectionState = .disconnected
            #expect(try line(changed) == nil)

            app.hosts[mac] = original
            setup.refresh()
            setup.send(.next)
            setup.onStartTour = { commands.startTour(handOff: true) }
            defer { setup.onStartTour = nil }
            setup.send(.startTour)
            let tour = try #require(TourPresenter.current?.tour)
            tour.moves = { false }
            tour.skip()
            try await a35Until("the review card") { tour.at == .layout && tour.status == .done }
            let card = tour.layer.card
            #expect(card.destination == "Review a new workspace in Scoreboard on Box.")
            let start = try #require(a962Find(card, TourCardView.startID) as? GSButton)
            start.press()
            #expect(TourPresenter.current == nil && setup.isOpen && setup.model.progress.current == .project)
            #expect(app.work.selected == nil && app.work.sheet == nil && writes.value == 0)
            #expect(dock.window?.isVisible == false)
        }
    }

    @Test func a4378_endCardMeasuresBothButtonsAndKeepsTheDestinationAccessible() throws {
        let card = TourCardView()
        let window = host(card, size: NSSize(width: 640, height: 460))
        defer { window.close() }
        let review = TourText.reviewWorkspace(project: "Scoreboard", mac: "Studio Mac")
        let sizes: [(CGFloat, String)] = [(420, review), (600, review), (1020, review), (420, String(repeating: review, count: 3))]
        for (width, line) in sizes {
            card.show(TourText.step(.layout), index: TourStepID.layout.rawValue, count: TourText.steps.count,
                      status: .done, isEnd: true, destination: line)
            window.setContentSize(NSSize(width: width + 2 * TourCardView.room, height: card.height(forCardWidth: width)))
            card.layoutSubtreeIfNeeded()
            let label = try #require(card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == line })
            let start = try #require(a962Find(card, TourCardView.startID) as? GSButton)
            let replay = try #require(a962Find(card, TourCardView.againID) as? GSButton)
            #expect(!window.isVisible && card.cardRect.contains(label.frame))
            #expect(card.cardRect.contains(start.frame) && card.cardRect.contains(replay.frame))
            #expect(start.frame.maxX < replay.frame.minX && !label.frame.intersects(replay.frame))
            #expect(label.toolTip == line && label.accessibilityLabel() == line)
            if line == review { #expect(label.frame.width >= fittedSize(label).width) }
            if width == 1020 {
                #expect(label.frame.minX > replay.frame.maxX && label.frame.midY == replay.frame.midY)
            } else {
                #expect(label.frame.minY > replay.frame.maxY)
            }
        }
    }
}
