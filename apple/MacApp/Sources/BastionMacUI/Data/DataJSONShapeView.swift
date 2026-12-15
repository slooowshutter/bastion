import SwiftUI

struct DataJSONShapeView: View {
    @ObservedObject var model: DataModel
    let source: DataJSONShape.Source
    @State private var request: Request?
    @State private var report: DataJSONShape.Report?
    @State private var message: String?
    @State private var selection: Match?

    private struct Request: Equatable {
        let id = UUID()
        let row: Int?
    }

    private struct Match: Equatable {
        let index: Int
        let kind: DataJSONShape.Kind
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let report, report.source == source {
                Button("Close analysis", action: close)
                    .accessibilityIdentifier("data.shape.close")
                results(report)
            } else if request != nil {
                ProgressView("Analyzing loaded documents…").controlSize(.small)
                Button("Cancel", action: close)
            } else {
                Button("Analyze loaded documents") {
                    guard source == model.documentSource, request == nil, report == nil else { return }
                    message = nil
                    request = Request(row: nil)
                }
                .accessibilityIdentifier("data.shape.analyze")
                .help("Compare top-level fields in this column without reading more rows")
            }
            if let message {
                Text(verbatim: message).foregroundStyle(DataLook.amber)
                    .accessibilityIdentifier("data.shape.message")
            }
        }
        .buttonStyle(.bordered)
        .privacySensitive()
        .task(id: request) { [request] in
            guard let request else { return }
            await perform(request)
        }
        .onChange(of: source) { close() }
        .onDisappear(perform: close)
    }

    private func close() {
        request = nil
        report = nil
        message = nil
        selection = nil
    }

    private func perform(_ pending: Request) async {
        guard pending == request else { return }
        do {
            if let target = pending.row {
                guard let report else { throw DataJSONShape.Failure.changed }
                try await model.inspectDocument(target, in: report)
            } else {
                let ready = try await DataJSONShape.Report(model: model, source: source)
                guard !Task.isCancelled, pending == request, source == model.documentSource else { return }
                report = ready
            }
            request = nil
        } catch {
            guard !Task.isCancelled, pending == request else { return }
            close()
            message = (error as? DataJSONShape.Failure ?? .changed).rawValue
        }
    }

    @ViewBuilder private func results(_ report: DataJSONShape.Report) -> some View {
        let sample = report.shape
        let count = sample.documents.count
        let scope = source.filtered ? "loaded, filtered rows" : "loaded rows"
        Text(verbatim: "\(count) documents in \(sample.total) \(scope)" + (source.more ? " · More available" : ""))
            .accessibilityIdentifier("data.shape.summary")
        Text("\(sample.fields.count) top-level fields").foregroundStyle(DataLook.mute)
        ForEach(DataJSONShape.Omission.allCases, id: \.self) { reason in
            if let excluded = sample.omitted[reason] {
                Text(verbatim: "\(reason.rawValue) · \(excluded) excluded")
                    .foregroundStyle(DataLook.mute)
            }
        }
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(sample.fields.indices, id: \.self) { i in
                let field = sample.fields[i]
                Divider()
                Text(verbatim: "\"" + RedisStringPreview.escaped(field.name, key: true) + "\"")
                    .font(DataLook.mono())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.shape.field.\(i)")
                if field.mixed {
                    Text("Mixed types").foregroundStyle(DataLook.amber)
                        .accessibilityIdentifier("data.shape.mixed.\(i)")
                }
                ForEach(DataJSONShape.Kind.allCases, id: \.self) { kind in
                    let matches = field.matches(kind, in: sample.documents)
                    if !matches.isEmpty {
                        matchButtons(report, Match(index: i, kind: kind), rows: matches)
                    }
                }
            }
        }
        .disabled(request != nil)
    }

    @ViewBuilder private func matchButtons(_ owner: DataJSONShape.Report, _ match: Match, rows: IndexSet) -> some View {
        let prefix = "data.shape.\(match.index).\(match.kind)"
        Button {
            guard report?.id == owner.id, source == model.documentSource, request == nil else { return }
            selection = selection == match ? nil : match
        } label: {
            HStack {
                Text(verbatim: match.kind.rawValue)
                Spacer()
                Text(verbatim: rows.count.formatted()).monospacedDigit()
                Image(systemName: selection == match ? "chevron.up" : "chevron.down")
            }
            .padding(6).contentShape(Rectangle())
            .background {
                GeometryReader { box in
                    DataLook.selected.frame(width: box.size.width * CGFloat(rows.count) / CGFloat(owner.shape.documents.count))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(prefix)
        .accessibilityHint("Show or hide matching rows")
        if selection == match {
            ForEach(Array(rows), id: \.self) { row in
                Button("Inspect row \(row + 1)") {
                    guard report?.id == owner.id, selection == match, source == model.documentSource, request == nil else { return }
                    request = Request(row: row)
                }
                .accessibilityIdentifier(prefix + ".row.\(row)")
            }
        }
    }
}
