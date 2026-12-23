import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneResetWindow: View {
    let target: ResetWindowEditor.Target
    @Binding var operation: UUID?
    let current: @MainActor () -> ResetWindowEditor.Target?

    private struct Review {
        let id = UUID()
        let reading: ResetWindowEditor.Reading
        let choice: ResetWindowEditor.Window
    }

    @State private var editor = ResetWindowEditor()
    @State private var visit: UUID?
    @State private var review: Review?
    @State private var task: Task<Void, Never>?

    private var context: String { "\(target.policy.owner.name) on \(target.machine)" }
    private var live: Bool { target.policy.automatic && current() == target }

    var body: some View {
        let shown = visit
        let reading = live ? editor.reading(for: target) : nil
        let blocked = shown == nil || !live || task != nil || editor.busy
        VStack(alignment: .leading, spacing: H.gap) {
            Text("Longest wait")
                .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            if let review, review.reading == reading, operation == shown {
                confirmation(review, shown: shown)
                    .disabled(blocked)
            } else {
                Text("If a limit resets later, the chat waits for you.")
                    .phoneFont(H.detailSize).foregroundStyle(C.body)
                Button {
                    guard operation == nil, review == nil else { return }
                    submit(nil, shown: shown)
                } label: {
                    Label(reading == nil ? "Check longest wait" : "Check again", systemImage: "arrow.clockwise")
                        .phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                        .frame(minHeight: M.tap)
                }
                .accessibilityLabel(Text(verbatim: "Check longest wait for \(context)"))
                .accessibilityIdentifier("usage.window.check")
                .disabled(blocked || operation != nil)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: H.gap) { choices(reading, shown: shown) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 0) { choices(reading, shown: shown) }
                }
                .disabled(blocked || operation != nil || reading == nil)
                if live, let message = editor.message(for: target) {
                    Text(verbatim: message)
                        .phoneFont(H.detailSize, .medium).foregroundStyle(C.text)
                        .accessibilityIdentifier("usage.window.message")
                        .id(message)
                        .onAppear { AccessibilityNotification.Announcement(message).post() }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { visit = UUID() }
        .onChange(of: target) { retire() }
        .onChange(of: live) { retire() }
        .onDisappear { retire(); visit = nil }
    }

    private func choices(_ reading: ResetWindowEditor.Reading?, shown: UUID?) -> some View {
        ForEach(ResetWindowEditor.Window.allCases, id: \.rawValue) { choice in
            let selected = choice == reading?.window
            Button {
                guard let shown, shown == visit, live, operation == nil, task == nil, !editor.busy,
                      let reading, reading == editor.reading(for: target), !selected else { return }
                operation = shown
                review = Review(reading: reading, choice: choice)
            } label: {
                Label(choice.label, systemImage: selected ? "checkmark.circle.fill" : "circle")
                    .phoneFont(H.rowSize, .medium).foregroundStyle(selected ? C.text : C.accent)
                    .frame(minHeight: M.tap)
            }
            .disabled(selected)
            .accessibilityLabel(Text(verbatim: "\(choice.label) for \(context)"))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("usage.window." + choice.rawValue)
        }
    }

    private func confirmation(_ change: Review, shown: UUID?) -> some View {
        VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: "Change the longest wait for \(context) from \(change.reading.window.label) to \(change.choice.label)?")
                .phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                .accessibilityIdentifier("usage.window.review")
            Text("A shorter wait can stop scheduled restarts, even for chats set to On. A longer wait can let held chats resume while you’re away. Chats set to Off stay off.")
                .phoneFont(H.detailSize).foregroundStyle(C.body)
            Button("Save longest wait") { submit(change, shown: shown) }
                .accessibilityIdentifier("usage.window.save")
                .frame(minHeight: M.tap)
            Button("Cancel", role: .cancel) {
                guard review?.id == change.id, shown == visit, task == nil else { return }
                review = nil
                operation = nil
            }
            .accessibilityIdentifier("usage.window.cancel")
            .frame(minHeight: M.tap)
        }
        .phoneFont(H.rowSize, .semibold).foregroundStyle(C.accent)
    }

    private func submit(_ change: Review?, shown: UUID?) {
        guard let shown, shown == visit, live, task == nil, !editor.busy else { return }
        if let change {
            guard operation == shown, review?.id == change.id,
                  change.reading == editor.reading(for: target) else { return }
        }
        operation = shown
        review = nil
        task = Task {
            defer {
                if visit == shown {
                    operation = nil
                    task = nil
                    visit = UUID()
                }
            }
            let resolve: @MainActor () -> ResetWindowEditor.Target? = {
                guard !Task.isCancelled, visit == shown, operation == shown, live else { return nil }
                return target
            }
            if let change {
                await editor.select(change.choice, from: change.reading, for: target, current: resolve)
            } else {
                await editor.check(target, current: resolve)
            }
        }
    }

    private func retire() {
        if operation == visit { operation = nil }
        visit = UUID()
        task?.cancel()
        task = nil
        review = nil
        editor.clear()
    }
}
