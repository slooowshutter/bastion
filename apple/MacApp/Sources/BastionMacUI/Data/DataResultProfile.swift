import BastionKit
import SwiftUI

/// The server gives one declared type per column, sometimes none. Compare the
/// exact returned text within one column, without inferring a numeric type.
struct DataResultProfile: Sendable {
    enum Failure: Error { case changed, invalid }

    let loaded: Int
    let partial: Bool
    let generation: Int?
    private(set) var canChart = false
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

    static func check(_ result: BNDataResult, column: Int) throws {
        guard eligible(result), result.columns.indices.contains(column),
              try result.serializedData().count <= Limits.dataResultBytes else { throw Failure.invalid }
    }

    // Profiles and charts must omit exactly the same private and incomplete values.
    struct Column {
        enum Reading { case value(BNDataCell), missing, null, cut, masked }
        let index: Int
        let count: Int
        let hidden: Bool
        let type: String

        init(_ result: BNDataResult, at index: Int) {
            self.index = index
            count = result.columns.count
            let field = result.columns[index]
            hidden = DataExport.isPrivate(field) || ToolCallText.sensitive(field.name)
            type = field.type
        }

        func reading(_ row: BNDataRow) -> Reading {
            guard row.cells.indices.contains(index), row.cells.count <= count else { return .missing }
            let cell = row.cells[index]
            if cell.cut { return .cut }
            guard cell.bytes == cell.text.utf8.count, cell.bytes <= Limits.dataCellMaxBytes,
                  !cell.isNull || cell.bytes == 0 else { return .missing }
            if cell.isNull { return .null }
            if hidden || ToolCallText.sensitive(cell.text)
                || cell.text.contains(/(?i)\[(?:hidden|redacted|masked|omitted)\]|•••|\*\*\*/)
                || cell.text.wholeMatch(of: /(?i)\s*(?:hidden|redacted|masked|omitted)\s*/) != nil {
                return .masked
            }
            return .value(cell)
        }
    }

    init(_ result: BNDataResult, column: Int, generation: Int? = nil) throws {
        try Self.check(result, column: column)
        self.generation = generation
        loaded = result.rows.count
        partial = result.more
        let field = Column(result, at: column)
        var counts: [Data: Int] = [:]
        for row in result.rows {
            try Task.checkCancellation()
            switch field.reading(row) {
            case .missing: missing += 1
            case .cut: cut += 1
            case .null: nulls += 1
            case .masked: masked += 1
            case .value(let cell):
                counts[Data(cell.text.utf8), default: 0] += 1
                if !canChart { canChart = field.number(cell) != nil }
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
            try await inspect(model, current: current, expected: nil) { result, generation in
                try DataResultProfile(result, column: column, generation: generation)
            }
        }

        @MainActor func chart(_ model: DataModel, generation: Int, mode: DataResultChart.Mode,
                              current: () -> Bool) async throws -> DataResultChart {
            try await inspect(model, current: current, expected: generation) { result, _ in
                try DataResultChart(result, column: column, mode: mode)
            }
        }

        @MainActor private func inspect<Reading: Sendable>(
            _ model: DataModel, current: () -> Bool, expected: Int?,
            build: @escaping @Sendable (BNDataResult, Int) throws -> Reading
        ) async throws -> Reading {
            @MainActor func valid() -> Bool { current() && source == Source(model, visit: source.visit) }
            guard valid(), let connection = model.explainConnection(),
                  let generation = await connection.chatActionGeneration,
                  expected == nil || expected == generation,
                  await connection.connectionVersion == Limits.protocolVersion, valid(),
                  connection === model.explainConnection(), let answer = model.console else { throw Failure.changed }
            try Task.checkCancellation()
            let worker = Task.detached { try build(answer, generation) }
            let reading = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard await connection.chatActionGeneration == generation, connection === model.explainConnection(), valid()
            else { throw Failure.changed }
            try Task.checkCancellation()
            return reading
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
    @State private var plotting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            if plotting, let generation = profile?.generation {
                DataResultChartView(model: model, request: request, generation: generation,
                                    current: { plotting && current() }, close: close)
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

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: close) { Image(systemName: "xmark.circle") }
                .accessibilityLabel("Close column profile")
                .accessibilityIdentifier("data.profile.close")
            Text("Column \(request.column + 1)").font(DataLook.ui(12, .medium))
            if profile?.canChart == true {
                Button(plotting ? "Hide chart" : "Chart") {
                    if current() { plotting.toggle() }
                }
                .help("Plot the loaded rows locally and check for other numeric columns.")
                .accessibilityIdentifier("data.profile.chart")
            }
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
