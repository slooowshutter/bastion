import BastionKit
import SwiftUI

/// The server gives one declared type per column, sometimes none. Compare the
/// exact returned text within one column, without inferring a numeric type.
struct DataResultProfile: Sendable {
    enum Failure: Error { case changed, invalid }

    let loaded: Int
    let partial: Bool
    private(set) var nulls = 0
    private(set) var missing = 0
    private(set) var masked = 0
    private(set) var cut = 0
    let distinct: Int
    // Number of distinct values occurring exactly this many times.
    let frequencies: [Int: Int]

    static func eligible(_ result: BNDataResult) -> Bool {
        !result.hasError && !result.columns.isEmpty && result.rows.count <= Limits.dataQueryRowsMax
            && result.tag.split(separator: " ").first?.uppercased() != "EXPLAIN"
            && !(result.columns.count == 1 && result.columns.first?.name.uppercased() == "QUERY PLAN")
    }

    init(_ result: BNDataResult, column: Int) throws {
        guard Self.eligible(result), result.columns.indices.contains(column),
              try result.serializedData().count <= Limits.dataResultBytes else { throw Failure.invalid }
        loaded = result.rows.count
        partial = result.more
        let field = result.columns[column]
        let hidden = DataExport.isPrivate(field) || ToolCallText.sensitive(field.name)
        var counts: [Data: Int] = [:]
        for row in result.rows {
            try Task.checkCancellation()
            guard row.cells.indices.contains(column), row.cells.count <= result.columns.count else {
                missing += 1
                continue
            }
            let cell = row.cells[column]
            if cell.cut {
                cut += 1
            } else if cell.bytes != cell.text.utf8.count || cell.bytes > Limits.dataCellMaxBytes
                        || (cell.isNull && cell.bytes != 0) {
                missing += 1
            } else if cell.isNull {
                nulls += 1
            } else if hidden || ToolCallText.sensitive(cell.text)
                        || cell.text.contains(/(?i)\[(?:hidden|redacted|masked|omitted)\]|•••|\*\*\*/)
                        || cell.text.wholeMatch(of: /(?i)\s*(?:hidden|redacted|masked|omitted)\s*/) != nil {
                masked += 1
            } else {
                counts[Data(cell.text.utf8), default: 0] += 1
            }
        }
        distinct = counts.count
        frequencies = counts.values.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    struct Source: Equatable {
        let owner: ObjectIdentifier
        let link: ObjectIdentifier
        let grid: UUID
        let schema: UUID
        let result: UUID
        let visit: UUID

        @MainActor init?(_ model: DataModel, visit: UUID) {
            guard model.page == .console, model.error == nil, model.consolePlan == nil, model.stoppedQuery == nil,
                  !model.busy, !model.isRunning, model.currentDiscovery, model.connectionState(model.selectedID) == .open,
                  model.currentNavigation(grid: model.gridID, revision: model.structureID),
                  let answer = model.console, DataResultProfile.eligible(answer),
                  let connection = model.explainConnection() else { return nil }
            owner = ObjectIdentifier(model)
            link = ObjectIdentifier(connection)
            grid = model.gridID
            schema = model.structureID
            result = model.exportID
            self.visit = visit
        }
    }

    struct Request: Identifiable {
        let id = UUID()
        let source: Source
        let column: Int

        @MainActor func read(_ model: DataModel, current: () -> Bool) async throws -> DataResultProfile {
            @MainActor func valid() -> Bool { current() && source == Source(model, visit: source.visit) }
            guard valid(), let connection = model.explainConnection(),
                  let generation = await connection.chatActionGeneration,
                  await connection.connectionVersion == Limits.protocolVersion, valid(),
                  connection === model.explainConnection(), let answer = model.console else { throw Failure.changed }
            try Task.checkCancellation()
            let worker = Task.detached { try DataResultProfile(answer, column: column) }
            let profile = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard await connection.chatActionGeneration == generation, connection === model.explainConnection(), valid()
            else { throw Failure.changed }
            return profile
        }
    }
}

struct DataResultProfileBar: View {
    let model: DataModel
    let request: DataResultProfile.Request
    let current: () -> Bool
    let close: () -> Void
    @State private var profile: DataResultProfile?
    @State private var message: String?

    var body: some View {
        HStack(spacing: 8) {
            Button(action: close) { Image(systemName: "xmark.circle") }
                .accessibilityLabel("Close column profile")
                .accessibilityIdentifier("data.profile.close")
            Text("Column \(request.column + 1)").font(DataLook.ui(12, .medium))
            ScrollView(.horizontal) {
                if let profile {
                    facts(profile)
                } else if let message {
                    Text(verbatim: message).foregroundStyle(DataLook.amber)
                } else {
                    Text("Checking loaded rows…")
                }
            }
        }
        .font(DataLook.ui(12)).monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12).padding(.vertical, 6).background(DataLook.wash)
        .privacySensitive()
        .task {
            do {
                let reading = try await request.read(model, current: current)
                if current(), !Task.isCancelled { profile = reading }
            } catch is CancellationError {
                return
            } catch DataResultProfile.Failure.changed {
                close()
            } catch {
                message = "The loaded result is incomplete or too large to profile."
            }
        }
    }

    private func facts(_ facts: DataResultProfile) -> some View {
        let scope = facts.partial ? " · Partial result, total unknown" : ""
        return HStack(spacing: 12) {
            Text("\(facts.loaded) loaded\(scope) · \(facts.nulls) SQL NULL · \(facts.distinct) distinct visible values")
                .accessibilityIdentifier("data.profile.counts")
            Text("\(facts.masked) masked · \(facts.cut) cut · \(facts.missing) missing or invalid")
                .foregroundStyle(DataLook.soft)
            ForEach(facts.frequencies.keys.sorted(by: >), id: \.self) { n in
                let count = facts.frequencies[n] ?? 0
                let label = count == 1 ? "1 value" : "\(count) values"
                Text(verbatim: "\(label) × \(n)")
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background {
                        GeometryReader { box in
                            DataLook.selected.frame(width: box.size.width * CGFloat(n * count) / CGFloat(facts.loaded))
                        }
                    }
                    .accessibilityLabel(n == 1 ? "\(label) appearing once" : "\(label) appearing \(n) times")
            }
        }
    }
}
