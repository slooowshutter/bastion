import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3211Host(_ id: String) -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = id
    host.record.firstHostID = "paired-\(id)"
    host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    host.work.projects[0].organizationID = "org"
    host.work.projects[0].originURL = PhoneShipSample.repository
    let project = host.work.projects[0].projectID
    host.work.workspaces.append(.with {
        $0.workspaceID = "charts"
        $0.projectID = project
        $0.name = "Charts"
        $0.state = .ready
        $0.branch = "feature"
    })
    host.work.workspaces.append(.with {
        $0.workspaceID = "setup"
        $0.projectID = project
        $0.state = .failed
        $0.name = "Checkout"
    })
    host.work.chats = [.with {
        $0.workspaceID = "charts"
        $0.chatID = "stopped"
        $0.state = .limitWait
    }]
    host.work.progress["charts"] = .with {
        $0.workspaceID = "charts"
        $0.stage = .readyToMerge
        $0.updatedMs = NeedsYouFixture.updatedMs
        $0.tests = [.with {
            $0.id = "graph"
            $0.title = "Check charts"
            $0.answer = .open
        }]
    }
    return host
}

@MainActor private func a3211Queue(_ hosts: [PhoneHost]) -> NeedsYouValues {
    NeedsYouValues.of(hosts: hosts, facts: [:], answers: .init(), now: NeedsYouChiefSample.now)
}

@MainActor @Test func a3211_matchingIDsAndNamesOnDifferentMacsKeepTheirOwnItemsAndTotals() throws {
    let a = a3211Host("a"), z = a3211Host("z")
    let queue = a3211Queue([z, a])
    let all = NeedsYouFilter().apply(to: queue)
    #expect(all.visible == queue)
    #expect(all.projects.map(\.label) == ["Bastion · Home Mac (1)", "Bastion · Home Mac (2)"])
    #expect(all.projects.map(\.id.recordID) == ["a", "z"])
    #expect(all.projects == NeedsYouFilter().apply(to: a3211Queue([a, z])).projects)
    #expect(all.counts == [.all: 14, .decide: 6, .test: 4, .do: 4])
    let id = try #require(all.projects.last?.id)
    var filter = NeedsYouFilter(projectID: id)
    let subset = filter.apply(to: queue)
    #expect(subset.counts == [.all: 7, .decide: 3, .test: 2, .do: 2])
    let expected = a3211Queue([z])
    #expect(subset.visible.chief == expected.chief && subset.visible.asks == expected.asks)
    #expect(subset.visible.tests == expected.tests && subset.visible.merges == expected.merges)
    #expect(subset.visible.setups == expected.setups)
    #expect(queue.count == 8 && subset.visible.count == 4)
    filter.selectMachine("z")
    filter.kind = .test
    let tests = filter.apply(to: queue)
    #expect(tests.visible.chief.map(\.item.kind) == [.test])
    #expect(tests.visible.tests.map(\.recordID) == ["z"])
    #expect(tests.visible.asks.isEmpty && tests.visible.merges.isEmpty && tests.visible.setups.isEmpty)
    #expect(tests.machines.count == 2 && tests.projects.map(\.id) == [id])
    #expect(tests.counts == subset.counts)
    filter.kind = .decide
    let decide = filter.apply(to: queue).visible
    #expect(decide.chief.map(\.item.kind) == [.question, .result])
    #expect(decide.asks.first?.stoppedAtLimit?.chatID == "stopped")
    filter.kind = .do
    let work = filter.apply(to: queue).visible
    #expect(work.merges.map(\.id.recordID) == ["z"] && work.setups.map(\.recordID) == ["z"])
    filter.selectMachine("a")
    #expect(filter.projectID == nil && filter.apply(to: queue).visible.merges.map(\.id.recordID) == ["a"])
}

@MainActor @Test func a3211_missingSpacesAndUnassignedProjectsStayInAllOnly() throws {
    var host = a3211Host("work")
    host.work.workspaces.removeAll { $0.workspaceID == "ws-plan-ideas" }
    host.work.workspaces[host.work.workspaces.count - 1].projectID = "gone"
    host.catchingUp = true
    let queue = a3211Queue([host])
    let all = NeedsYouFilter().apply(to: queue)
    #expect(all.visible.stale && all.visible.chief.count == 3 && all.visible.setups.count == 1)
    #expect(all.projects.count == 1)
    let project = try #require(all.projects.first?.id)
    let selected = NeedsYouFilter(projectID: project).apply(to: queue)
    #expect(selected.visible.chief.map(\.item.kind) == [.question, .result])
    #expect(selected.visible.setups.isEmpty && selected.visible.stale)
    #expect(selected.visible.tests.count == 1)
    #expect(queue.count == 4)
}

@MainActor @Test func a3211_sameNamesOnOneMacAndDisappearingSelectionsNeverRetarget() throws {
    var host = a3211Host("work")
    host.work.projects.append(.with { $0.projectID = "other"; $0.name = "Bastion" })
    host.work.workspaces[host.work.workspaces.count - 1].projectID = "other"
    let queue = a3211Queue([host])
    let choices = NeedsYouFilter().apply(to: queue).projects
    #expect(Set(choices.map(\.label)).count == 2)
    let other = try #require(choices.first { $0.id.projectID == "other" })
    var filter = NeedsYouFilter(projectID: other.id)
    #expect(filter.apply(to: queue).counts == [.all: 1, .do: 1])
    host.work.workspaces.removeAll { $0.workspaceID == "setup" }
    let changed = a3211Queue([host])
    let gone = filter.apply(to: changed)
    #expect(filter.isActive && gone.visible.isEmpty && gone.counts.isEmpty)
    #expect(gone.projects.count == 1 && gone.projects.first?.id != other.id)
    filter = NeedsYouFilter()
    #expect(!filter.isActive && filter.apply(to: changed).visible == changed)
}

@MainActor @Test func a3211_onlyTheExactCurrentTestOnItsPairedMacCanOpenTheWorkspace() throws {
    let source = a3211Host("work")
    let other = a3211Host("home")
    let test = try #require(a3211Queue([source]).tests.first)
    func destination(_ hosts: [PhoneHost], generation: Int = 1) -> NeedsYouTestDestination? {
        NeedsYouTestDestination(test, hosts: hosts, connection: ObjectIdentifier(NSObject.self), generation: generation)
    }
    let destinationBefore = try #require(destination([other, source]))
    #expect(destinationBefore.key == PhoneGitKey(recordID: source.id, workspaceID: "charts"))
    #expect(destinationBefore == destination([source, other]))
    #expect(destinationBefore != destination([source], generation: 2))
    #expect(destination([other]) == nil)
    #expect(destination([source, source]) == nil)
    let invalid: [(inout PhoneHost) -> Void] = [
        { $0.record.firstHostID = nil }, { $0.catchingUp = true }, { $0.state = .disconnected },
        { $0.work.workspaces.removeAll() }, { $0.work.workspaces += $0.work.workspaces },
        { $0.work.workspaces.removeAll { $0.workspaceID == "charts" } },
        { $0.work.progress["charts"] = nil }, { $0.work.progress["charts"]?.workspaceID = "elsewhere" },
        { $0.work.progress["charts"]?.updatedMs += 1 }, { $0.work.progress["charts"]?.tests = [] },
        { $0.work.progress["charts"]?.tests[0].answer = .later },
    ]
    for change in invalid {
        var host = source
        change(&host)
        #expect(destination([other, host]) == nil)
    }
    let index = try #require(source.work.workspaces.firstIndex { $0.workspaceID == "charts" })
    var host = source
    host.work.workspaces[index].state = .archived
    #expect(destination([host]) == nil)
    host = source
    host.work.workspaces[index].createdMs += 1
    #expect(destinationBefore != destination([host]))
    host = source
    host.record.firstHostID = "new pairing"
    #expect(destinationBefore != destination([host]))
}

#if os(macOS)
import AppKit

@MainActor @Test func a3211_narrowControlsKeepWorkspaceAndLaterSeparateAndShowReset() throws {
    let values = a3211Queue([a3211Host("z"), a3211Host("a")])
    let test = try #require(values.tests.first)
    let project = try #require(values.projects[PhoneGitKey(recordID: test.recordID, workspaceID: test.workspaceID)])
    let filter = NeedsYouFilter(kind: .test, projectID: .init(recordID: test.recordID, projectID: project.projectID))
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var calls = 0
        let screen = VStack {
            NeedsYouProjectHeader(test: test, project: project, openWorkspace: { calls += 1 })
                .accessibilityIdentifier("open")
            NeedsYouFilterBar(filter: .constant(filter), matches: filter.apply(to: values))
        }
        .frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let nodes = a3012Nodes(view)
        for id in ["project", "machine", "reset", "test"] {
            #expect(nodes.contains { $0.id == "needsYou.filter." + id })
        }
        let open = try #require(nodes.first { $0.id == "open" })
        #expect(open.press())
        #expect(calls == 1)
    }
}
#endif
