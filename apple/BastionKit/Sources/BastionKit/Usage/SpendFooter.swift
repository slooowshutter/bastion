import SwiftUI

@MainActor
final class SpendCallReader: ObservableObject {
    enum Phase: Equatable {
        case idle, loading, ready(UInt64), failed
    }

    @Published private(set) var phase: Phase = .idle
    private(set) var task: Task<Void, Never>?

    func start(_ read: @escaping @MainActor () async throws -> UInt64) {
        guard phase == .idle || phase == .failed else { return }
        phase = .loading
        task = Task { [weak self] in
            let result: Phase
            do {
                result = .ready(try await read())
            } catch {
                // Transport errors may contain private host text.
                result = .failed
            }
            guard !Task.isCancelled, let self else { return }
            task = nil
            phase = result
        }
    }

    func close() {
        task?.cancel()
        task = nil
        phase = .idle
    }
}

/// Reported usage and an optional, explicit count for the same snapshot interval.
public struct SpendFooter: View {
    private let tokens: String
    private let read: @MainActor () async throws -> UInt64
    @StateObject private var reader = SpendCallReader()

    public init(_ breakdown: WorkspaceBreakdown, read: @escaping @MainActor () async throws -> UInt64) {
        tokens = Self.tokenText(breakdown)
        self.read = read
    }

    static func tokenText(_ breakdown: WorkspaceBreakdown) -> String {
        guard let total = breakdown.totalTokens else { return "Token count unavailable" }
        let count = total == 1 ? "1 token" : UsageBoard.tokensText(total) + " tokens"
        return breakdown.tokensPartial ? count + " reported · Incomplete" : count
    }

    nonisolated static func callCount(_ report: BNUsageReport) -> UInt64? {
        guard !report.cut, report.rows.count <= Limits.usageRowsMax, report.priceCoverage.isEmpty,
              report.workspaceModels.isEmpty, report.dayCoverage.isEmpty, report.unknownFields.data.isEmpty else { return nil }
        var sources = Set<String>()
        var count: UInt64 = 0
        for row in report.rows {
            guard row.keys.count == 1, let source = row.keys.first, !source.allSatisfy(\.isWhitespace),
                  sources.insert(source).inserted, row.calls > 0, row.failures <= row.calls,
                  row.turns == 0, row.sharedTurns == 0, row.tsMs == 0, row.chatID.isEmpty, row.turnID.isEmpty,
                  row.costReportedUsd == 0, !row.hasInputNew, !row.hasCacheRead, !row.hasCacheWrite,
                  !row.hasOutput, !row.hasReasoning, row.unknownFields.data.isEmpty,
                  row.calls <= UInt64.max - count else { return nil }
            count += row.calls
        }
        return count
    }

    public var body: some View {
        VStack(alignment: .leading) {
            Text(verbatim: tokens).accessibilityIdentifier("usage.models.tokens")
            switch reader.phase {
            case .idle:
                Button("Check tool calls") { reader.start(read) }
                    .accessibilityIdentifier("usage.models.calls.check")
            case .loading:
                Text("Counting tool calls…")
            case .ready(let count):
                Text(verbatim: HourlyToolActivity.Counts.text(count))
                    .accessibilityIdentifier("usage.models.calls.count")
            case .failed:
                Text("Couldn’t verify tool calls for this period.")
                Button("Try again") { reader.start(read) }
                    .accessibilityIdentifier("usage.models.calls.retry")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { reader.close() }
    }
}
