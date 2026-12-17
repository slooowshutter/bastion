import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4511ClaudeModeTests {
    private let mac = A3997Fixture(kind: "string")
    private let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 1
        $0.accounts = ["Primary", "Reserve"].map { name in
            .with { $0.agent = "claude"; $0.accountID = BastionID.make(); $0.name = name }
        }
    }

    private func commands() async -> [String] {
        await mac.wire.commands.compactMap {
            switch $0.command.body {
            case .readClaudeNewChatMode: "check"
            case .setClaudeNewChatMode(let write): write.mode
            case .preferClaudeAccount, .setAccountChange, .updateOrganization: "unexpected"
            default: nil
            }
        }
    }

    private func visit(_ layout: PageLayout, _ test: @MainActor (AppModel, DashboardController, DashboardUsage) async throws -> Void) async throws {
        let mac = mac, owner = owner
        let mode = Shared(BNClaudeNewChatMode.with { $0.mode = "ordered" })
        await mac.wire.set { command in
            switch command.body {
            case .limitHistory: return .limitSamples(BNLimitSamples())
            case .usageQuery: return .usageReport(BNUsageReport())
            case .readClaudeNewChatMode(let target):
                guard target.organizationID == owner.organizationID, target.organizationName == owner.name,
                      target.expectedAccounts == owner.accounts, target.createdMs == owner.createdMs
                else { return a35Error(.failedPrecondition, "Changed accounts") }
                var current = mode.value
                current.target = target
                return .claudeNewChatMode(current)
            case .setClaudeNewChatMode(let write):
                guard write.hasTarget, write.target.expectedAccounts == owner.accounts, write.expectedRevision == mode.value.revision
                else { return a35Error(.failedPrecondition, "Review again") }
                mode.value = .with { $0.mode = write.mode; $0.revision = BastionID.make() }
                return .done(BNDone())
            default: return nil
            }
        }
        try await withFixApp { app, dock in
            app.dialer = { _ in mac }
            var record = try #require(app.hosts["rec-box"]?.record)
            record.id = "studio"
            record.name = "Studio Mac"
            record.firstHostID = mac.hostID
            try await app.addHost(record)
            try await a35Until("the paired Mac") {
                app.hosts["studio"]?.state.epoch != nil && LiveMachineTarget.resolve("studio", in: app)?.welcome == mac.hostID
            }
            app.hosts["studio"]?.work.organizations = [owner]
            app.work.selectHost("studio")
            dock.controller.attachDashboard()
            let board = try #require(dock.controller.dashboard)
            board.model.registeredApp = { [weak app] in app }
            board.model.layout = { layout }
            dock.controller.window?.setContentSize(NSSize(width: layout == .classic ? 1160 : 660, height: 1400))
            dock.controller.openDashboard(page: .usage)
            dock.rootView.layoutSubtreeIfNeeded()
            board.model.noteNeedsYouWindow(visible: true)
            let usage = DashboardUsage.of(board.model)
            usage.show()
            try await a35Until("checked source without limit readings") {
                board.view.layoutSubtreeIfNeeded()
                return !usage.data.isLoading && usage.modeVisit(for: "Primary") != nil && !PageCover.isCovered(board.view)
            }
            try await test(app, board, usage)
        }
    }

    @Test(arguments: [PageLayout.classic, .notion])
    func a4511_mountedCheckAndEachChoiceUseTheConfirmedRevision(_ layout: PageLayout) async throws {
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
        try await visit(layout) { _, board, usage in
            @MainActor func node(_ id: String) -> AnyObject? {
                board.view.layoutSubtreeIfNeeded()
                var pending: [AnyObject] = [board.view]
                var seen = [ObjectIdentifier: AnyObject]()
                while let item = pending.popLast() {
                    guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
                    if item.accessibilityIdentifier?() == "usage-account-" + id { return item }
                    pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }
            try await a35Until("check on the first account") { node("Primary.mode.check") != nil }
            #expect(node("Reserve.mode.check") == nil && node("Primary.mode.current") == nil)
            #expect(await commands().isEmpty)
            try #require(node("Primary.mode.check")?.accessibilityPerformPress?() == true)
            try await a35Until("fresh ordered mode") { node("Primary.mode.automatic") != nil }
            #expect(node("Primary.mode.automatic")?.accessibilityLabel?() == "Use Automatic for new Claude chats in Studio on Studio Mac")
            #expect(await commands() == ["check"])
            try #require(node("Primary.mode.automatic")?.accessibilityPerformPress?() == true)
            try await a35Until("Automatic confirmed") { node("Primary.mode.ordered") != nil && node("Primary.mode.message") != nil }
            #expect(await commands() == ["check", "most-room", "check"])
            try #require(node("Primary.mode.ordered")?.accessibilityPerformPress?() == true)
            try await a35Until("account order confirmed") { node("Primary.mode.automatic") != nil && !usage.modeEditor.busy }
            try #require(node("Reserve.priority.choose")?.accessibilityPerformPress?() == true)
            try await a35Until("order edit retires the mode") {
                node("Reserve.priority.confirm") != nil && node("Primary.mode.current") == nil
            }
            #expect(node("Primary.mode.check")?.isAccessibilityEnabled?() == false)
            #expect(await commands() == ["check", "most-room", "check", "ordered", "check"])
        }
    }

    @Test func a4511_anEarlierReviewCannotFollowTheAccountBackToTheSameSlot() async throws {
        try await visit(.notion) { app, _, usage in
            let first = try #require(usage.modeVisit(for: "Primary"))
            await usage.editMode(nil, from: first)
            let reviewed = try #require(usage.modeReview)
            var changed = owner
            changed.accounts.reverse()
            app.hosts["studio"]?.work.organizations = [changed]
            usage.refreshSwitching()
            #expect(usage.modeVisit(for: "Primary") == nil && usage.modeReview == nil)
            app.hosts["studio"]?.work.organizations = [owner]
            usage.refreshSwitching()
            await usage.editMode(.mostRoom, from: reviewed)
            #expect(usage.modeVisit(for: "Primary") != reviewed)
            #expect(await commands() == ["check"])
        }
    }

    @Test func a4511_reloadedAndDisconnectedVisitsNeverReuseAReadOrConfirmALateWrite() async throws {
        try await visit(.classic) { app, _, usage in
            let first = try #require(usage.modeVisit(for: "Primary"))
            await mac.wire.hold { if case .readClaudeNewChatMode = $0.body { true } else { false } }
            let read = Task { await usage.editMode(nil, from: first) }
            try await a35Until("one read in flight") { await commands() == ["check"] }
            let reserve = try #require(usage.preference(for: "Reserve"))
            await usage.choose(reserve)
            #expect(!usage.orderChange.prepared && usage.modeEditor.busy)
            usage.show()
            await mac.wire.release()
            await read.value
            #expect(usage.modeEditor.mode(for: first.target) == nil)
            await usage.editMode(.mostRoom, from: first)
            try await a35Until("reloaded usage") { !usage.data.isLoading }
            let reloaded = try #require(usage.modeVisit(for: "Primary"))
            await usage.editMode(nil, from: reloaded)
            try #require(usage.modeEditor.mode(for: reloaded.target) == .ordered)
            let reviewed = try #require(usage.modeReview)
            await mac.wire.hold { if case .setClaudeNewChatMode = $0.body { true } else { false } }
            let write = Task { await usage.editMode(.mostRoom, from: reviewed) }
            try await a35Until("a held change") { await commands() == ["check", "check", "most-room"] }
            let connected = app.work.isConnected
            app.work.isConnected = { _ in false }
            usage.refreshSwitching()
            app.work.isConnected = connected
            usage.refreshSwitching()
            await mac.wire.release()
            await write.value
            await usage.editMode(.mostRoom, from: reviewed)
            #expect(usage.modeReview == nil && !usage.modeEditor.busy)
            #expect(usage.modeEditor.mode(for: reviewed.target) == nil && usage.modeEditor.message(for: reviewed.target) == nil)
            #expect(await commands() == ["check", "check", "most-room"])
        }
    }
}
