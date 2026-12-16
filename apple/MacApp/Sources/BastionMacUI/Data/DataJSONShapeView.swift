import SwiftUI

struct DataJSONShapeView: View {
    @ObservedObject var model: DataModel
    let source: DataJSONShape.Source
    @State private var request: Request?
    @State private var report: DataJSONShape.Report?
    @State private var message: String?
    @State private var selection: Match?
    @State private var visit = Visit(group: 0)

    private struct Visit: Equatable {
        let id = UUID()
        let group: Int
    }

    private struct Request: Equatable {
        enum Action: Equatable { case analyze, open(Int), inspect(Int) }
        let id = UUID()
        let action: Action
    }

    private struct Match: Equatable {
        let index: Int
        let kind: DataJSONShape.Kind
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let report, report.source == source, source == model.documentSource {
                Button("Close analysis", action: close)
                    .accessibilityIdentifier("data.shape.close")
                results(report, at: visit)
            } else if request != nil {
                ProgressView("Analyzing loaded documents…").controlSize(.small)
                Button("Cancel", action: close)
            } else {
                Button("Analyze loaded documents") {
                    guard source == model.documentSource, request == nil, report == nil else { return }
                    message = nil
                    request = Request(action: .analyze)
                }
                .accessibilityIdentifier("data.shape.analyze")
                .help("Compare fields in this column without reading more rows")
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
        visit = Visit(group: 0)
    }

    private func perform(_ pending: Request) async {
        guard pending == request else { return }
        do {
            switch pending.action {
            case .inspect(let target):
                guard let report else { throw DataJSONShape.Failure.changed }
                try await model.inspectDocument(target, in: report)
            case .open(let group):
                guard let report, try await report.current(model) else { throw DataJSONShape.Failure.changed }
                guard pending == request, !Task.isCancelled else { return }
                selection = nil
                visit = Visit(group: group)
            case .analyze:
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

    private func current(_ owner: DataJSONShape.Report, at level: Visit) -> Bool {
        report?.id == owner.id && visit == level && source == model.documentSource && request == nil
    }

    @ViewBuilder private func results(_ report: DataJSONShape.Report, at level: Visit) -> some View {
        let sample = report.shape
        let group = sample.groups[level.group]
        let count = group.documents.count
        if let parent = group.parent {
            Button("Back", systemImage: "chevron.left") {
                guard current(report, at: level) else { return }
                request = Request(action: .open(parent))
            }
            .disabled(request != nil)
            .accessibilityIdentifier("data.shape.back")
            Text(verbatim: sample.path(to: level.group)).font(DataLook.mono())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("data.shape.path")
            Text(verbatim: "\(count) loaded \(count == 1 ? "document" : "documents") with this object")
                .accessibilityIdentifier("data.shape.scope")
            if group.fields.isEmpty { Text("No fields in this object").foregroundStyle(DataLook.mute) }
        } else {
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
        }
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(group.fields.indices, id: \.self) { i in
                let field = group.fields[i]
                let name = "\"" + RedisStringPreview.escaped(field.name, key: true) + "\""
                Divider()
                Text(verbatim: name)
                    .font(DataLook.mono())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.shape.field.\(i)")
                if field.mixed {
                    Text("Mixed types").foregroundStyle(DataLook.amber)
                        .accessibilityIdentifier("data.shape.mixed.\(i)")
                }
                if let child = field.children {
                    Button("Open fields", systemImage: "chevron.right") {
                        guard current(report, at: level) else { return }
                        request = Request(action: .open(child))
                    }
                    .accessibilityLabel(Text(verbatim: "Open fields of " + name))
                    .accessibilityIdentifier("data.shape.open.\(i)")
                }
                ForEach(DataJSONShape.Kind.allCases, id: \.self) { kind in
                    let matches = field.matches(kind, in: group.documents)
                    if !matches.isEmpty {
                        matchButtons(report, at: level, Match(index: i, kind: kind), rows: matches)
                    }
                }
            }
        }
        .id(level.id)
        .disabled(request != nil)
    }

    @ViewBuilder private func matchButtons(_ owner: DataJSONShape.Report, at level: Visit, _ match: Match, rows: IndexSet) -> some View {
        let prefix = "data.shape.\(match.index).\(match.kind)"
        let count = owner.shape.groups[level.group].documents.count
        Button {
            guard current(owner, at: level) else { return }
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
                    DataLook.selected.frame(width: box.size.width * CGFloat(rows.count) / CGFloat(count))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(prefix)
        .accessibilityHint("Show or hide matching rows")
        if selection == match {
            ForEach(Array(rows), id: \.self) { row in
                Button("Inspect row \(row + 1)") {
                    guard current(owner, at: level), selection == match else { return }
                    request = Request(action: .inspect(row))
                }
                .accessibilityIdentifier(prefix + ".row.\(row)")
            }
        }
    }
}
