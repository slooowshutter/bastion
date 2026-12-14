import BastionKit
import SwiftUI

extension PhoneAgentTurnsSource {
    struct RecentTarget: Equatable {
        let agent: PhoneAgentFamily.ID
        let machine: PhoneMachineLink.ID
        let chat: BNChat

        var offersReply: Bool {
            chat.pendingApprovals == 0 && chat.state != .requiresAction && chat.lastSeq > 0 && chat.lastSeq < UInt64.max
        }
    }

    @MainActor func recentTarget() -> RecentTarget? {
        guard recentQuery != nil, !historyHeld(), let (chat, _) = current(),
              chat.createdMs > 0, chat.createdMs == agent.target.chat.created,
              chat.chatID.utf8.elementsEqual(agent.target.id.chatID.utf8),
              chat.workspaceID.utf8.elementsEqual(agent.target.id.workspaceID.utf8) else { return nil }
        return RecentTarget(agent: agent, machine: machine, chat: chat)
    }

    @MainActor func recentCalls(_ target: RecentTarget, visible: @MainActor () -> Bool) async -> Result<RecentToolHistory, PhoneCreateError>? {
        await readRecent(target, visible: visible, query: recentQuery,
                         unsupported: "Update this Mac to check recent tool calls.",
                         unavailable: "This Mac couldn’t provide the recorded calls.")
    }

    @MainActor func recordedReply(_ target: RecentTarget, visible: @MainActor () -> Bool) async -> Result<String?, PhoneCreateError>? {
        guard target.offersReply else { return nil }
        return await readRecent(target, visible: visible, query: replyQuery,
                                unsupported: "Update this Mac to preview recorded replies.",
                                unavailable: "This Mac couldn’t provide the recorded reply.")
    }

    @MainActor private func readRecent<Value: Sendable>(
        _ target: RecentTarget, visible: @MainActor () -> Bool, query: (@Sendable (BNChat) async throws -> Value)?,
        unsupported: String, unavailable: String
    ) async -> Result<Value, PhoneCreateError>? {
        func valid() -> Bool { !Task.isCancelled && visible() && target == recentTarget() }
        guard let query, target.chat.lastSeq > 0, target.chat.lastSeq < UInt64.max, valid() else { return nil }
        let result: Result<Value, PhoneCreateError>
        do {
            result = .success(try await query(target.chat))
        } catch {
            let message = (error as? CommandError)?.code == .invalidArgument ? unsupported : unavailable
            result = .failure(.init(message: message))
        }
        return valid() ? result : nil
    }
}

struct PhoneAgentRecentCalls: View {
    let source: PhoneAgentTurnsSource
    let target: PhoneAgentTurnsSource.RecentTarget
    var showsReply = false
    @Environment(\.scenePhase) private var phase
    private enum Check { case calls, reply }
    private enum Report {
        case calls(RecentToolHistory)
        case reply(String?)
    }

    private struct Visit {
        let id = UUID()
        let target: PhoneAgentTurnsSource.RecentTarget
        let check: Check
    }

    @State private var visit: Visit?
    @State private var response: Result<Report, PhoneCreateError>?

    private var canPreview: Bool { showsReply && source.replyQuery != nil && target.offersReply }

    var body: some View {
        let current = phase == .active && source.recentTarget() == target && (visit == nil || visit?.target == target)
            && (visit?.check != .reply || canPreview)
        Group {
            if target.chat.lastSeq == 0 || target.chat.lastSeq == UInt64.max {
                Text(target.chat.lastSeq == 0 ? "No recorded events yet." : "Recent tool calls unavailable.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("inspect.recent.unavailable")
            } else {
                VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                    Button("Check recent tool calls") { open(.calls) }
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .accessibilityIdentifier("inspect.recent")
                    if canPreview {
                        Button("Preview latest reply") { open(.reply) }
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .accessibilityIdentifier("inspect.reply")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(!current)
            }
        }
        .sheet(isPresented: Binding(get: { visit != nil && current }, set: { if !$0 { close() } })) {
            if let visit, visit.target == target, source.recentTarget() == target, phase == .active {
                contents(visit.check).task(id: visit.id) {
                    guard response == nil else { return }
                    let visible: @MainActor () -> Bool = { self.visit?.id == visit.id && phase == .active }
                    let result: Result<Report, PhoneCreateError>?
                    switch visit.check {
                    case .calls: result = await source.recentCalls(target, visible: visible)?.map(Report.calls)
                    case .reply: result = await source.recordedReply(target, visible: visible)?.map(Report.reply)
                    }
                    guard !Task.isCancelled, self.visit?.id == visit.id else { return }
                    guard let result else { return close() }
                    response = result
                }
            }
        }
        .onChange(of: current) { _, isCurrent in if !isCurrent { close() } }
        .onDisappear { close() }
    }

    @ViewBuilder private func contents(_ check: Check) -> some View {
        switch response {
        case .success(.calls(let report)):
            PhoneAgentCallsSheet(calls: report.calls, hasEarlierEvents: report.hasEarlierEvents)
        case .success(.reply(let line)):
            VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                HStack {
                    Text("Latest recorded reply").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done", action: close)
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .accessibilityIdentifier("inspect.reply.done")
                }
                ScrollView {
                    if let line {
                        VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                            Text("First line").font(.subheadline).foregroundStyle(.secondary)
                            Text(verbatim: line)
                                .privacySensitive()
                                .accessibilityIdentifier("inspect.reply.line")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("No reply to preview in the latest recorded events.")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("inspect.reply.empty")
                    }
                }
            }
            .padding()
            .presentationDetents([.medium, .large])
        case .failure, nil:
            let prefix = check == .reply ? "inspect.reply." : "inspect.recent."
            VStack(spacing: PhoneTheme.Home.gap) {
                if case .failure(let problem) = response {
                    Text(verbatim: problem.message).accessibilityIdentifier(prefix + "error")
                    Button("Try again") { open(check) }.accessibilityIdentifier(prefix + "retry")
                } else {
                    ProgressView(check == .reply ? "Checking recorded reply…" : "Checking recorded tool calls…")
                        .accessibilityIdentifier(prefix + "loading")
                }
                Button("Done", action: close).accessibilityIdentifier(prefix + "done")
            }
            .padding()
        }
    }

    private func open(_ check: Check) {
        guard phase == .active, source.recentTarget() == target, check != .reply || canPreview else { return }
        response = nil
        visit = Visit(target: target, check: check)
    }

    private func close() {
        visit = nil
        response = nil
    }
}
