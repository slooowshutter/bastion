import BastionKit
import Foundation

/// A note can stay open through a reconnect. Keep the question as it was
/// when it was presented, including steps hidden by the compact card.
struct NeedsYouTestTarget: Equatable, Sendable {
    let source: PhoneMachineLink.ID
    let request: BNAnswerCurrentTest
    private let projectCreated: UInt64

    @MainActor init?(_ test: NeedsYouTest, model: PhoneModel) {
        guard let connection = model.connection(ofRecord: test.recordID),
              let link = PhoneMachineLink(test.recordID, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[test.recordID, default: 0]),
              link.id.epoch != nil, let destination = NeedsYouTestDestination.current(test, model: model),
              let project = Self.project(on: link.host, workspace: test.workspaceID, created: destination.createdMs,
                                         branch: destination.branch, projectID: destination.projectID),
              project.name == test.project,
              let progress = link.host.work.progress[test.workspaceID], progress.updatedMs > 0,
              progress.workspaceID.utf8.elementsEqual(test.workspaceID.utf8),
              let item = progress.tests.first(where: { $0.id == test.itemID }),
              item.id.utf8.elementsEqual(test.itemID.utf8), item.answer == .open,
              item.unknownFields.data.isEmpty, item.answeredMs == 0, item.laterUntilMs == 0, item.note.isEmpty,
              item.title.utf8.elementsEqual(test.title.utf8), item.expect.utf8.elementsEqual(test.expect.utf8),
              item.steps.filter({ !$0.isEmpty }) == test.steps,
              NeedsYouLink.of(item.url, record: link.host.record, machine: test.machine.name) == test.link
        else { return nil }

        source = link.id
        projectCreated = project.createdMs
        var check = BNAnswerCurrentTest()
        check.answer.workspaceID = test.workspaceID
        check.answer.itemID = test.itemID
        check.expectedItem = item
        check.projectID = destination.projectID
        check.workspaceCreatedMs = destination.createdMs
        check.branch = destination.branch
        check.progressUpdatedMs = test.progressMs
        request = check
    }

    static func project(on host: PhoneHost, workspace id: String, created: UInt64,
                        branch: String, projectID: String) -> BNProject? {
        guard !branch.isEmpty, created > 0, !projectID.isEmpty, !host.work.isChiefWorkspace(id),
              host.work.workspaces.count(where: { $0.workspaceID == id }) == 1,
              let workspace = host.work.workspaces.first(where: { $0.workspaceID == id }),
              workspace.workspaceID.utf8.elementsEqual(id.utf8), workspace.state == .ready,
              workspace.createdMs == created, workspace.branch.utf8.elementsEqual(branch.utf8),
              workspace.projectID.utf8.elementsEqual(projectID.utf8), workspace.archivedMs == 0,
              workspace.movedToHostID.isEmpty, workspace.movedMs == 0, workspace.moveID.isEmpty,
              host.work.projects.count(where: { $0.projectID == projectID }) == 1,
              let project = host.work.projects.first(where: { $0.projectID == projectID }),
              project.projectID.utf8.elementsEqual(projectID.utf8), project.kind == .git, !project.chief
        else { return nil }
        return project
    }

    /// The host may publish the answer or remove the test before replying.
    /// Neither is a receipt, and a new test with the same ID cannot inherit one.
    @MainActor func acceptsReceipt(_ answer: BNTestAnswer, in model: PhoneModel) -> Bool {
        let record = source.source.recordID
        let workspace = request.answer.workspaceID
        guard let connection = model.connection(ofRecord: record),
              let link = PhoneMachineLink(record, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[record, default: 0]),
              link.id == source, link.id.device.utf8.elementsEqual(source.device.utf8),
              link.id.source.hostID.utf8.elementsEqual(source.source.hostID.utf8),
              let project = Self.project(on: link.host, workspace: workspace, created: request.workspaceCreatedMs,
                                         branch: request.branch, projectID: request.projectID),
              project.createdMs == projectCreated else { return false }
        guard let progress = link.host.work.progress[workspace] else { return true }
        guard progress.workspaceID.utf8.elementsEqual(workspace.utf8),
              progress.updatedMs >= request.progressUpdatedMs else { return false }
        let matches = progress.tests.filter { $0.id == request.expectedItem.id }
        guard var item = matches.first else { return true }
        guard matches.count == 1 else { return false }
        if item.answer == answer {
            item.answer = .open
            item.answeredMs = 0
            item.laterUntilMs = 0
            item.note = ""
        } else if progress.updatedMs != request.progressUpdatedMs {
            return false
        }
        return Self.sameItem(item, request.expectedItem)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.request.progressUpdatedMs == rhs.request.progressUpdatedMs && lhs.sameQuestion(as: rhs)
    }

    /// A sibling answer advances the workspace revision, even for untouched questions.
    /// Only the scroll destination may survive this. Submitting still uses full equality.
    func sameQuestion(as other: Self) -> Bool {
        var a = request
        let b = other.request
        a.progressUpdatedMs = b.progressUpdatedMs
        // Swift's Unicode equality can conflate two different host IDs or commands.
        return source == other.source && projectCreated == other.projectCreated && a == b
            && a.projectID.utf8.elementsEqual(b.projectID.utf8)
            && a.branch.utf8.elementsEqual(b.branch.utf8)
            && a.answer.workspaceID.utf8.elementsEqual(b.answer.workspaceID.utf8)
            && Self.sameItem(a.expectedItem, b.expectedItem)
    }

    private static func sameItem(_ first: BNTestItem, _ second: BNTestItem) -> Bool {
        first == second
            && first.id.utf8.elementsEqual(second.id.utf8)
            && first.title.utf8.elementsEqual(second.title.utf8)
            && first.url.utf8.elementsEqual(second.url.utf8)
            && first.expect.utf8.elementsEqual(second.expect.utf8)
            && zip(first.steps, second.steps).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
    }
}
