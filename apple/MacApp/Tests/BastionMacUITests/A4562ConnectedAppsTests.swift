import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4562ConnectedAppsTests {
    private let studio = "studio"

    private nonisolated static func report(phone: String = "Travel phone") -> BNTailnet {
        .with {
            $0.host = "laboratory"
            $0.devices = [
                .with {
                    $0.name = "work"; $0.address = "100.78.12.10"; $0.os = "macOS"; $0.online = true; $0.apps = ["Work laptop"]
                },
                .with {
                    $0.name = "mobile"; $0.address = "100.78.12.11"; $0.os = "iOS"; $0.online = true; $0.apps = [phone]
                },
            ]
        }
    }

    private func visit(
        _ layout: PageLayout,
        test: @MainActor (AppModel, DashboardMachinesSource, A35Host, NSView) async throws -> Void
    ) async throws {
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
        try await a4530App { app, host, _, _ in
            app.hosts[studio]?.welcomeOS = "macos"
            let dock = try #require(app.host as? DockAppHost)
            dock.controller.attachDashboard()
            let board = try #require(dock.controller.dashboard)
            board.model.registeredApp = { [weak app] in app }
            board.model.layout = { layout }
            let source = DashboardMachinesSource.app(app, room: { nil })
            DashboardMachinesSource.register(source, for: board.model)
            dock.controller.home.show(page: .machines)
            board.view.frame = NSRect(x: 0, y: 0, width: layout == .classic ? 360 : 1160, height: 2100)
            try await a35Until("Studio Mac selected in depth") {
                board.view.layoutSubtreeIfNeeded()
                return source.load.detailsState(for: studio) == .closed
            }
            board.model.noteNeedsYouWindow(visible: true)
            try await a35Until("the selected Mac offers a manual check") {
                node(board.view)?.accessibilityLabel?() == "Check connected apps on Studio Mac over Tailscale"
            }
            #expect(await reads(host) == 0)
            try await test(app, source, host, board.view)
            for command in await host.commands {
                switch command.body {
                case .testLink, .readMachineLoad, .readMachineFacts:
                    Issue.record("A connected apps check must not trigger other machine reads")
                default: break
                }
            }
        }
    }

    private func node(_ view: NSView, _ suffix: String = "") -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var nodes = [view as AnyObject]
        var seen = Set<ObjectIdentifier>()
        while let item = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "dashboard.machines.apps" + suffix { return item }
            nodes += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    private func text(_ view: NSView, _ suffix: String) -> String? {
        guard let item = node(view, suffix) else { return nil }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String ?? item.accessibilityLabel?()
    }

    private func reads(_ host: A35Host) async -> Int {
        await host.commands.count { if case .readTailnet = $0.body { true } else { false } }
    }

    @Test func a4562_explicitCheckAndEmptyRefreshInBothLayouts() async throws {
        for layout in PageLayout.allCases {
            try await visit(layout) { _, _, host, view in
                await host.set { if case .readTailnet = $0.body { .tailnet(Self.report()) } else { nil } }
                await host.hold { if case .readTailnet = $0.body { true } else { false } }
                try #require(node(view)?.accessibilityPerformPress?() == true)
                try await a35Until("one manual request with a disabled button") {
                    await reads(host) == 1 && node(view)?.isAccessibilityEnabled?() == false
                }
                await host.release()
                try await a35Until("verified app names, scoped to the selected Mac") {
                    text(view, ".names") == "Work laptop\nTravel phone" &&
                        text(view, ".time")?.hasPrefix("Studio Mac · Tailscale · Checked ") == true
                }
                #expect(await reads(host) == 1)
                await host.set { if case .readTailnet = $0.body { .tailnet(.with { $0.host = "laboratory" }) } else { nil } }
                try #require(node(view)?.accessibilityPerformPress?() == true)
                try await a35Until("a scoped empty report replaces the names") {
                    text(view, ".empty") == "No apps reported over Tailscale." && node(view, ".names") == nil
                }
                #expect(await reads(host) == 2)
            }
        }
    }

    @Test func a4562_refusedAndInvalidAreUnavailableWithoutPrivateMessages() async throws {
        try await visit(.classic) { _, _, host, view in
            await host.set { if case .readTailnet = $0.body { a35Error(.failedPrecondition, "private diagnostic") } else { nil } }
            for count in 1...2 {
                try #require(node(view)?.accessibilityPerformPress?() == true)
                try await a35Until("safe retry without stale names") {
                    await reads(host) == count && text(view, ".error") == "Couldn’t verify connected apps over Tailscale."
                }
                #expect(node(view, ".empty") == nil && node(view, ".names") == nil)
                await host.set { if case .readTailnet = $0.body { .tailnet(Self.report(phone: "Work laptop")) } else { nil } }
            }
        }
    }

    @Test func a4562_leavingAndDisconnectionCancelTheVisit() async throws {
        try await visit(.notion) { app, source, host, view in
            let load = source.load
            let prior = try #require(load.appsVisit(for: studio))
            await host.set { if case .readTailnet = $0.body { .tailnet(Self.report()) } else { nil } }
            await host.hold { if case .readTailnet = $0.body { true } else { false } }
            try #require(node(view)?.accessibilityPerformPress?() == true)
            try await a35Until("held apps check") { await reads(host) == 1 }
            load.show(nil, from: source)
            await host.release()
            load.show(studio, from: source)
            try await a35Until("a fresh button after a change of visit") {
                load.appsVisit(for: studio) != prior && node(view)?.accessibilityLabel?() == "Check connected apps on Studio Mac over Tailscale"
            }
            do {
                _ = try await load.connectedApps(prior)
                Issue.record("A previous visit cannot authorize a new request")
            } catch is CancellationError {
                #expect(load.appsVisit(for: studio) != prior)
            }
            #expect(node(view, ".names") == nil)
            #expect(await reads(host) == 1)
            await host.hold { if case .readTailnet = $0.body { true } else { false } }
            try #require(node(view)?.accessibilityPerformPress?() == true)
            try await a35Until("the new request") { await reads(host) == 2 }
            let live = try #require(load.appsVisit(for: studio))
            app.hosts[studio]?.record.deviceID = BastionID.make()
            #expect(load.appsVisit(for: studio) == nil)
            await host.cut(1)
            await host.release()
            try await a35Until("old details disappeared") {
                load.detailsVisit != live.details && node(view, ".names") == nil
            }
            #expect(await reads(host) == 2)
        }
    }
}
