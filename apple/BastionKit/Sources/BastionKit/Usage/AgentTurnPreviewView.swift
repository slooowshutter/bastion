import SwiftUI

@MainActor
final class RecordedTurnReader: ObservableObject {
    enum Phase {
        case closed
        case reading
        case ready(AgentTurnPreview)
        case unavailable
    }

    private var request: AgentTurnCalls.Request?
    private(set) var task: Task<Void, Never>?
    @Published private var state = Phase.closed

    func phase(for item: AgentTurnCalls.Request) -> Phase {
        item == request ? state : .closed
    }

    func close() {
        task?.cancel()
        task = nil
        request = nil
        state = .closed
    }

    func open(_ item: AgentTurnCalls.Request, read: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview) {
        guard request == nil else { return }
        request = item
        state = .reading
        task = Task { [weak self] in
            guard !Task.isCancelled, self?.request == item else { return }
            let outcome: Phase
            do {
                let value = try await read(item)
                outcome = value.request == item ? .ready(value) : .unavailable
            } catch {
                outcome = .unavailable
            }
            // Closing and reopening the same turn must retire the original read too.
            guard !Task.isCancelled, let self, self.request == item else { return }
            self.task = nil
            self.state = outcome
        }
    }

    static func text(_ field: AgentTurnPreview.Field) -> String {
        if field.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return field.cut ? "Text omitted" : "No recorded text"
        }
        return field.cut ? field.text + "\n… Preview shortened" : field.text
    }
}

struct AgentTurnPreviewView: View {
    let request: AgentTurnCalls.Request
    let read: @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview
    @StateObject private var reader = RecordedTurnReader()

    var body: some View {
        let phase = reader.phase(for: request)
        let closed = if case .closed = phase { true } else { false }
        VStack(alignment: .leading, spacing: 6) {
            Button(closed ? "Show prompt and response" : "Hide prompt and response") {
                if closed { reader.open(request, read: read) } else { reader.close() }
            }
            .accessibilityIdentifier("agent.turns.preview")
            switch phase {
            case .closed: EmptyView()
            case .reading: Text("Reading recorded text…")
            case .unavailable:
                Text("Couldn’t verify this turn on the Mac.")
                    .accessibilityIdentifier("agent.turns.preview.unavailable")
                Button("Try again") {
                    reader.close()
                    reader.open(request, read: read)
                }
                .accessibilityIdentifier("agent.turns.preview.retry")
            case .ready(let value):
                field("Prompt", value.prompt, id: "prompt")
                field("Final response", value.response, id: "response")
                if let failure = value.failure {
                    field("Error", failure, id: "failure")
                }
            }
        }
        .onChange(of: request) { reader.close() }
        .onDisappear { reader.close() }
        #if os(macOS)
        .onKeyPress(.escape) {
            guard !closed else { return .ignored }
            reader.close()
            return .handled
        }
        #endif
    }

    private func field(_ title: String, _ value: AgentTurnPreview.Field, id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title).font(.caption.weight(.semibold))
            Text(verbatim: RecordedTurnReader.text(value))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agent.turns.preview." + id)
    }
}
