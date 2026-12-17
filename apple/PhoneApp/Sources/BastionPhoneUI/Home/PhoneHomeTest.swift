import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

@MainActor
struct PhoneHomeTestVisit {
    let id: UUID
    let model: PhoneModel
    let answers: NeedsYouAnswers
    let visible: @MainActor () -> Bool
    let report: @MainActor (String) -> Void

    func current(_ test: NeedsYouTest) -> Bool {
        guard visible(), test.canAnswer, let target = test.target,
              let host = model.hosts.first(where: { $0.id == test.recordID }),
              PhoneRoot.machine(of: host.record) == test.machine else { return false }
        return target == NeedsYouTestTarget(test, model: model)
    }

    func works(_ test: NeedsYouTest, expanded: @escaping @MainActor () -> Bool) {
        submit(.works, for: test, expanded: expanded)
    }

    func later(_ test: NeedsYouTest, expanded: @escaping @MainActor () -> Bool) {
        submit(.later, for: test, expanded: expanded)
    }

    func sendNote(_ shown: String, for test: NeedsYouTest, currentNote: @escaping @MainActor () -> String?) {
        guard NeedsYouAnswers.HomeTestAction.validNote(shown) else { return }
        submit(.doesNotWork, for: test, note: shown.trimmingCharacters(in: .whitespacesAndNewlines)) {
            currentNote()?.utf8.elementsEqual(shown.utf8) == true
        }
    }

    private func submit(_ answer: BNTestAnswer, for test: NeedsYouTest, note: String = "",
                        expanded: @escaping @MainActor () -> Bool) {
        guard current(test) else { return }
        answers.send(answer, note: note, for: test, model: model,
                     home: .init(visit: id, permits: { current(test) && expanded() }, report: report, answer: answer))
    }
}

struct PhoneHomeTest: View {
    let test: NeedsYouTest
    let visit: PhoneHomeTestVisit
    let interacted: @MainActor () -> Void
    let listed: @MainActor () -> Bool

    // A replacement may reuse all three IDs. Keep the question that was actually opened.
    private struct Review {
        let id = UUID()
        let test: NeedsYouTest
    }

    @State private var review: Review?
    @State private var mounted = false

    private var ids: String { "home.test.\(test.recordID).\(test.workspaceID).\(test.itemID)" }

    private var current: Bool {
        let original = review?.test ?? test
        return mounted && listed() && test.target == original.target && visit.current(original)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            if current {
                Button {
                    guard current else { return }
                    interacted()
                    review = review == nil ? Review(test: test) : nil
                } label: {
                    Label(review == nil ? "Review test" : "Hide test", systemImage: review == nil ? "chevron.down" : "chevron.up")
                        .phoneFont(H.rowSize, .medium)
                        .foregroundStyle(C.accent)
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityValue(review == nil ? "Collapsed" : "Expanded")
                .accessibilityIdentifier(ids + ".review")
                if let review { instructions(review) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, H.gap)
        .onAppear { mounted = true }
        .onDisappear { mounted = false; review = nil }
        .onChange(of: current) { if !current { review = nil } }
        .onChange(of: visit.id) { review = nil }
    }

    private func instructions(_ shown: Review) -> some View {
        let expanded: @MainActor () -> Bool = { review?.id == shown.id && current }
        return VStack(alignment: .leading, spacing: 0) {
            NeedsYouTestInstructions(test: shown.test, ids: ids, permitsOpening: expanded)
            PhoneHomeTestAnswers(test: shown.test, visit: visit, ids: ids, sending: test.sending,
                                 interacted: interacted, expanded: expanded)
                .id(shown.id)
                .padding(.top, H.gap)
            if let failure = test.failure {
                Text(verbatim: failure).phoneFont(H.detailSize).foregroundStyle(C.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, H.gap)
                    .accessibilityIdentifier(ids + ".failed")
            }
        }
        .padding(.bottom, H.gap)
    }
}
