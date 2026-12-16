import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func choices4414(_ host: A1803Host) -> BuildItChoices {
    let machine = PhoneMachineLink.ID(
        source: .init(recordID: BastionID.make(), hostID: BastionID.make(), connection: ObjectIdentifier(host), generation: 1),
        commandGeneration: 1, device: "phone", epoch: 1)
    var choices = BuildItChoices.of(host.work, host: "Home Mac", ready: true, lastProject: "p-ide", lastAgent: "codex")
    choices.version = 1
    choices.review = BuildReview(host.work, machine: machine)
    choices.sourceProjects = host.work.projects
    return choices
}

@Test func a4414_generatedLabelsDoNotShadowRealProjectNames() {
    var choices = BuildItChoices.none
    choices.projects = [
        .init(id: "b", name: "Cafe\u{301}"), .init(id: "a", name: "Café"),
        .init(id: "c", name: "Café (1)")
    ]
    for _ in 0..<2 {
        let labels = choices.displayProjects
        #expect(labels.map(\.id) == choices.projects.map(\.id))
        #expect(Dictionary(uniqueKeysWithValues: labels.map { ($0.id, $0.name) }) ==
            ["a": "Café (2)", "b": "Café (3)", "c": "Café (1)"])
        choices.projects.reverse()
    }
}

@MainActor @Test func a4414_duplicateNamesUseOnlyDistinctSafeRepositoriesOrStableNumbers() {
    let host = A1803Host()
    host.work.projects = [
        ("private-e", "https://github.com/studio/credentials"),
        ("private-f", "https://github.com/\(BastionID.make())/demo"),
        ("private-d", "https://github.com/studio/tools.git?query=redacted"),
        ("private-b", "git@github.com:Studio/Shared.git"),
        ("private-c", "/private/folder"),
        ("private-a", "https://github.com/studio/shared"),
        ("p-ide", "ssh://git@github.com/studio/mobile.git"),
    ].map { id, origin in
        BNProject.with {
            $0.projectID = id
            $0.name = "Tools"
            $0.kind = .git
            $0.originURL = origin
        }
    }
    host.work.projects.append(.with {
        $0.projectID = "other"
        $0.name = "Other"
        $0.kind = .git
    })
    var choices = choices4414(host)
    let expected = ["private-a": "Tools (2)", "private-b": "Tools (3)", "private-c": "Tools (4)", "private-d": "Tools (5)",
                    "private-e": "Tools (6)", "private-f": "Tools (7)", "p-ide": "Tools · studio/mobile", "other": "Other"]
    for _ in 0..<2 {
        let labels = choices.displayProjects
        #expect(labels.map(\.id) == choices.projects.map(\.id))
        #expect(Dictionary(uniqueKeysWithValues: labels.map { ($0.id, $0.name) }) == expected)
        choices.projects.reverse()
    }
    choices.sourceProjects += host.work.projects.filter { $0.projectID == "p-ide" }
    #expect(choices.displayProjects.first { $0.id == "p-ide" }?.name == "Tools (1)")
    #expect(host.names.isEmpty)
}

@MainActor @Test func a4414_onlyTheReviewedMacCanBeNamedOnALiveSheet() {
    let host = A1803Host()
    var choices = choices4414(host)
    let original = choices.review
    #expect(choices.runsOn(version: 1, review: original) == "Home Mac")
    #expect(choices.runsOn(version: 2, review: original) == "Unavailable")
    for unknown in [" ", "/private/folder", BastionID.make()] {
        choices.host = unknown
        #expect(choices.runsOn(version: 1, review: original) == "Unknown Mac")
    }
    choices.host = "Replacement"
    choices.ready = false
    #expect(choices.runsOn(version: 1, review: original) == "Not connected")
    choices.ready = true
    choices.review = choices4414(host).review
    #expect(choices.runsOn(version: 1, review: original) == "Unavailable")
    #expect(BuildItSheet.request(.idea(id: "idea", title: "Try"), choices: choices, review: original,
                                 project: choices.project, agent: choices.agent, note: "") == nil)
    choices.review = nil
    #expect(choices.runsOn(version: 1, review: nil) == "Unavailable")
}

@MainActor @Test func a4414_retryKeepsTheOriginalChoiceWhenOnlyNumberedLabelsAreAvailable() async throws {
    let host = A1803Host()
    for index in host.work.projects.indices { host.work.projects[index].name = "Studio" }
    let store = a1803_store(host)
    await store.refreshAsks()
    let failed = try #require(store.asks.first { $0.state == "failed" })
    let draft = try #require(store.retryDraft(failed.askID))
    let choices = draft.choices
    #expect(choices.runsOn(version: nil, review: nil) == "Home Mac")
    #expect(choices.displayProjects.first { $0.id == choices.project }?.name == "Studio (1)")
    let request = try #require(BuildItSheet.request(draft.source, choices: choices, review: nil,
                                                    project: choices.project, agent: choices.agent, note: failed.note))
    #expect(request.projectID == failed.projectID && request.agent == failed.agent)
    #expect(request.version == nil && request.destination == nil && host.names == ["list_asks"])
}

#if os(macOS)
import AppKit

@MainActor @Test func a4414_narrowSheetNamesTheChosenProjectAndOnlyStartUsesItsOriginalIdentity() async throws {
    let host = A1803Host()
    let title = "A shared project with a long name"
    host.work.projects = ["p-ide", "p-blend"].map { id in
        BNProject.with {
            $0.projectID = id
            $0.name = title
            $0.kind = .git
            $0.originURL = id == "p-ide" ? "https://github.com/studio/mobile.git" : "git@github.com:studio/web.git"
        }
    }
    let choices = choices4414(host)
    let source = BuildItSource.idea(id: "idea", title: "First pass")
    var requests: [BuildRequest] = []
    let sheet = BuildItSheet(source: source, choices: choices, start: { request, _ in requests.append(request) })
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    let mac = try #require(nodes.first { $0.id == "build.host" })
    #expect(mac.object.accessibilityLabel?() == "Runs on Home Mac")
    let project = try #require(nodes.first { $0.id == "build.project" })
    let value: String? = project.object.accessibilityValue?() ?? nil
    #expect(value == "\(title) · studio/mobile")
    #expect(choices.displayProjects.first { $0.id == choices.project }?.name == value)
    #expect(requests.isEmpty)
    let start = try #require(nodes.first { $0.id == "build.start" })
    #expect(start.press())
    await phoneEventually("Start sends the reviewed destination") { requests.count == 1 }
    let sent = try #require(requests.first)
    #expect(sent.projectID == "p-ide" && sent.projectName == title && sent.agent == "codex")
    #expect(sent.destination?.machine == choices.review?.machine)
}
#endif
