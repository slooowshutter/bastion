import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.ChatsSheet

extension DiffHunk {
    var phoneHeading: String? {
        if let end = header.range(of: " @@") {
            let place = header[end.upperBound...].trimmingCharacters(in: .whitespaces)
            if !place.isEmpty { return place }
        }
        if newCount > 0, newStart > 0 { return "From line \(newStart)" }
        if oldCount > 0, oldStart > 0 { return "From line \(oldStart)" }
        return nil
    }
}

struct PhoneDiffLines: View {
    let changes: PhoneFileChanges
    let path: String
    let width: CGFloat
    @State private var trailing = false

    var body: some View {
        let language = CodeLanguage.of(path: path)
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(changes.rows.indices, id: \.self) { position in
                    switch changes.rows[position] {
                    case .heading(let index):
                        heading(changes.hunks[index], index: index)
                    case .line(let index, let offset):
                        line(changes.hunks[index].lines[offset], language: language)
                            .accessibilityIdentifier("changes.line.\(index).\(offset)")
                    }
                }
            }
            .phoneFont(S.branchSize, mono: true, lineHeight: S.icon)
            .onGeometryChange(for: Bool.self) { proxy in
                guard let visible = proxy.bounds(of: .scrollView) else { return false }
                return proxy.size.width > visible.maxX
            } action: { trailing = $0 }
        }
        .defaultScrollAnchor(.topLeading)
        .overlay(alignment: .trailing) {
            if trailing {
                LinearGradient(colors: [.clear, C.bg], startPoint: .leading, endPoint: .trailing)
                    .frame(width: PhoneTheme.Metric.side)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityIdentifier("changes.diff")
    }

    private func heading(_ hunk: DiffHunk, index: Int) -> some View {
        VStack(alignment: .leading) {
            if let title = hunk.phoneHeading {
                Text(verbatim: title).foregroundStyle(C.text).fontWeight(.semibold)
            }
            Text(verbatim: hunk.header).foregroundStyle(C.soft)
        }
        .padding(S.gap)
        .fixedSize()
        .frame(minWidth: width, maxWidth: .infinity, alignment: .leading)
        .background(C.sunk)
        .padding(.top, index == 0 ? 0 : S.icon)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("changes.hunk.\(index)")
    }

    private func line(_ value: DiffLine, language: CodeLanguage?) -> some View {
        let (prefix, color): (String, Color) = switch value.kind {
        case .added: ("+", C.add)
        case .removed: ("−", C.del)
        case .note: ("\\", C.soft)
        case .context: (" ", C.soft)
        }
        let numbers = [value.oldLine.map { "Old line \($0)" }, value.newLine.map { "New line \($0)" }]
            .compactMap { $0 }
        let spoken = (numbers + [value.kind.rawValue, value.text]).joined(separator: ", ")
        return HStack(spacing: S.gap) {
            number(value.oldLine)
            number(value.newLine)
            Text(verbatim: prefix).foregroundStyle(color)
            Text(Self.styled(value.text, language: value.kind == .note ? nil : language))
                .foregroundStyle(C.body)
        }
        .padding(.horizontal, S.gap)
        .fixedSize()
        .frame(minWidth: width, maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(value.kind == .added || value.kind == .removed ? 0.12 : 0))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }

    private func number(_ number: Int?) -> some View {
        let text = number.map(String.init) ?? ""
        return Text(verbatim: String(repeating: " ", count: max(0, changes.columns - text.count)) + text)
            .foregroundStyle(C.soft)
    }

    /// SyntaxRules gives UTF-16 offsets. Slice plain text at those same
    /// offsets, even when a line includes emoji or combining marks.
    static func styled(_ text: String, language: CodeLanguage?) -> AttributedString {
        let spans = SyntaxRules.spans(text, language: language)
        guard !spans.isEmpty else { return AttributedString(text) }
        let source = text as NSString
        var result = AttributedString()
        var offset = 0
        for span in spans {
            if offset < span.start {
                result.append(AttributedString(source.substring(with: NSRange(location: offset, length: span.start - offset))))
            }
            var token = AttributedString(source.substring(with: NSRange(location: span.start, length: span.length)))
            token.foregroundColor = switch span.color {
            case .comment: C.soft
            case .keyword: C.merged
            case .string: C.add
            case .number: C.blue
            }
            result.append(token)
            offset = span.start + span.length
        }
        if offset < source.length { result.append(AttributedString(source.substring(from: offset))) }
        return result
    }
}
