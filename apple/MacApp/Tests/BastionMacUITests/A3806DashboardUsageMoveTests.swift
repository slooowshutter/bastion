import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A3806Host: Sendable {
    enum Reply: Sendable { case normal, limited, conflicting, rejected, missing, wrongAccount, unchanged, retryRejected }

    let snapshot: BNHostSnapshot
    let outcome = Shared(Reply.normal)
    let reads = Shared(0)
    let updates = Shared<[BNUpdateChat]>([])
    let retries = Shared<[String]>([])

    init() {
        let owner = BNOrganization.with {
            $0.organizationID = BastionID.make()
            $0.name = "Studio"
            $0.accounts = ["Office", "Team", "Full"].map { name in
                .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = name }
            }
        }
        let project = BNProject.with {
            $0.projectID = BastionID.make()
            $0.kind = .git
            $0.name = "Store"
            $0.organizationID = owner.organizationID
        }
        let workspace = BNWorkspace.with {
            $0.workspaceID = BastionID.make()
            $0.projectID = project.projectID
            $0.name = "Checkout"
            $0.branch = "checkout"
            $0.state = .ready
        }
        let chat = BNChat.with {
            $0.chatID = BastionID.make()
            $0.workspaceID = workspace.workspaceID
            $0.title = "Payment screen"
            $0.state = .limitWait
            $0.activeMs = 1_799_999_700_000
            $0.lastSeq = 10
            $0.account = "Office"
            $0.agent = "claude"
            $0.capabilities = ["account", "limits"]
            $0.continueAtReset = "off"
            $0.resetsAtMs = 1_800_000_600_000
        }
        var scheduled = chat
        scheduled.chatID = BastionID.make()
        scheduled.title = "Other chat"
        scheduled.activeMs += 1
        scheduled.continueAtReset = "on"
        scheduled.continuesAtMs = 1_800_000_660_000
        snapshot = .with {
            $0.organizations = [owner]
            $0.projects = [project]
            $0.workspaces = [workspace]
            $0.chats = [chat, scheduled]
        }
    }

    // WorkStore sorts by newest activity, Usage by oldest. Address the
    // streamed records by identity regardless of their position on either list.
    @MainActor func indices(in app: AppModel) throws -> (wait: Int, scheduled: Int) {
        let rows = try #require(app.hosts["rec-box"]?.work.chats)
        let wait = try #require(rows.firstIndex { $0.chatID == snapshot.chats[0].chatID })
        let scheduled = try #require(rows.firstIndex { $0.chatID == snapshot.chats[1].chatID })
        return (wait, scheduled)
    }

    var changed: BNChat {
        var chat = snapshot.chats[0]
        chat.lastSeq += 2
        chat.resetsAtMs = 0
        chat.account = "Team"
        return chat
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory:
            reads.change { $0 += 1 }
            var sample = BNLimitSample.with {
                $0.tsMs = 1_799_999_990_000
                $0.agent = "claude"
                $0.account = "Team"
                $0.standardWindow = UsageSummary.session
                $0.usedPercent = 40
                $0.resetsAtMs = 1_800_000_600_000
            }
            var full = sample
            full.account = "Full"
            full.usedPercent = 100
            if outcome.value == .limited { sample.status = "limited" }
            var report = BNLimitSamples.with { $0.samples = [sample, full] }
            if outcome.value == .conflicting {
                sample.usedPercent = 75
                report.samples.append(sample)
            }
            return .limitSamples(report)
        case .usageQuery: return .usageReport(BNUsageReport())
        case .updateChat(let update):
            updates.change { $0.append(update) }
            switch outcome.value {
            case .rejected: return a35Error(.failedPrecondition, "Internal Mac detail")
            case .missing: return .done(BNDone())
            case .wrongAccount:
                var other = changed
                other.account = "Full"
                return .chat(other)
            case .unchanged: return .chat(snapshot.chats[0])
            default: return .chat(changed)
            }
        case .retryChat(let retry):
            retries.change { $0.append(retry.chatID) }
            return outcome.value == .retryRejected ? a35Error(.failedPrecondition, "Internal Mac detail") : .done(BNDone())
        default: return nil
        }
    }
}

@MainActor private func a3806Usage(
    _ run: @MainActor (A3806Host, AppModel, DockAppHost, DashboardUsage, DashboardUsageMove.Choice) async throws -> Void
) async throws {
    let source = A3806Host()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the live waits") { app.work.hosts().first?.work.chats.count == 2 }
        app.usage.now = { Date(timeIntervalSince1970: 1_800_000_000) }
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        dock.rootView.layoutSubtreeIfNeeded()
        let usage = DashboardUsage.of(model)
        usage.show()
        try await a35Until("Usage has loaded") { !usage.data.isLoading }
        let page = try #require(usage.moveSource(checkCover: true))
        let choices = page.rows.flatMap { page.choices($0) }
        #expect(choices.map(\.account) == ["Team"])
        let choice = try #require(choices.first)
        #expect(choice.target.chat == source.snapshot.chats[0])
        try await run(source, app, dock, usage, choice)
    }
}

@MainActor @Test(arguments: [false, true])
func a3806_oneConfirmedChangeAndOneRetryOnlyWithTheMatchingStream(_ retryRejected: Bool) async throws {
    try await a3806Usage { host, app, _, usage, choice in
        let move = usage.move
        let reads = host.reads.value
        move.choose(choice, restart: UsageWaitAction(), in: usage)
        let cancelled = try #require(move.pending)
        move.cancel(cancelled)
        move.choose(choice, restart: UsageWaitAction(), in: usage)
        let current = try #require(move.pending)
        await move.confirm(cancelled, in: usage)
        #expect(host.reads.value == reads && host.updates.value.isEmpty)
        if retryRejected { host.outcome.value = .retryRejected }
        await move.confirm(current, in: usage)
        await move.confirm(current, in: usage)
        #expect(move.phase == .waiting(host.changed))
        #expect(host.reads.value == reads + 1)
        let expected = BNUpdateChat.with { $0.chatID = choice.target.chat.chatID; $0.account = "Team" }
        #expect(host.updates.value == [expected])
        #expect(host.retries.value.isEmpty)
        let indices = try host.indices(in: app)
        app.hosts["rec-box"]?.work.chats[indices.wait] = host.changed
        app.render()
        app.render()
        try await a35Until("retry result") { move.pending == nil }
        #expect(host.retries.value == [choice.target.chat.chatID])
        #expect(move.message?.contains(retryRejected ? "Couldn’t verify" : "accepted") == true)
        #expect(move.message?.contains("Internal Mac detail") == false)
        #expect(app.hosts["rec-box"]?.work.organizations == host.snapshot.organizations)
        #expect(app.hosts["rec-box"]?.work.chats[indices.scheduled] == host.snapshot.chats[1])
    }
}

@MainActor @Test func a3806_unverifiedLimitsOrMismatchedReceiptsNeverRetry() async throws {
    try await a3806Usage { host, app, _, usage, choice in
        let move = usage.move
        for result in [A3806Host.Reply.limited, .conflicting, .rejected, .missing, .wrongAccount, .unchanged] {
            host.outcome.value = result
            let count = host.updates.value.count
            move.choose(choice, restart: UsageWaitAction(), in: usage)
            let current = try #require(move.pending)
            await move.confirm(current, in: usage)
            #expect(host.updates.value.count == count + ([A3806Host.Reply.limited, .conflicting].contains(result) ? 0 : 1))
            #expect(move.pending == nil && move.message != nil)
            #expect(move.message?.contains("Internal Mac detail") == false)
        }
        let indices = try host.indices(in: app)
        app.hosts["rec-box"]?.work.chats[indices.wait] = host.changed
        app.render()
        #expect(host.retries.value.isEmpty)
    }
}

@MainActor @Test func a3806_changedWaitOrCoverDoesNotAuthorizeChangingThisChat() async throws {
    try await a3806Usage { host, app, dock, usage, choice in
        let move = usage.move
        let original = try #require(app.hosts["rec-box"])
        let indices = try host.indices(in: app)
        for index in 0..<7 {
            move.choose(choice, restart: UsageWaitAction(), in: usage)
            let current = try #require(move.pending)
            let cover = NSView(frame: dock.rootView.bounds)
            switch index {
            case 0: app.hosts["rec-box"]?.work.chats[indices.wait].pendingApprovals = 1
            case 1: app.hosts["rec-box"]?.work.chats[indices.wait].lastSeq += 1
            case 2: app.hosts["rec-box"]?.work.chats[indices.scheduled].activeMs = 1
            case 3: app.hosts["rec-box"]?.work.organizations[0].accounts.reverse()
            case 4: app.hosts["rec-box"]?.welcomeHostID = "another-host"
            case 5: app.hosts["rec-box"]?.work.chats[indices.wait] = host.changed
            default: dock.rootView.addSubview(cover)
            }
            await move.confirm(current, in: usage)
            #expect(move.pending == nil)
            cover.removeFromSuperview()
            app.hosts["rec-box"] = original
        }
        #expect(host.updates.value.isEmpty && host.retries.value.isEmpty)
        move.choose(choice, restart: UsageWaitAction(), in: usage)
        let pending = try #require(move.pending)
        await move.confirm(pending, in: usage)
        var conflict = host.changed
        conflict.pendingApprovals = 1
        app.hosts["rec-box"]?.work.chats[indices.wait] = conflict
        app.render()
        app.hosts["rec-box"]?.work.chats[indices.wait] = host.changed
        app.render()
        #expect(move.pending == nil && host.retries.value.isEmpty)
    }
}

@MainActor @Test func a3806_narrowUsageKeepsAnExplicitQuestionAndCancelWithNoWriteOrReread() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
    try await a3806Usage { source, _, dock, usage, choice in
        let board = try #require(dock.controller.dashboard)
        let waiting = try #require(usage.waiting)
        let view = NSHostingView(rootView: DashboardUsageWait(usage: usage, waiting: waiting, look: board.model.look)
            .frame(width: 286).background(Color(board.model.look.tokens.work.color())))
        let window = host(view, size: NSSize(width: 286, height: 1100))
        defer { window.close() }

        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let element = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == id { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        let id = choice.target.chat.chatID
        let reads = source.reads.value
        let button = "usage-wait-move-\(id)-Team"
        try #require(node(button)?.accessibilityPerformPress?() == true)
        try await a35Until("the explicit confirmation") { node("usage-wait-move-question") != nil }
        let request = try #require(usage.move.pending)
        let question = request.choice.confirmation
        for part in ["Studio", "Box", "Checkout", "Office", "Team", "Payment screen"] + ChatAccounts.costs {
            #expect(question.contains(part))
        }
        #expect(node("usage-wait-switch-\(id)")?.isAccessibilityEnabled?() == false)
        #expect(node("usage-wait-move-confirm") != nil)
        #expect(view.fittingSize.width <= 286)
        try #require(node("usage-wait-move-cancel")?.accessibilityPerformPress?() == true)
        try await a35Until("back to the manual wait") { usage.move.pending == nil && node(button) != nil }
        #expect(node("usage-wait-switch-\(id)")?.isAccessibilityEnabled?() == true)
        #expect(source.reads.value == reads && source.updates.value.isEmpty && source.retries.value.isEmpty)
        usage.move.choose(choice, restart: UsageWaitAction(), in: usage)
        let pending = try #require(usage.move.pending)
        usage.show()
        await usage.move.confirm(pending, in: usage)
        #expect(source.updates.value.isEmpty && source.retries.value.isEmpty)
    }
}
