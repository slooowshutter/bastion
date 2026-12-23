import BastionKit

/// A busy workspace may show its confirmed number without offering a shortcut.
struct PhoneHomeReview {
    let row: PhoneDrawerRow
    let source: PhoneDrawerGroups
    let number: UInt32
    let checksPending: Bool

    init?(_ row: PhoneDrawerRow, in sources: [PhoneDrawerGroups]) {
        guard row.stage == .inReview, let review = row.currentReview(in: sources), let number = review.number,
              let source = sources.first(where: { $0.recordID == row.recordID }),
              sources.count(where: { $0.hostID == source.hostID }) == 1 else { return nil }
        self.row = row
        self.source = source
        self.number = number
        checksPending = row.pendingChecks(review)
    }

    var available: Bool { row.stageAction?.stage == .inReview }

    /// The Status shortcut must still describe this exact live review at tap.
    @MainActor func failedChecksSheet(in model: PhoneModel) -> PhoneRootSheet? {
        guard row.review?.checksFailed == true, row.matchesReview(row.review), available,
              row.displayWorkspace.state == .idle || row.displayWorkspace.state == .unread,
              let generation = source.recordGeneration, model.modelListsConnection[row.recordID] == generation,
              !source.deviceID.isEmpty, Self(row, in: PhoneDrawerGroups.live(model))?.source == source,
              let host = row.currentHost(source, in: model),
              host.work.workspaces.count(where: { $0.workspaceID == row.workspace.id }) == 1,
              let space = host.work.workspaces.first(where: { $0.workspaceID == row.workspace.id }),
              space.branch.utf8.elementsEqual(row.workspace.branch.utf8), space.state == .ready,
              space.archivedMs == 0, space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              host.work.projects.count(where: { $0.projectID == row.projectID }) == 1,
              let project = host.work.projects.first(where: { $0.projectID == row.projectID }),
              host.work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1
        else { return nil }
        for chat in host.work.chats where chat.workspaceID == row.workspace.id {
            guard chat.queued == 0, !chat.hasRetry, chat.continueAtReset.isEmpty,
                  PhoneRoot.dot(of: chat, facts: model.chatFacts, on: host) != .error,
                  host.displayTurn(chat, in: space)?.status != .failed || chat.failureIsSetAside else { return nil }
        }
        return sheet(on: host)
    }

    @MainActor static func currentNumber(_ row: PhoneDrawerRow, on host: PhoneHost) -> UInt32? {
        // A changed URL can still end in the same number. Revalidate its repository too.
        guard row.stage == .inReview, let review = row.review, let menu = row.menu,
              let project = host.work.projects.first(where: { $0.projectID == row.projectID }),
              PhoneDrawerReview(host.work.progress[row.workspace.id], menu: menu, project: project,
                                epoch: host.host.epoch) == review else { return nil }
        return review.number
    }

    @MainActor func sheet(on host: PhoneHost) -> PhoneRootSheet? {
        guard available, host.id == source.recordID, host.record.firstHostID == source.hostID,
              Self.currentNumber(row, on: host) == number else { return nil }
        return row.shipSheet(on: host)
    }
}
