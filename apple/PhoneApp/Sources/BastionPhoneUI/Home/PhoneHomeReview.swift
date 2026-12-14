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
