import BastionKit
import SwiftUI
import os

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

/// A separate snapshot of the tool profile, read only on the owner's tap.
struct PhoneToolAccess: View {
    struct Source {
        let id: PhoneAgentCalls.ID
        let connection: Connection
        let current: @MainActor () -> Bool

        @MainActor func read() async -> Result<ChatToolAccess, PhoneCreateError>? {
            guard !Task.isCancelled, ObjectIdentifier(connection) == id.connection, current() else { return nil }
            do {
                guard let generation = await connection.chatActionGeneration else { throw ConnectionError.stopped }
                guard !Task.isCancelled, current() else { return nil }
                let result = try await ChatToolAccess.read(chatID: id.ref.chatID, on: connection, generation: generation)
                guard !Task.isCancelled, current() else { return nil }
                return .success(result)
            } catch {
                guard !Task.isCancelled, current() else { return nil }
                Logger(subsystem: "com.marclamy.bastion", category: "phone-tool-access")
                    .error("Tool access failed: \(String(describing: error), privacy: .private)")
                return .failure(PhoneCreateError(message: "Couldn’t check tool access. Check the Mac’s connection and try again."))
            }
        }
    }

    let source: Source
    @Binding var showing: Bool
    @State private var response: Result<ChatToolAccess, PhoneCreateError>?
    @State private var task: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            if showing {
                HStack {
                    Button("Back to calls") { close() }
                        .frame(minHeight: M.tap)
                        .accessibilityIdentifier("access.back")
                    Spacer(minLength: 0)
                    Button("Refresh") { request() }
                        .frame(minHeight: M.tap)
                        .disabled(task != nil)
                        .accessibilityIdentifier("access.refresh")
                }
                .phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                switch response {
                case .success(let report):
                    listing(report)
                case .failure(let issue):
                    Text(verbatim: issue.message)
                        .phoneFont(H.rowSize).foregroundStyle(C.del)
                        .accessibilityIdentifier("access.failure")
                    Spacer(minLength: 0)
                case nil:
                    ProgressView("Checking tool access…")
                    Spacer(minLength: 0)
                }
            } else {
                Button {
                    request()
                } label: {
                    Label("Check tool access", systemImage: "list.bullet.clipboard")
                        .phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                        .frame(minHeight: M.tap)
                }
                .accessibilityIdentifier("calls.access")
            }
        }
        .onChange(of: source.id) { close() }
        .onChange(of: phase) { if phase != .active { close() } }
        .onDisappear { close() }
    }

    private func request() {
        guard task == nil, phase != .background else { return }
        showing = true
        response = nil
        task = Task {
            let result = await source.read()
            guard !Task.isCancelled else { return }
            task = nil
            response = result
            if result == nil { showing = false }
        }
    }

    private func close() {
        task?.cancel()
        task = nil
        response = nil
        showing = false
    }

    private func listing(_ report: ChatToolAccess) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: H.gap) {
                Text("Snapshot reported by this Mac")
                    .phoneFont(H.detailSize).foregroundStyle(C.soft)
                Text(verbatim: report.summary)
                    .phoneFont(H.rowSize, .medium)
                    .foregroundStyle(report.incomplete ? C.amber : C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("access.summary")
                ForEach(report.rows) { row in
                    VStack(alignment: .leading, spacing: H.gap) {
                        Text(verbatim: row.name).phoneFont(H.rowSize, .medium)
                        Text(verbatim: row.source).phoneFont(H.detailSize).foregroundStyle(C.soft)
                        Text(verbatim: row.status)
                            .phoneFont(H.detailSize, .medium)
                            .foregroundStyle(row.available ? C.add : C.soft)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(M.cardInside)
                    .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("access.row.\(row.id)")
                }
            }
        }
    }
}
