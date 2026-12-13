import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Ship

extension PhoneShipBar {
    struct CheckSource {
        struct ID: Hashable {
            let target: PhoneArchiveTarget
            let chat: String
            let epoch: UInt32?
            let connection: ObjectIdentifier
            let base: String
            let stage: BNWorkspaceStage
            let number: UInt32?
            let detail: String
        }

        let id: ID
        let live: @MainActor () -> Bool
        let read: @MainActor () async throws -> BNPullRequestDetails

        enum Result: Equatable {
            case checks([BNCheck])
            case note(String)
        }

        @MainActor func fetch() async throws -> Result {
            let changed = PhoneCreateError(message: "This review changed. Open Ship to check the latest details.")
            guard live() else { throw changed }
            if id.stage == .readyForPr {
                return .note("Checks appear after a pull request opens.")
            }
            guard let number = id.number, number > 0 else {
                return .note("Open Ship to identify this branch’s pull request.")
            }
            try Task.checkCancellation()
            let details = try await read()
            try Task.checkCancellation()
            let pull = details.pullRequest
            guard live(), details.hasPullRequest, pull.number == number,
                  id.stage == .merged ? pull.state == .merged : PhoneShip.isOpen(pull)
            else { throw changed }
            guard !pull.checks.isEmpty else {
                return .note(PhoneShip.checksSummary(pull) ?? "No checks reported.")
            }
            return .checks(pull.checks)
        }
    }
}

struct PhoneShipBarChecks: View {
    let source: PhoneShipBar.CheckSource
    let height: CGFloat
    @State private var result: PhoneShipBar.CheckSource.Result?
    @State private var contentHeight: CGFloat?

    var body: some View {
        let id = source.id
        ScrollView {
            VStack(alignment: .leading, spacing: S.gap) {
                Text(verbatim: "\(id.target.branch) → \(id.base)")
                    .phoneFont(S.detailSize, .medium)
                    .foregroundStyle(C.text)
                    .accessibilityIdentifier("chat.ship.branches")
                switch result {
                case .checks(let checks):
                    ForEach(Array(checks.enumerated()), id: \.offset) { _, check in
                        row(check)
                    }
                case .note(let text):
                    Text(verbatim: text).phoneFont(S.detailSize).foregroundStyle(C.soft)
                        .accessibilityIdentifier("chat.ship.note")
                case nil:
                    ProgressView("Reading checks…").phoneFont(S.detailSize)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, S.gap)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: min(contentHeight ?? .infinity, height > 0 ? height * PhoneTheme.ChiefStrip.tallest : .infinity))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.ship.checks")
        .task(id: id) {
            do {
                let fresh = try await source.fetch()
                if !Task.isCancelled { result = fresh }
            } catch {
                if !Task.isCancelled { result = .note(PhoneCreateError.of(error, host: id.target.machine).message) }
            }
        }
    }

    private func row(_ check: BNCheck) -> some View {
        let look = PhoneShipCheckRow.look(for: check.state)
        return HStack(alignment: .firstTextBaseline, spacing: S.gap) {
            Image(systemName: look.icon).foregroundStyle(look.color).accessibilityHidden(true)
            Text(verbatim: check.name).foregroundStyle(C.text)
            Spacer(minLength: 0)
            Text(verbatim: look.word).foregroundStyle(look.color)
        }
        .phoneFont(S.detailSize)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.ship.check")
    }
}
