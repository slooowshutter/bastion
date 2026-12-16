import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

extension PhoneHomeTestVisit {
    func current(_ chief: NeedsYouChief) -> Bool {
        guard visible(), !answers.visiting, chief.checked, chief.item.kind == .question, !chief.item.choices.isEmpty,
              NeedsYouChiefReceipt(chief, in: model, homeVisit: id) != nil else { return false }
        if chief.item.workspaceID.isEmpty { return true }
        guard chief.opensWorkspace, let host = model.hosts.first(where: { $0.id == chief.recordID }),
              let space = host.work.workspaces.first(where: { $0.workspaceID == chief.item.workspaceID }) else { return false }
        return space.state == .ready && space.createdMs > 0 && space.archivedMs == 0
            && space.movedMs == 0 && space.moveID.isEmpty && space.movedToHostID.isEmpty
    }

    func choose(_ choiceID: String, for chief: NeedsYouChief, expanded: @escaping @MainActor () -> Bool) {
        guard current(chief) else { return }
        answers.answerChief(chief, choiceID: choiceID, note: "", model: model, home: self) {
            current(chief) && expanded()
        }
    }
}

/// The ordinary row still opens Needs you. Only an expanded, current question
/// exposes its choices here. Notes, tests and results stay on the full page.
struct PhoneHomeChief: View {
    let chief: NeedsYouChief
    let visit: PhoneHomeTestVisit
    let interacted: @MainActor () -> Void
    let listed: @MainActor () -> Bool

    private struct Review {
        let id = UUID()
        let question: NeedsYouChief
    }

    @State private var review: Review?
    @State private var mounted = false
    private var ids: String { "home.chief.\(chief.recordID).\(chief.item.itemID)" }

    private var current: Bool {
        let question = review?.question ?? chief
        return mounted && listed() && chief.samePresentation(as: question) && visit.current(question)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            if chief.sending != nil && (!current || review == nil) {
                Text("Sending…")
                    .phoneFont(H.rowSize, .medium).foregroundStyle(C.soft)
                    .accessibilityIdentifier(ids + ".sending")
            } else if current {
                Button {
                    guard current else { return }
                    interacted()
                    review = review == nil ? Review(question: chief) : nil
                } label: {
                    Label(review == nil ? "Review question" : "Hide question", systemImage: review == nil ? "chevron.down" : "chevron.up")
                        .phoneFont(H.rowSize, .medium)
                        .foregroundStyle(C.accent)
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .disabled(chief.sending != nil)
                .accessibilityIdentifier(ids + ".review")
                .accessibilityValue(review == nil ? "Collapsed" : "Expanded")
                if let review { question(review) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, H.gap)
        .onAppear { mounted = true }
        .onDisappear { mounted = false; review = nil }
        .onChange(of: visit.id) { review = nil }
        .onChange(of: current) { if !current { review = nil } }
    }

    private func question(_ shown: Review) -> some View {
        let original = shown.question
        let answers = visit.answers
        let busy = !answers.state.chiefSending.isEmpty || !answers.state.sending.isEmpty || answers.pendingReopen != nil
        return VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: original.place(manyMachines: true))
                .phoneFont(H.detailSize).foregroundStyle(C.soft)
            Text(verbatim: original.title)
                .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                .accessibilityIdentifier(ids + ".title")
            Text(verbatim: original.item.body)
                .phoneFont(H.rowSize).foregroundStyle(C.body)
                .accessibilityIdentifier(ids + ".body")
            ChiefAnswerArm(chief: original, visit: shown.id) { armed in
                VStack(spacing: H.gap) {
                    ForEach(original.item.choices, id: \.choiceID) { choice in
                        NeedsYouChiefOption(title: choice.label, sending: chief.sending == choice.choiceID, off: busy || !armed()) {
                            guard !busy, armed(), review?.id == shown.id, current else { return }
                            interacted()
                            visit.choose(choice.choiceID, for: original) {
                                armed() && review?.id == shown.id && current
                            }
                        }
                        .accessibilityIdentifier(ids + ".choice." + choice.choiceID)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, H.gap)
    }
}
