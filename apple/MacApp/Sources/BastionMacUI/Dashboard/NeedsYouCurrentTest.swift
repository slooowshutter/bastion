import BastionKit
import Foundation

/// Keep the review and the Mac that published it together, including while a note is open.
struct NeedsYouCurrentTest: Equatable, Sendable {
    let machine: LiveMachineTarget
    let welcomeGeneration: Int
    let epoch: UInt32
    let projectCreated: UInt64
    let request: BNAnswerCurrentTest

    @MainActor init?(_ hostID: String, _ workspaceID: String, _ itemID: String, in app: AppModel?) {
        guard let app, let machine = LiveMachineTarget.resolve(hostID, in: app),
              !machine.welcome.isEmpty, !machine.welcome.contains(where: \.isWhitespace),
              let generation = app.dashboardGeneration(hostID), let host = app.hosts[hostID],
              let epoch = host.state.epoch, !workspaceID.isEmpty, !itemID.isEmpty,
              host.work.workspaces.count(where: { $0.workspaceID == workspaceID }) == 1,
              let space = host.work.workspaces.first(where: { $0.workspaceID.utf8.elementsEqual(workspaceID.utf8) }),
              space.state == .ready, !space.branch.isEmpty, space.createdMs > 0, space.archivedMs == 0,
              space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty,
              !space.projectID.isEmpty, host.work.projects.count(where: { $0.projectID == space.projectID }) == 1,
              let project = host.work.projects.first(where: { $0.projectID.utf8.elementsEqual(space.projectID.utf8) }),
              project.kind == .git, !project.chief,
              let progress = host.work.progress[workspaceID], progress.updatedMs > 0,
              progress.workspaceID.utf8.elementsEqual(workspaceID.utf8),
              progress.tests.count(where: { $0.id == itemID }) == 1,
              let item = progress.tests.first(where: { $0.id.utf8.elementsEqual(itemID.utf8) }),
              item.answer == .open, item.unknownFields.data.isEmpty,
              item.answeredMs == 0, item.laterUntilMs == 0, item.note.isEmpty else { return nil }
        self.machine = machine
        welcomeGeneration = generation
        self.epoch = epoch
        projectCreated = project.createdMs
        var check = BNAnswerCurrentTest()
        check.answer.workspaceID = space.workspaceID
        check.answer.itemID = item.id
        check.expectedItem = item
        check.projectID = project.projectID
        check.branch = space.branch
        check.workspaceCreatedMs = space.createdMs
        check.progressUpdatedMs = progress.updatedMs
        request = check
    }

    // Swift string equality can merge differently encoded item IDs and steps.
    func matches(_ check: BNAnswerCurrentTest) -> Bool {
        let a = request.expectedItem, b = check.expectedItem
        return request.projectID.utf8.elementsEqual(check.projectID.utf8)
            && request.answer.workspaceID.utf8.elementsEqual(check.answer.workspaceID.utf8)
            && request.branch.utf8.elementsEqual(check.branch.utf8)
            && request.workspaceCreatedMs == check.workspaceCreatedMs && request.progressUpdatedMs == check.progressUpdatedMs
            && a == b && a.id.utf8.elementsEqual(check.answer.itemID.utf8) && a.id.utf8.elementsEqual(b.id.utf8)
            && a.title.utf8.elementsEqual(b.title.utf8) && a.url.utf8.elementsEqual(b.url.utf8)
            && a.expect.utf8.elementsEqual(b.expect.utf8)
            && zip(a.steps, b.steps).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.machine == rhs.machine && lhs.welcomeGeneration == rhs.welcomeGeneration && lhs.epoch == rhs.epoch
            && lhs.projectCreated == rhs.projectCreated && lhs.matches(rhs.request)
    }

    @MainActor static func send(_ check: BNAnswerCurrentTest, to host: String, in app: AppModel?) async -> String? {
        let answer = check.answer
        guard BastionID.isValid(answer.workspaceID), BastionID.isValid(check.projectID),
              let target = Self(host, answer.workspaceID, answer.itemID, in: app), target.matches(check),
              let generation = await target.machine.connection.chatActionGeneration,
              Self(host, answer.workspaceID, answer.itemID, in: app) == target else { return NeedsYouWork.changed }
        do {
            try await target.machine.connection.answerCurrentTest(check, generation: generation, expectedHostID: target.machine.welcome)
            return nil
        } catch {
            return "The Mac did not confirm the answer. Check the latest test before trying again."
        }
    }
}
