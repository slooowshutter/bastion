import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4513PaletteRedisTests {
    private let mac = A3997Fixture(kind: "string")
    private let host = "studio"
    private let title = "Data: Open Redis"

    private func visit(_ check: @MainActor (AppModel, DockWindowController, DataController) async throws -> Void) async throws {
        let mac = mac
        await mac.wire.set { command in
            switch command.body {
            case .listDataConnections: return .dataConnections(.init())
            case .listRedisSources(let list):
                return .redisSources(.with {
                    $0.workspaceID = list.workspaceID
                    $0.workspaceCreatedMs = list.workspaceCreatedMs
                    $0.sources = [.with {
                        $0.sourceID = mac.source; $0.host = "localhost"; $0.port = UInt32(Limits.redisDefaultPort)
                        $0.source.path = ".env.local"; $0.source.key = "CACHE"; $0.tag = .local
                    }]
                })
            case .scanRedis, .readRedisKey, .readRedisEntries, .readRedisStream, .readRedisServer, .readRedisMetadata,
                 .readDataSchema, .readDataStructure, .readDataRows, .readDataCell, .runDataQuery:
                Issue.record("The Redis shortcut must not contact a database.")
                return nil
            default: return nil
            }
        }
        try await withFixApp { app, dock in
            app.dialer = { _ in mac }
            var record = try #require(app.hosts["rec-box"]?.record)
            record.id = host
            record.firstHostID = mac.hostID
            try await app.addHost(record)
            try await a35Until("verified Redis Mac") {
                app.hosts[host]?.state.epoch != nil && LiveMachineTarget.resolve(host, in: app)?.welcome == mac.hostID
            }
            let org = BastionID.make(), project = BastionID.make()
            var workspace = mac.space
            workspace.projectID = project
            workspace.name = "Summit"
            workspace.branch = "feature"
            var live = try #require(app.hosts[host])
            live.work.organizations = [.with { $0.organizationID = org; $0.name = "Studio"; $0.createdMs = 1 }]
            live.work.projects = [.with {
                $0.projectID = project; $0.organizationID = org; $0.createdMs = 2; $0.kind = .git; $0.name = "Journal"
            }]
            live.work.workspaces = [workspace]
            app.hosts[host] = live
            let owner = dock.controller
            owner.dashboard?.model.registeredApp = { [weak app] in app }
            app.work.show(workspaceID: workspace.workspaceID, onHost: host)
            owner.home.leave()
            let data = try #require(owner.data)
            data.follow()
            try await a35Until("Data home without SQL") {
                data.model.workspaceID == workspace.workspaceID && data.model.currentDiscovery && !data.model.busy
            }
            try #require(data.model.connections.isEmpty && owner.window?.isVisible == false)
            defer { owner.palette.close() }
            try await check(app, owner, data)
            #expect(owner.window?.isVisible == false)
        }
    }

    private func discoveries() async -> [BNListRedisSources] {
        await mac.wire.commands.compactMap {
            if case .listRedisSources(let list) = $0.command.body { list } else { nil }
        }
    }

    @Test func a4513_explicitReturnListsOnlyLocalSourcesWithoutSQL() async throws {
        try await visit { _, owner, data in
            let bar = owner.palette
            let layout = owner.dock.model
            bar.open(">" + title, animated: false)
            #expect(bar.items.map(\.label) == [title] && owner.dock.model == layout)
            #expect(await discoveries().isEmpty)
            let control = try #require(bar.card?.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
            bar.runSelected()
            #expect(!bar.isOpen && !control.accessibilityPerformPress())
            try await a35Until("Redis source list") { data.redis?.discovered == true }
            let browser = try #require(data.redis)
            #expect(browser.sources.map(\.sourceID) == [mac.source] && browser.selected == nil)
            #expect(owner.dock.model.group(holding: DataController.panelID)?.active == DataController.panelID)
            let reads = await discoveries()
            #expect(reads == [BNListRedisSources.with {
                $0.workspaceID = mac.space.workspaceID; $0.workspaceCreatedMs = mac.space.createdMs
            }])
            bar.open(">" + title, animated: false)
            #expect(bar.items.isEmpty && data.redis === browser)
        }
    }

    @Test func a4513_busyOrEditingDataStaysPutAndBackRestoresTheDraftInTheSameTab() async throws {
        try await visit { _, owner, data in
            let bar = owner.palette
            data.open()
            let id = DataController.panelID
            let slot = try #require(owner.dock.panel(id)?.view)
            let model = data.model
            model.request = { try DataSample.answer($0) }
            model.connections = [DataSample.local]
            model.open(DataSample.local.connectionID)
            try #require(model.busy)
            bar.open(">" + title, animated: false)
            #expect(bar.items.isEmpty)
            try await a35Until("open SQL") { model.browsing && !model.busy }
            model.show(.console)
            model.sql = "SELECT 1"
            bar.open(">" + title, animated: false)
            #expect(bar.items.isEmpty && model.sql == "SELECT 1")
            bar.close()
            model.home()
            bar.open(">" + title, animated: false)
            let control = try #require(bar.card?.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
            try #require(control.accessibilityPerformPress())
            try await a35Until("Redis in existing tab") { data.redis?.discovered == true }
            #expect(owner.dock.panel(id)?.view === slot && owner.dock.model.panels.count(where: { $0 == id }) == 1)
            let view = try #require(slot.subviews.first as? NSHostingView<DataBrowserView>)
            let close = try #require(view.rootView.redis?.close)
            close()
            #expect(data.redis == nil && data.model === model)
            model.open(DataSample.local.connectionID)
            try await a35Until("SQL draft restored") { model.browsing && !model.busy }
            #expect(model.sql == "SELECT 1")
        }
    }

    @Test func a4513_retainedRowCannotFollowAReplacementOrAnotherPickerVisit() async throws {
        try await visit { app, owner, data in
            let bar = owner.palette
            let recent = bar.recentCommands
            let layout = owner.dock.model
            let original = try #require(app.hosts[host])
            bar.open(">" + title, animated: false)
            let item = try #require(bar.items.first)
            let control = try #require(bar.card?.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
            try #require(item.contentAvailable?() == true)
            for edit: (inout AppModel.Host) -> Void in [
                { $0.work.workspaces[0].createdMs += 1 }, { $0.work.workspaces[0].moveID = BastionID.make() },
                { $0.work.workspaces.append(original.work.workspaces[0]) }, { $0.record.deviceID = BastionID.make() },
                { $0.connectionState = .disconnected }, { $0.state.epoch = 2 }
            ] {
                var changed = original
                edit(&changed)
                app.hosts[host] = changed
                item.run()
                #expect(!control.accessibilityPerformPress() && bar.isOpen && data.redis == nil)
                app.hosts[host] = original
            }
            data.model.search = "filter"
            data.model.search = ""
            item.run()
            #expect(!control.accessibilityPerformPress() && bar.isOpen && data.redis == nil)
            bar.open(">" + title, animated: false)
            let command = try #require(bar.commands().first { $0.id == "data.redis" })
            let panel = try #require(owner.workShell?.view.list as? WorkPanelView)
            let previous = panel.sidebar.selectedWorkspaceID
            panel.sidebar.selectedWorkspaceID = BastionID.make()
            panel.sidebar.selectedWorkspaceID = previous
            command.run()
            #expect(bar.isOpen && data.redis == nil)
            bar.open(">" + title, animated: false)
            let current = try #require(bar.items.first)
            bar.close()
            bar.open(">" + title, animated: false)
            current.run()
            #expect(bar.isOpen && data.redis == nil && bar.recentCommands == recent && owner.dock.model == layout)
            #expect(await discoveries().isEmpty)
        }
    }
}
