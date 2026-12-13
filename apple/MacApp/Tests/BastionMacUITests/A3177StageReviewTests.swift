import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private final class A3177Source {
    var hosts = a1712Hosts(
        ["home", "work"].map { HostChip(id: $0, name: $0, shortName: $0, colorHex: "#ffffff") }, A959States())
    var opened: [String] = []
    var available = true

    func page() -> NeedsYouWork {
        let source = NeedsYouWorkSource(
            hosts: { [self] in hosts },
            run: { _, _ in
                Issue.record("Opening a review must not send a command")
                return nil
            },
            openWorkspace: { [self] host, workspace in opened.append(host + "/" + workspace) },
            canReview: { [self] selection in available && selection.hostID == "work" })
        return NeedsYouWork(model: nil, source: source)
    }

    init() {
        hosts[1].work = hosts[0].work
    }
}

@MainActor @Test func a3177_onlyTheConnectedReviewOpensAndItNeverSendsAPrompt() throws {
    let source = A3177Source()
    let page = source.page()
    let rows = page.state.stages.flatMap(\.rows)
    let merge = try #require(rows.first { $0.workspaceID == "w-beta" && $0.hostID == "work" })
    #expect(merge.reviewTitle == "Review merge…")
    #expect(rows.filter { $0.reviewTitle != nil }.count == 1)
    for row in rows { page.review(row) }
    #expect(source.opened == ["work/w-beta"])
    source.hosts[1].work.progress["w-beta"]?.stage = .readyForPr
    page.review(merge)
    #expect(source.opened.count == 1)
    let create = try #require(page.state.stages.flatMap(\.rows).first { $0.review != nil })
    #expect(create.reviewTitle == "Create PR…")
    page.review(create)
    #expect(source.opened == ["work/w-beta", "work/w-beta"])
}

@MainActor @Test func a3177_branchOrConnectionChangesInvalidateTheVisibleAction() throws {
    let source = A3177Source()
    let page = source.page()
    let merge = try #require(page.state.stages.flatMap(\.rows).first { $0.review != nil })
    let index = try #require(source.hosts[1].work.workspaces.firstIndex { $0.workspaceID == "w-beta" })
    source.hosts[1].work.workspaces[index].branch += "-other"
    page.review(merge)
    let next = try #require(page.state.stages.flatMap(\.rows).first { $0.review != nil })
    source.available = false
    page.review(next)
    #expect(page.state.stages.flatMap(\.rows).allSatisfy { $0.review == nil })
    source.available = true
    source.hosts[1].work.workspaces[index].state = .archived
    page.review(next)
    #expect(source.opened.isEmpty)
}
