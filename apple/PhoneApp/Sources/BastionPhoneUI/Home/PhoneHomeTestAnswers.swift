import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias N = PhoneTheme.NeedsYou

struct PhoneHomeTestAnswers: View {
    let test: NeedsYouTest
    let visit: PhoneHomeTestVisit
    let ids: String
    let sending: BNTestAnswer?
    let interacted: @MainActor () -> Void
    let expanded: @MainActor () -> Bool

    private enum Page { case initial, more, note }
    @State private var page = Page.initial
    @State private var drawing = UUID()
    @State private var text = ""

    static var delay: String {
        Duration.seconds(Limits.testLaterFor).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    private func show(_ next: Page) {
        drawing = UUID()
        text = ""
        page = next
    }

    var body: some View {
        let off = sending != nil || !visit.answers.canAnswer(test, model: visit.model)
        let visible: @MainActor () -> Bool = { [drawing] in drawing == self.drawing && expanded() }
        let ready: @MainActor () -> Bool = {
            !off && visible() && visit.current(test) && visit.answers.canAnswer(test, model: visit.model)
        }
        VStack(alignment: .leading, spacing: H.gap) {
            switch page {
            case .initial:
                AnswerButton(title: "Works", filled: true, sending: sending == .works, off: off) {
                    guard ready() else { return }
                    interacted()
                    visit.works(test, expanded: visible)
                }
                .accessibilityIdentifier(ids + ".works")
                AnswerButton(title: "More answers", filled: false, sending: false, off: off) {
                    guard ready() else { return }
                    interacted()
                    show(.more)
                }
                .accessibilityIdentifier(ids + ".more")
            case .more:
                AnswerButton(title: "Does not work", filled: false, sending: false, off: off) {
                    guard ready() else { return }
                    interacted()
                    show(.note)
                }
                .accessibilityHint("Write a note before sending.")
                .accessibilityIdentifier(ids + ".doesNotWork")
                Text("Later hides this test for \(Self.delay).")
                    .phoneFont(H.detailSize).foregroundStyle(C.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(ids + ".delay")
                AnswerButton(title: "Later", filled: false, sending: sending == .later, off: off) {
                    guard ready() else { return }
                    interacted()
                    visit.later(test, expanded: visible)
                }
                .accessibilityHint("Hides this test for \(Self.delay).")
                .accessibilityIdentifier(ids + ".later")
            case .note:
                editor(off: off, visible: visible, ready: ready)
            }
            if page != .initial {
                AnswerButton(title: "Cancel", filled: false, sending: false, off: off) {
                    guard ready() else { return }
                    interacted()
                    show(.initial)
                }
                .accessibilityIdentifier(ids + ".cancel")
            }
        }
        .onDisappear { show(.initial) }
    }

    @ViewBuilder private func editor(off: Bool, visible: @escaping @MainActor () -> Bool, ready: @escaping @MainActor () -> Bool) -> some View {
        let words = NeedsYouNoteWords.doesNotWork(test)
        let shown = text
        let valid = NeedsYouAnswers.HomeTestAction.validNote(shown)
        Text(verbatim: words.ask)
            .phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
            .fixedSize(horizontal: false, vertical: true)
        TextField(words.placeholder, text: Binding(get: { text }, set: { if ready() { text = $0 } }), axis: .vertical)
            .phoneFont(N.noteFieldSize, lineHeight: N.noteFieldLine)
            .foregroundStyle(C.text)
            .lineLimit(N.noteFieldMinLines...N.noteFieldMaxLines)
            .padding(N.noteFieldInside)
            .background(RoundedRectangle(cornerRadius: N.noteFieldRadius).fill(C.bg))
            .disabled(off)
            .accessibilityLabel(words.field)
            .accessibilityIdentifier(ids + ".note")
        Text("Sending may ask the agent in \(test.workspace) to start a fix.")
            .phoneFont(H.detailSize).foregroundStyle(C.body)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(ids + ".hint")
        if shown.utf8.count > Limits.testNoteMaxBytes {
            Text("Shorten the note to \(Limits.testNoteMaxBytes) bytes or fewer.")
                .phoneFont(H.detailSize).foregroundStyle(C.amber)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(ids + ".length")
        }
        AnswerButton(title: "Send", filled: true, sending: sending == .doesNotWork, off: off || !valid) {
            guard valid, ready() else { return }
            interacted()
            visit.sendNote(shown, for: test) { visible() ? text : nil }
        }
        .accessibilityIdentifier(ids + ".send")
    }
}
