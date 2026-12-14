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
              !destination.branch.isEmpty, destination.createdMs > 0, !destination.projectID.isEmpty,
              let workspace = link.host.work.workspaces.first(where: { $0.workspaceID == test.workspaceID }),
              workspace.workspaceID.utf8.elementsEqual(test.workspaceID.utf8),
              workspace.archivedMs == 0, workspace.movedToHostID.isEmpty, workspace.movedMs == 0, workspace.moveID.isEmpty,
              link.host.work.projects.count(where: { $0.projectID == destination.projectID }) == 1,
              let project = link.host.work.projects.first(where: { $0.projectID == destination.projectID }),
              project.projectID.utf8.elementsEqual(destination.projectID.utf8),
              project.kind == .git, !project.chief, project.name == test.project,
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

    static func == (lhs: Self, rhs: Self) -> Bool {
        let a = lhs.request, b = rhs.request
        let first = a.expectedItem, second = b.expectedItem
        // Swift's Unicode equality can conflate two different host IDs or commands.
        return lhs.source == rhs.source && lhs.projectCreated == rhs.projectCreated && a == b
            && a.projectID.utf8.elementsEqual(b.projectID.utf8)
            && a.branch.utf8.elementsEqual(b.branch.utf8)
            && a.answer.workspaceID.utf8.elementsEqual(b.answer.workspaceID.utf8)
            && first.id.utf8.elementsEqual(second.id.utf8)
            && first.title.utf8.elementsEqual(second.title.utf8)
            && first.url.utf8.elementsEqual(second.url.utf8)
            && first.expect.utf8.elementsEqual(second.expect.utf8)
            && zip(first.steps, second.steps).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
    }
}
