import SwiftUI

extension DataJSONShape {
    enum CardLine: Hashable {
        case field(group: Int, column: Int, kind: Kind)
        case empty(group: Int)
        case absent(group: Int, count: Int)
    }

    struct Fold: Hashable {
        let row: Int
        let line: CardLine
    }

    /// Flatten only the open branches. A valid cell can nest too deeply for recursive views.
    func cardLines(row: Int, group: Int, folds: Set<Fold>) -> [CardLine] {
        guard groups.indices.contains(group), groups[group].documents.contains(row) else { return [] }
        var pending = [CardLine]()
        func push(_ index: Int) {
            let object = groups[index]
            var plain = [CardLine](), objects = [CardLine](), missing = [CardLine]()
            for column in object.fields.indices {
                guard let kind = object.kind(row: row, column: column) else { continue }
                let line = CardLine.field(group: index, column: column, kind: kind)
                switch kind {
                case .object: objects.append(line)
                case .missing: missing.append(line)
                default: plain.append(line)
                }
            }
            // A sparse sample may have thousands of fields from other documents.
            if !missing.isEmpty {
                let absent = CardLine.absent(group: index, count: missing.count)
                if folds.contains(Fold(row: row, line: absent)) { pending += missing.reversed() }
                pending.append(absent)
            }
            if plain.isEmpty && objects.isEmpty { pending.append(.empty(group: index)) }
            pending += objects.reversed()
            pending += plain.reversed()
        }
        push(group)
        var lines = [CardLine]()
        while let line = pending.popLast() {
            lines.append(line)
            if case .field(let parent, let column, .object) = line, folds.contains(Fold(row: row, line: line)),
               let child = groups[parent].fields[column].children, groups[child].documents.contains(row) {
                push(child)
            }
        }
        return lines
    }
}

struct DataJSONCards: View {
    let sample: DataJSONShape
    let group: Int
    let selected: Int?
    let folds: Set<DataJSONShape.Fold>
    let toggle: (DataJSONShape.Fold) -> Void
    let inspect: (Int) -> Void

    var body: some View {
        Text("Loaded SQL rows only. Inspect a row to see its values.")
            .foregroundStyle(DataLook.soft)
            .fixedSize(horizontal: false, vertical: true)
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(Array(sample.groups[group].documents), id: \.self) { row in
                card(row)
            }
        }
    }

    private func card(_ row: Int) -> some View {
        let prefix = "data.shape.cards.\(row)"
        return LazyVStack(alignment: .leading, spacing: 6) {
            Button("Inspect row \(row + 1)") { inspect(row) }
                .controlSize(.small)
                .accessibilityAddTraits(selected == row ? .isSelected : [])
                .accessibilityLabel("Inspect document in row \(row + 1)")
                .accessibilityIdentifier(prefix + ".inspect")
            ForEach(sample.cardLines(row: row, group: group, folds: folds), id: \.self) { line in
                entry(.init(row: row, line: line), prefix: prefix)
            }
        }
        .padding(8)
        .background(selected == row ? DataLook.selected : DataLook.wash, in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder private func entry(_ fold: DataJSONShape.Fold, prefix: String) -> some View {
        switch fold.line {
        case .empty(let owner):
            Text(owner == group ? "Empty document" : "Empty object")
                .foregroundStyle(DataLook.mute)
                .accessibilityIdentifier("\(prefix).\(owner).empty")
        case .absent(let owner, let count):
            let title = count == 1 ? "1 missing field" : "\(count) missing fields"
            disclosure(fold, label: title + " in " + sample.path(to: owner)) {
                Text(verbatim: title).foregroundStyle(DataLook.soft)
            }
            .accessibilityIdentifier("\(prefix).\(owner).missing")
        case .field(let owner, let column, let kind):
            let field = sample.groups[owner].fields[column]
            let path = owner == group ? field.quotedName : sample.path(to: owner) + "[" + field.quotedName + "]"
            let label = "Row \(fold.row + 1), \(path), \(kind.rawValue)" + (field.mixed ? ", mixed types in sample" : "")
            let id = "\(prefix).\(owner).\(column)"
            if kind == .object {
                disclosure(fold, label: label) { detail(path, kind, mixed: field.mixed) }
                    .accessibilityIdentifier(id)
            } else {
                detail(path, kind, mixed: field.mixed)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: label))
                    .accessibilityIdentifier(id)
            }
        }
    }

    private func detail(_ path: String, _ kind: DataJSONShape.Kind, mixed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: path).font(DataLook.mono()).lineLimit(1).truncationMode(.middle)
                .help(Text(verbatim: path))
            Spacer(minLength: 0)
            if mixed {
                Image(systemName: "circle.lefthalf.filled")
                    .foregroundStyle(DataLook.amber)
                    .help("Mixed types in this sample")
            }
            Text(verbatim: kind.rawValue)
                .foregroundStyle(kind == .missing ? DataLook.mute : DataLook.soft)
                .fixedSize()
        }
    }

    static func moves(_ key: KeyEquivalent, modifiers: EventModifiers, expanded: Bool) -> Bool {
        modifiers.isEmpty && key == (expanded ? .leftArrow : .rightArrow)
    }

    private func disclosure<Content: View>(_ fold: DataJSONShape.Fold, label: String, @ViewBuilder content: () -> Content) -> some View {
        let expanded = folds.contains(fold)
        return Button { toggle(fold) } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                content()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityHint("Right arrow expands. Left arrow collapses.")
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: .down) { key in
            guard Self.moves(key.key, modifiers: key.modifiers, expanded: expanded) else { return .ignored }
            toggle(fold)
            return .handled
        }
    }
}
