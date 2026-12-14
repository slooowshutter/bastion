import BastionKit
import SwiftUI

extension PhoneAgentTurnsSource {
    struct RecentTarget: Equatable {
        let agent: PhoneAgentFamily.ID
        let machine: PhoneMachineLink.ID
        let chat: BNChat
    }

    @MainActor func recentTarget() -> RecentTarget? {
        guard recentQuery != nil, !historyHeld(), let (chat, _) = current(),
              chat.createdMs > 0, chat.createdMs == agent.target.chat.created,
              chat.chatID.utf8.elementsEqual(agent.target.id.chatID.utf8),
              chat.workspaceID.utf8.elementsEqual(agent.target.id.workspaceID.utf8) else { return nil }
        return RecentTarget(agent: agent, machine: machine, chat: chat)
    }

    @MainActor func recentCalls(_ target: RecentTarget, visible: @MainActor () -> Bool) async -> Result<RecentToolHistory, PhoneCreateError>? {
        func valid() -> Bool { !Task.isCancelled && visible() && target == recentTarget() }
        guard let recentQuery, target.chat.lastSeq > 0, target.chat.lastSeq < UInt64.max, valid() else { return nil }
        let result: Result<RecentToolHistory, PhoneCreateError>
        do {
            result = .success(try await recentQuery(target.chat))
        } catch {
            let unsupported = (error as? CommandError)?.code == .invalidArgument
            let message = unsupported ? "Update this Mac to check recent tool calls." : "This Mac couldn’t provide the recorded calls."
            result = .failure(.init(message: message))
        }
        return valid() ? result : nil
    }
}

struct PhoneAgentRecentCalls: View {
    let source: PhoneAgentTurnsSource
    let target: PhoneAgentTurnsSource.RecentTarget
    @Environment(\.scenePhase) private var phase
    private struct Visit {
        let id = UUID()
        let target: PhoneAgentTurnsSource.RecentTarget
    }

    @State private var visit: Visit?
    @State private var response: Result<RecentToolHistory, PhoneCreateError>?

    var body: some View {
        let current = phase == .active && source.recentTarget() == target && (visit == nil || visit?.target == target)
        Group {
            if target.chat.lastSeq == 0 || target.chat.lastSeq == UInt64.max {
                Text(target.chat.lastSeq == 0 ? "No recorded events yet." : "Recent tool calls unavailable.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("inspect.recent.unavailable")
            } else {
                Button("Check recent tool calls", action: open)
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .accessibilityIdentifier("inspect.recent")
                    .disabled(!current)
            }
        }
        .sheet(isPresented: Binding(get: { visit != nil && current }, set: { if !$0 { close() } })) {
            if let visit, visit.target == target, source.recentTarget() == target, phase == .active {
                contents.task(id: visit.id) {
                    guard response == nil else { return }
                    let result = await source.recentCalls(target) { self.visit?.id == visit.id && phase == .active }
                    guard !Task.isCancelled, self.visit?.id == visit.id else { return }
                    guard let result else { return close() }
                    response = result
                }
            }
        }
        .onChange(of: current) { _, isCurrent in if !isCurrent { close() } }
        .onDisappear { close() }
    }

    @ViewBuilder private var contents: some View {
        if case .success(let report) = response {
            PhoneAgentCallsSheet(calls: report.calls, hasEarlierEvents: report.hasEarlierEvents)
        } else {
            VStack(spacing: PhoneTheme.Home.gap) {
                if case .failure(let problem) = response {
                    Text(verbatim: problem.message).accessibilityIdentifier("inspect.recent.error")
                    Button("Try again", action: open).accessibilityIdentifier("inspect.recent.retry")
                } else {
                    ProgressView("Checking recorded tool calls…").accessibilityIdentifier("inspect.recent.loading")
                }
                Button("Done", action: close).accessibilityIdentifier("inspect.recent.done")
            }
            .padding()
        }
    }

    private func open() {
        guard phase == .active, source.recentTarget() == target else { return }
        response = nil
        visit = Visit(target: target)
    }

    private func close() {
        visit = nil
        response = nil
    }
}
