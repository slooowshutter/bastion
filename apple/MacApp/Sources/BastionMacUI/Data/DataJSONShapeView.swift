import SwiftUI

struct DataJSONShapeView: View {
    @ObservedObject var model: DataModel
    let source: DataJSONShape.Source
    @State private var request: Request?
    @State private var report: DataJSONShape.Report?
    @State private var message: String?
    @State private var selection = Set<Match>()
    @State private var showsFindings = false
    @State private var visit = Visit(group: 0)
    @State private var folds = Set<DataJSONShape.Fold>()

    private struct Visit: Equatable {
        enum Display: String { case fields, grid, cards }
        let id = UUID()
        let group: Int
        var finding: DataJSONShape.Finding?
        var display = Display.fields
    }

    private struct Request: Equatable {
        enum Action: Equatable { case analyze, open(Visit), inspect(Int), fold(DataJSONShape.Fold) }
        let id = UUID()
        let action: Action
    }

    private struct Match: Hashable {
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
        selection = []
        folds = []
        showsFindings = false
        visit = Visit(group: 0)
    }

    private func perform(_ pending: Request) async {
        guard pending == request else { return }
        do {
            switch pending.action {
            case .inspect(let target):
                guard let report else { throw DataJSONShape.Failure.changed }
                try await model.inspectDocument(target, in: report)
            case .fold(let fold):
                guard let report, try await report.current(model) else { throw DataJSONShape.Failure.changed }
                guard pending == request, !Task.isCancelled else { return }
                if !folds.insert(fold).inserted { folds.remove(fold) }
            case .open(let next):
                guard let report, try await report.current(model) else { throw DataJSONShape.Failure.changed }
                guard pending == request, !Task.isCancelled else { return }
                selection = []
                folds = []
                if let finding = next.finding {
                    selection = Set(finding.kinds.map { Match(index: finding.index, kind: $0) })
                }
                visit = next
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
        if let finding = level.finding {
            Button("Back to findings", systemImage: "chevron.left") {
                guard current(report, at: level) else { return }
                request = Request(action: .open(Visit(group: 0)))
            }
            .disabled(request != nil)
            .accessibilityIdentifier("data.shape.finding.back")
            Text(verbatim: finding.path(in: sample)).font(DataLook.mono())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("data.shape.path")
            Text(verbatim: "\(finding.category.rawValue) · \(finding.count) of \(count) loaded objects")
                .accessibilityIdentifier("data.shape.scope")
        } else if let parent = group.parent {
            Button("Back", systemImage: "chevron.left") {
                guard current(report, at: level) else { return }
                request = Request(action: .open(Visit(group: parent)))
            }
            .disabled(request != nil)
            .accessibilityIdentifier("data.shape.back")
            Text(verbatim: sample.path(to: level.group)).font(DataLook.mono())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("data.shape.path")
            Text(verbatim: "\(count) loaded \(count == 1 ? "document" : "documents") with this object")
                .accessibilityIdentifier("data.shape.scope")
            if group.fields.isEmpty { Text("No fields in this object").foregroundStyle(DataLook.mute) }
        }
        if level.finding == nil, group.parent == nil || level.display != .fields {
            let scope = source.filtered ? "loaded, filtered rows" : "loaded rows"
            Text(verbatim: "\(sample.documents.count) documents in \(sample.total) \(scope)" + (source.more ? " · More available" : ""))
                .accessibilityIdentifier("data.shape.summary")
            Text("\(sample.fields.count) top-level fields").foregroundStyle(DataLook.mute)
            ForEach(DataJSONShape.Omission.allCases, id: \.self) { reason in
                if let excluded = sample.omitted[reason] {
                    Text(verbatim: "\(reason.rawValue) · \(excluded) excluded")
                        .foregroundStyle(DataLook.mute)
                }
            }
            if level.display == .fields {
                DataJSONFindings(sample: sample, expanded: $showsFindings) { finding in
                    guard showsFindings, current(report, at: level) else { return }
                    request = Request(action: .open(Visit(group: finding.group, finding: finding)))
                }
                .disabled(request != nil)
            }
        }
        if level.finding == nil, count > 0 {
            let shape = DataShapeAttachment(report: report, group: level.group) { id, group in
                self.report?.id == id && visit == level && level.group == group && request == nil
            }
            DataAgentBar(model: model, result: nil, shape: shape)
                .id(level.id)
                .disabled(request != nil)
            HStack {
                if !group.fields.isEmpty {
                    mode(.grid, "Show type grid", "tablecells", report, at: level)
                }
                mode(.cards, "Cards", "rectangle.stack", report, at: level)
            }
            .controlSize(.small)
            .disabled(request != nil)
        }
        switch level.display {
        case .grid:
            DataJSONGrid(group: group, selected: report.source.grid.row) {
                current(report, at: level)
            } inspect: { row in
                guard current(report, at: level), group.documents.contains(row) else { return }
                request = Request(action: .inspect(row))
            }
            .id(level.id)
            .disabled(request != nil)
        case .cards:
            let open = folds
            DataJSONCards(sample: sample, group: level.group, selected: report.source.grid.row, folds: open) { fold in
                guard current(report, at: level), open == folds else { return }
                request = Request(action: .fold(fold))
            } inspect: { row in
                guard current(report, at: level), group.documents.contains(row) else { return }
                request = Request(action: .inspect(row))
            }
            .id(level.id)
            .disabled(request != nil)
        case .fields:
            fields(report, at: level)
        }
    }

    private func mode(_ display: Visit.Display, _ title: String, _ icon: String,
                      _ report: DataJSONShape.Report, at level: Visit) -> some View {
        let back = display == level.display
        return Button(back ? "Back to fields" : title, systemImage: back ? "list.bullet" : icon) {
            guard current(report, at: level) else { return }
            request = Request(action: .open(Visit(group: level.group, display: back ? .fields : display)))
        }
        .accessibilityIdentifier("data.shape.\(display.rawValue).toggle")
    }

    private func fields(_ report: DataJSONShape.Report, at level: Visit) -> some View {
        let group = report.shape.groups[level.group]
        let count = group.documents.count
        let indices = level.finding.map { $0.index..<($0.index + 1) } ?? group.fields.indices
        return LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(indices, id: \.self) { i in
                let field = group.fields[i]
                let name = field.quotedName
                Divider()
                if level.finding == nil {
                    Text(verbatim: name)
                        .font(DataLook.mono())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.shape.field.\(i)")
                }
                if field.mixed && level.finding == nil {
                    Text("Mixed types").foregroundStyle(DataLook.amber)
                        .accessibilityIdentifier("data.shape.mixed.\(i)")
                }
                if let child = field.children, level.finding == nil {
                    Button("Open fields", systemImage: "chevron.right") {
                        guard current(report, at: level) else { return }
                        request = Request(action: .open(Visit(group: child)))
                    }
                    .accessibilityLabel(Text(verbatim: "Open fields of " + name))
                    .accessibilityIdentifier("data.shape.open.\(i)")
                }
                ForEach(level.finding?.kinds ?? DataJSONShape.Kind.allCases, id: \.self) { kind in
                    let matches = field.matches(kind, in: group.documents)
                    if !matches.isEmpty {
                        matchButtons(report, at: level, Match(index: i, kind: kind), rows: matches)
                    }
                }
                if level.finding == nil, !field.frequencies.isEmpty {
                    DataJSONValueGroups(field: field, index: i, objectCount: count) {
                        current(report, at: level)
                    } inspect: { row in
                        guard current(report, at: level), group.documents.contains(row) else { return }
                        request = Request(action: .inspect(row))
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
            if level.finding == nil { selection = selection.contains(match) ? [] : [match] }
            else if !selection.insert(match).inserted { selection.remove(match) }
        } label: {
            HStack {
                Text(verbatim: match.kind.rawValue)
                Spacer()
                Text(verbatim: rows.count.formatted()).monospacedDigit()
                Image(systemName: selection.contains(match) ? "chevron.up" : "chevron.down")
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
        if selection.contains(match) {
            ForEach(Array(rows), id: \.self) { row in
                Button("Inspect row \(row + 1)") {
                    guard current(owner, at: level), selection.contains(match) else { return }
                    request = Request(action: .inspect(row))
                }
                .accessibilityIdentifier(prefix + ".row.\(row)")
            }
        }
    }
}
