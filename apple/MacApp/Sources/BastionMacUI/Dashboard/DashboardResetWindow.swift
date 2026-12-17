import BastionKit
import SwiftUI

/// The default and the window have separate commands. Hold the other control
/// while one is being reviewed so a change cannot outlive its original default.
struct DashboardResetWindow: View {
    @ObservedObject var usage: DashboardUsage
    let target: ResetWindowEditor.Target
    let look: DashboardLook

    private struct Proposal {
        let window: ResetWindowEditor.Window
        let reading: ResetWindowEditor.Reading
    }

    @State private var toggle = UsageChange<ResetDefault>()
    @State private var editor = ResetWindowEditor()
    @State private var active: DashboardUsage.ResetVisit?
    @State private var proposal: Proposal?
    @State private var step = UUID()

    private var scope: String { "\(target.policy.owner.name) on \(target.machine)" }
    private var identifier: String { "usage-reset-window-\(target.policy.id)" }
    private var enabled: Bool { target.policy.automatic && !toggle.busy && !toggle.prepared }

    var body: some View {
        let visit = usage.resetVisit(for: target, checkCover: false)
        DashboardUsageSwitch(
            target: target, look: look, title: target.policy.owner.name,
            switchLabel: "Automatically restart after a limit for \(scope)",
            identifier: "usage-reset-default-\(target.policy.id)", enabled: !editor.busy && proposal == nil,
            resolve: { usage.currentResetDefault(target.policy.id) }, action: toggle
        ) {
            if let visit, active == visit {
                controls(visit, step: step)
            }
        }
        .onChange(of: visit, initial: true) { _, current in clear(current) }
        .onChange(of: enabled) { if !enabled { clear(visit) } }
        .onDisappear { clear(nil) }
    }

    private func clear(_ visit: DashboardUsage.ResetVisit?) {
        active = visit
        step = UUID()
        proposal = nil
        editor.clear()
    }

    private func current(_ visit: DashboardUsage.ResetVisit, _ id: UUID) -> ResetWindowEditor.Target? {
        guard step == id, active == visit, enabled,
              usage.resetVisit(for: target, checkCover: true) == visit else { return nil }
        return visit.target
    }

    private func controls(_ visit: DashboardUsage.ResetVisit, step id: UUID) -> some View {
        let reading = editor.reading(for: visit.target)
        return VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            Text(verbatim: reading.map { "Longest wait · \($0.window.label)" } ?? "Longest wait")
                .foregroundStyle(look.strong)
                .accessibilityIdentifier(identifier + ".current")
            if let proposal, proposal.reading == reading {
                confirmation(proposal, visit: visit, step: id)
            } else {
                Text(target.policy.automatic ? "If the reset takes longer, the chat waits for you." :
                        "Turn on automatic restarts to change the longest wait.")
                    .font(look.ui(DashboardMetrics.smallFont))
                    .foregroundStyle(look.body)
                if let reading {
                    ViewThatFits(in: .horizontal) {
                        HStack { choices(reading, visit: visit, step: id) }.fixedSize()
                        VStack(alignment: .leading) { choices(reading, visit: visit, step: id) }
                    }
                }
                Button {
                    guard !editor.busy, current(visit, id) != nil else { return }
                    let request = UUID()
                    step = request
                    Task {
                        await editor.check(visit.target) { current(visit, request) }
                    }
                } label: {
                    Text(editor.busy ? "Checking…" : reading == nil ? "Check longest wait" : "Check again")
                        .foregroundStyle(look.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Check longest wait for \(scope)")
                .accessibilityIdentifier(identifier + ".check")
                if let message = editor.message(for: visit.target), !editor.busy {
                    Text(verbatim: message)
                        .foregroundStyle(look.strong)
                        .accessibilityIdentifier(identifier + ".message")
                        .onAppear { AccessibilityNotification.Announcement(message).post() }
                }
            }
        }
        .controlSize(.small)
        .disabled(!enabled || editor.busy)
    }

    private func choices(_ reading: ResetWindowEditor.Reading, visit: DashboardUsage.ResetVisit, step id: UUID) -> some View {
        ForEach(ResetWindowEditor.Window.allCases, id: \.rawValue) { choice in
            Button(choice.label) {
                guard !editor.busy, current(visit, id) != nil, choice != reading.window,
                      editor.reading(for: visit.target) == reading else { return }
                step = UUID()
                proposal = Proposal(window: choice, reading: reading)
            }
            .disabled(choice == reading.window)
            .accessibilityLabel("Longest wait of \(choice.label) for \(scope)")
            .accessibilityAddTraits(choice == reading.window ? .isSelected : [])
            .accessibilityIdentifier(identifier + "." + choice.rawValue)
        }
    }

    private func confirmation(_ change: Proposal, visit: DashboardUsage.ResetVisit, step id: UUID) -> some View {
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            Text(verbatim: "Change the longest wait for \(scope) from \(change.reading.window.label) to \(change.window.label)?")
                .foregroundStyle(look.strong)
                .accessibilityIdentifier(identifier + ".question")
            Text("The Mac checks scheduled and held waits again, even for chats set to On. A shorter limit can stop a scheduled restart. A longer limit can let work resume while you’re away.")
            HStack {
                Button("Cancel", role: .cancel) {
                    guard step == id else { return }
                    step = UUID()
                    proposal = nil
                }
                .accessibilityIdentifier(identifier + ".cancel")
                Button("Save longest wait") {
                    guard !editor.busy, current(visit, id) != nil, editor.reading(for: visit.target) == change.reading else { return }
                    let request = UUID()
                    step = request
                    proposal = nil
                    Task {
                        await editor.select(change.window, from: change.reading, for: visit.target) { current(visit, request) }
                    }
                }
                .accessibilityIdentifier(identifier + ".save")
            }
        }
    }
}
