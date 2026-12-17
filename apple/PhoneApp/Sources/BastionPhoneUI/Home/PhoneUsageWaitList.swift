import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneUsageWaitList: View {
    let now: Date
    var model: PhoneModel?
    var recordID = ""
    var accountNow: (@MainActor () -> Date?)?
    var accountSummary: (@MainActor ([UsageWaitAction.Target]) -> String?)?
    var available: @MainActor () -> Bool = { false }
    var activity: (@MainActor (UUID, Bool) -> Void)?
    let current: @MainActor () -> [UsageWaitAction.Target]?

    @Environment(\.scenePhase) private var phase
    @State private var visit: PhoneUsageWaitChoice?
    @State private var issue: String?

    var body: some View {
        rows
            .sheet(item: Binding(get: { visit }, set: { if $0 == nil { close() } })) { pick in
                PhoneUsageWaitPicker(pick: pick, model: model, close: close, report: { issue = $0; close() })
            }
            .onChange(of: phase) { if phase != .active { close() } }
    }

    @ViewBuilder private var rows: some View {
        if let targets = current() {
            VStack(alignment: .leading, spacing: H.gap) {
                Text(verbatim: UsageWait.summary(targets.map(\.policy)))
                    .phoneFont(H.rowSize, .semibold).foregroundStyle(targets.isEmpty ? C.soft : C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("usage.wait.summary")
                if !targets.isEmpty, let clock = accountNow.map({ $0() }) ?? now {
                    let updates = UsageWait.accountUpdates(targets.map(\.policy), now: clock, local: Date())
                    if !updates.isEmpty {
                        TimelineView(.explicit(updates)) { _ in
                            TimelineView(.everyMinute) { _ in
                                if let summary = accountSummary?(targets) {
                                    Text(verbatim: summary).phoneFont(H.detailSize).foregroundStyle(C.body)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .accessibilityIdentifier("usage.wait.accounts")
                                }
                            }
                        }
                    }
                }
                if let issue {
                    Text(verbatim: issue).phoneFont(H.detailSize).foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("usage.wait.issue")
                }
                let order = targets.map(\.policy.id)
                ForEach(targets, id: \.policy.id) { target in
                    row(target, order: order)
                }
                .id(order)
                if let explanation = UsageWait.restartExplanation(targets.map(\.policy)) {
                    Text(verbatim: explanation)
                        .phoneFont(H.detailSize).foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("usage.wait.explanation")
                }
            }
        } else {
            Text("Waiting chats are unavailable on this Mac.")
                .phoneFont(H.rowSize).foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("usage.wait.unavailable")
        }
    }

    private func row(_ target: UsageWaitAction.Target, order: [String]) -> some View {
        let wait = target.policy
        return VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: wait.title)
                .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("usage.wait.title")
            Text(verbatim: [wait.workspace, wait.agent, wait.account].filter { !$0.isEmpty }.joined(separator: " · "))
                .phoneFont(H.detailSize, .medium).foregroundStyle(C.body)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: wait.detail(now: now, timeZone: .current, locale: .current))
                .phoneFont(H.detailSize).foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("usage.wait.detail")
            PhoneUsageToggle<UsageWait>(
                target: target, current: {
                    guard let live = current(), live.map(\.policy.id) == order else { return nil }
                    return live.first { $0.policy.id == wait.id && $0.policy.canChangeRestart }
                },
                scope: "usage.wait", label: "Restart automatically",
                spoken: "Restart \(wait.title) automatically in \(wait.workspace) on \(target.machine)",
                question: "Change restart for this chat?",
                notice: { wait.restartNotice(now: now, timeZone: .current, locale: .current) },
                held: wait.resetTooFar, activity: activity)
                .disabled(!wait.canChangeRestart || visit != nil)
            if let model, let pick = PhoneUsageWaitChoice(target, recordID: recordID, model: model, live: { [available, current] in
                available() ? current() : nil
            }) {
                Button("Choose another account") {
                    guard visit == nil, pick.current(in: model) == pick.target else { return }
                    issue = nil
                    visit = pick
                }
                .phoneFont(H.rowSize, .semibold).foregroundStyle(C.accent)
                .frame(minHeight: M.tap)
                .disabled(visit != nil || !available())
                .accessibilityLabel(Text(verbatim: "Choose another account for " + pick.context))
                .accessibilityIdentifier("usage.wait.choose")
            }
        }
        .padding(M.cardInside)
        .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
    }

    private func close() {
        visit?.close()
        visit = nil
    }
}

struct PhoneUsageWaitPicker: View {
    let pick: PhoneUsageWaitChoice
    let model: PhoneModel?
    let close: @MainActor () -> Void
    let report: @MainActor (String) -> Void
    var fromRail = false
    var doneID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: H.gap) {
                Text("Choose another account").phoneFont(H.sectionSize, .semibold)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: pick.context).phoneFont(H.rowSize, .medium)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("usage.wait.context")
                NeedsYouLimitCard(ask: pick.ask, chat: pick.target.chat, model: model,
                    open: close, report: report, visit: pick, doneID: fromRail ? "rail.wait.back" : doneID)
            }
            .foregroundStyle(C.text)
            .padding(M.side)
        }
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationBackground(C.bg)
        .onDisappear { pick.close() }
    }
}
