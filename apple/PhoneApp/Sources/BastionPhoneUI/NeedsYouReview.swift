import BastionKit
import SwiftUI

/// The review can wait on GitHub while another step still waits on the owner.
struct NeedsYouReview: Equatable, Sendable {
    let number: UInt32
    let reason: String
    let project: String

    init?(_ step: BNLeftRow, number: UInt32, project: String, repository: String) {
        guard step.id == "reviews", step.state == .notDone, !project.isEmpty,
              step.url == "https://github.com/\(repository)/pull/\(number)" else { return nil }
        switch (step.who, step.text) {
        case (.github, "Waits for a review"), (.agent, "Changes asked"): reason = step.text
        default: return nil
        }
        self.project = project
        self.number = number
    }
}

private typealias N = PhoneTheme.NeedsYou
private typealias C = PhoneTheme.Color

struct NeedsYouReviewRow: View {
    let item: NeedsYouShipping
    let review: NeedsYouReview

    var body: some View {
        let detail = "\(review.project) · \(item.detail)"
        let heading = "PR #\(review.number) · \(review.reason)"
        HStack(spacing: N.buttonGap) {
            VStack(alignment: .leading, spacing: N.labelGap) {
                Text(verbatim: item.row.workspace.name).phoneFont(N.titleSize, .semibold).foregroundStyle(C.text)
                Label(heading, systemImage: PhoneStageChip.symbol(.inReview))
                    .phoneFont(N.metaSize, .medium).foregroundStyle(PhoneStageChip.color(.inReview))
                Text(verbatim: detail).phoneFont(N.metaSize).foregroundStyle(C.soft)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").foregroundStyle(C.soft)
        }
        .padding(.vertical, N.cardVertical)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(item.row.workspace.name), pull request \(review.number), \(review.reason), \(detail)"))
    }
}
