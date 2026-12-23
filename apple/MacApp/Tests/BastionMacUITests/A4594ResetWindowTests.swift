import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4594ResetWindowTests {
    private let mac = A3997Fixture(kind: "string")
    private let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 1
        $0.accounts = ["Primary", "Reserve"].map { name in
            .with { $0.agent = "claude"; $0.accountID = BastionID.make(); $0.name = name }
        }
    }
    private let manual = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Personal"
        $0.createdMs = 2
        $0.continueAtReset = "off"
    }
    private let ignoreWrite = Shared(false)
    private var id: String { "usage-reset-window-" + owner.organizationID }

    private func requests() async -> [String] {
        await mac.wire.commands.compactMap {
            switch $0.command.body {
            case .readResetWindow: "read"
            case .setResetWindow(let write): write.window
            case .setResetDefault, .checkedChatAction, .updateChat, .retryChat, .updateOrganization: "unexpected"
            default: nil
            }
        }
    }

    private func visit(
        _ layout: PageLayout, held: Bool = false,
        _ test: @MainActor (AppModel, DashboardController, DashboardUsage, @MainActor (String) -> AnyObject?) async throws -> Void
    ) async throws {
        let mac = mac, owner = owner, ignoreWrite = ignoreWrite
        let current = Shared(BNResetWindow.with {
            $0.window = held ? "24h" : "any"
            if held { $0.revision = BastionID.make() }
        })
        await mac.wire.set { command in
            switch command.body {
            case .limitHistory:
                let sample = BNLimitSample.with {
                    $0.tsMs = 1_799_999_990_000
                    $0.agent = "claude"
                    $0.account = "Reserve"
                    $0.standardWindow = UsageSummary.session
                    $0.usedPercent = 40
                    $0.resetsAtMs = 1_800_000_600_000
                }
                return .limitSamples(.with { $0.samples = [sample] })
            case .usageQuery: return .usageReport(BNUsageReport())
            case .readResetWindow(let target):
                guard target.organizationID == owner.organizationID, target.organizationName == owner.name,
                      target.createdMs == owner.createdMs, target.expectedContinueAtReset == owner.continueAtReset
                else { return a35Error(.failedPrecondition, "Changed organization") }
                current.change { $0.target = target }
                return .resetWindow(current.value)
            case .setResetWindow(let change):
                guard change.hasTarget, change.target == current.value.target, change.expectedRevision == current.value.revision
                else { return a35Error(.failedPrecondition, "Check again") }
                if !ignoreWrite.value {
                    current.change { $0.window = change.window; $0.revision = BastionID.make() }
                }
                return .done(BNDone())
            default: return nil
            }
        }

        if held {
            await mac.wire.hold { if case .limitHistory = $0.body { true } else { false } }
        }
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }

        try await withFixApp { app, dock in
            app.dialer = { _ in mac }
            var record = try #require(app.hosts["rec-box"]?.record)
            record.id = "studio"
            record.name = "Work Mac"
            record.firstHostID = mac.hostID
            try await app.addHost(record)
            try await a35Until("the paired Mac") {
                app.hosts["studio"]?.state.epoch != nil && LiveMachineTarget.resolve("studio", in: app)?.welcome == mac.hostID
            }
            app.hosts["studio"]?.work.organizations = [owner, manual]
            let project = BNProject.with {
                $0.projectID = BastionID.make()
                $0.name = "Checkout"
                $0.kind = .git
                $0.organizationID = owner.organizationID
            }
            var space = mac.space
            space.projectID = project.projectID
            space.name = "Payment"
            space.branch = "payment"
            app.hosts["studio"]?.work.projects = [project]
            app.hosts["studio"]?.work.workspaces = [space]
            app.hosts["studio"]?.work.chats = [.with {
                $0.chatID = BastionID.make()
                $0.workspaceID = space.workspaceID
                $0.title = "Review"
                $0.agent = "claude"
                $0.account = "Primary"
                $0.capabilities = ["account", "limits"]
                $0.activeMs = 1_799_999_700_000
                $0.state = .limitWait
                $0.lastSeq = 10
                $0.continueAtReset = "on"
                if held { $0.resetTooFar = true }
                $0.resetsAtMs = 1_800_097_200_000
            }]
            app.usage.now = { Date(timeIntervalSince1970: 1_800_000_000) }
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
            @MainActor func node(_ id: String) -> AnyObject? {
                board.view.layoutSubtreeIfNeeded()
                var pending: [AnyObject] = [board.view]
                var seen = [ObjectIdentifier: AnyObject]()
                while let item = pending.popLast() {
                    guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
                    if item.accessibilityIdentifier?() == id { return item }
                    pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }
            if held {
                try await a35Until("restart switch appears before account limits") {
                    guard let row = usage.waiting?.rows?.first else { return false }
                    return usage.data.isLoading && node("usage-wait-switch-\(row.policy.id)") != nil
                }
                await mac.wire.release()
            }
            try await a35Until("the verified restart section") {
                !usage.data.isLoading && node(id + ".check") != nil && !PageCover.isCovered(board.view)
            }
            try await test(app, board, usage, node)
        }
    }

    @Test(arguments: [PageLayout.classic, .notion])
    func a4594_checkReviewCancelAndSaveRequireAConfirmedReading(_ layout: PageLayout) async throws {
        try await visit(layout) { _, _, _, node in
            #expect(node(id + ".check")?.accessibilityLabel?() == "Check longest wait for Studio on Work Mac")
            #expect(node("usage-reset-window-\(manual.organizationID).check")?.isAccessibilityEnabled?() == false)
            #expect(node(id + ".any") == nil)
            #expect(await requests().isEmpty)
            try #require(node(id + ".check")?.accessibilityPerformPress?() == true)
            try await a35Until("the current value") { node(id + ".5h")?.isAccessibilityEnabled?() == true }
            #expect(node(id + ".any")?.isAccessibilityEnabled?() == false)
            #expect(node(id + ".24h")?.accessibilityLabel?() == "Longest wait of 24 hours for Studio on Work Mac")
            try #require(node(id + ".5h")?.accessibilityPerformPress?() == true)
            try await a35Until("review") { node(id + ".question") != nil }
            #expect(node("usage-reset-default-\(owner.organizationID)")?.isAccessibilityEnabled?() == false)
            try #require(node(id + ".cancel")?.accessibilityPerformPress?() == true)
            try await a35Until("back to the checked value") { node(id + ".24h") != nil }
            #expect(await requests() == ["read"])
            try #require(node(id + ".24h")?.accessibilityPerformPress?() == true)
            try await a35Until("second review") { node(id + ".save") != nil }
            #expect(await requests() == ["read"])
            try #require(node(id + ".save")?.accessibilityPerformPress?() == true)
            try await a35Until("confirmed") {
                node(id + ".24h")?.isAccessibilityEnabled?() == false && node(id + ".message") != nil
            }
            #expect(await requests() == ["read", "24h", "read"])
            ignoreWrite.value = true
            try #require(node(id + ".5h")?.accessibilityPerformPress?() == true)
            try await a35Until("review again") { node(id + ".save") != nil }
            try #require(node(id + ".save")?.accessibilityPerformPress?() == true)
            try await a35Until("a stale revision never counts as saved") {
                node(id + ".5h") == nil && node(id + ".message") != nil && node(id + ".check")?.isAccessibilityEnabled?() == true
            }
            #expect(await requests() == ["read", "24h", "read", "5h", "read"])
        }
    }

    @Test func a4594_reloadsOwnersAndCoversInvalidateTheReview() async throws {
        try await visit(.classic) { app, board, usage, node in
            let target = try #require(usage.currentResetDefault(owner.organizationID))
            let old = try #require(usage.resetVisit(for: target, checkCover: true))
            try #require(node(id + ".check")?.accessibilityPerformPress?() == true)
            try await a35Until("fresh reading") { node(id + ".5h") != nil }
            try #require(node(id + ".5h")?.accessibilityPerformPress?() == true)
            try await a35Until("save only upon review") { node(id + ".save") != nil }
            let content = try #require(board.view.window?.contentView)
            let cover = NSView(frame: content.bounds)
            content.addSubview(cover)
            #expect(usage.resetVisit(for: target, checkCover: true) == nil)
            cover.removeFromSuperview()
            app.hosts["studio"]?.work.organizations[0].continueAtReset = "off"
            usage.refreshSwitching()
            app.hosts["studio"]?.work.organizations[0] = owner
            usage.refreshSwitching()
            try await a35Until("old review retired") {
                node(id + ".save") == nil && node(id + ".5h") == nil && node(id + ".check")?.isAccessibilityEnabled?() == true
            }
            #expect(usage.resetVisit(for: target, checkCover: true) != old)
            await mac.wire.hold { if case .readResetWindow = $0.body { true } else { false } }
            try #require(node(id + ".check")?.accessibilityPerformPress?() == true)
            try await a35Until("check in flight") { await requests() == ["read", "read"] }
            usage.show()
            await mac.wire.release()
            try await a35Until("an old reply cannot claim the refreshed row") {
                !usage.data.isLoading && node(id + ".check")?.isAccessibilityEnabled?() == true
            }
            #expect(node(id + ".5h") == nil && node(id + ".message") == nil)
            #expect(await requests() == ["read", "read"])
        }
    }

    @Test func a4594_heldWaitIsOffAndStillOffersTheManualMove() async throws {
        try await visit(.notion, held: true) { _, _, usage, node in
            let row = try #require(usage.waiting?.rows?.first)
            let chat = row.policy
            let source = try #require(usage.moveSource(checkCover: true))
            #expect(source.choices(row).map(\.account) == ["Reserve"])
            let control = try #require(node("usage-wait-switch-\(chat.id)"))
            #expect(chat.resetTooFar && chat.automatic && !chat.canChangeRestart && chat.canChange)
            #expect(chat.detail(now: usage.data.now, timeZone: usage.data.timeZone, locale: .current)
                .contains("Waits for you, the reset is too far"))
            #expect(control.isAccessibilityEnabled?() == false)
            let value: (() -> Any?)? = control.accessibilityValue
            let state = value?()
            #expect((state as? NSNumber)?.boolValue == false || (state as? String) == "0")
            let move = "usage-wait-move-\(chat.id)-Reserve"
            try await a35Until("a verified move is still available") { node(move)?.isAccessibilityEnabled?() == true }
            try #require(node(move)?.accessibilityPerformPress?() == true)
            try await a35Until("manual confirmation") { usage.move.pending != nil }
            let choice = try #require(usage.move.pending?.choice)
            var reply = choice.target.chat
            reply.lastSeq += 1
            reply.resetsAtMs = 0
            reply.account = choice.account
            #expect(choice.switched(reply) == nil)
            reply.clearResetTooFar()
            #expect(choice.switched(reply) != nil)
            reply.title = "Another chat"
            #expect(choice.switched(reply) == nil)
            #expect(await requests().isEmpty)
        }
    }
}
