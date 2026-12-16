import BastionKit
import SwiftUI

/// Swift strings compare canonically equivalent spellings as equal. Redis keys
/// and their folder boundaries need the exact bytes, including for view updates.
struct RedisKeySeparator: Hashable {
    private let bytes: Data

    init(_ text: String = ":") {
        bytes = Data(text.prefix(Limits.redisSeparatorMax).utf8)
    }

    var text: String { String(decoding: bytes, as: UTF8.self) }

    func first(in key: Data) -> Range<Data.Index>? {
        bytes.isEmpty ? nil : key.range(of: bytes)
    }

    func lastEnd(in key: Data) -> Data.Index? {
        if bytes.count == 1, let byte = bytes.first {
            return key.lastIndex(of: byte).map { key.index(after: $0) }
        }
        // A backwards search would split "a:::b" at the second colon for "::".
        var end: Data.Index?
        var rest = key
        while let match = first(in: rest) {
            end = match.upperBound
            rest = rest[match.upperBound...]
        }
        return end
    }

    func isFolder(_ prefix: Data) -> Bool {
        !prefix.isEmpty && lastEnd(in: prefix) == prefix.endIndex
    }

    func folderLabel(_ folder: Data, under parent: Data) -> String {
        RedisKeyDetail.label(Data(folder.dropFirst(parent.count).dropLast(bytes.count)))
    }

    func components(of key: Data) -> [Data] {
        var parts: [Data] = []
        var rest = key
        while let match = first(in: rest) {
            parts.append(rest[..<match.lowerBound])
            rest = rest[match.upperBound...]
        }
        parts.append(rest)
        return parts
    }

    // The browser retains each raw key once, in first-seen order across pages.
    func sample(_ keys: [Data]) -> (matches: Int, count: Int, example: Data?) {
        let loaded = keys.prefix(Limits.dataQueryRowsMax)
        var matches = 0
        var example: Data?
        for key in loaded where first(in: key) != nil {
            if example == nil { example = key }
            matches += 1
        }
        return (matches, loaded.count, example ?? loaded.first)
    }

    @MainActor func example(_ key: Data) -> AttributedString {
        if key.isEmpty { return AttributedString(RedisKeyDetail.label(key)) }
        // An oversized key can still match. Keep its first split in the preview.
        let match = first(in: key)
        let start = min(match?.lowerBound ?? key.startIndex,
                        max(key.startIndex, (match?.upperBound ?? key.startIndex) - Limits.dataCellMaxBytes))
        let end = min(key.endIndex, start + Limits.dataCellMaxBytes)
        var label = AttributedString(start > key.startIndex ? "…" : "")
        var mark = AttributedString(RedisKeyDetail.label(bytes.prefix(Limits.dataCellMaxBytes)))
        mark.foregroundColor = DataLook.amber
        mark.underlineStyle = .single
        if let match, match.upperBound > end {
            // Even a single user-perceived character can span many scalars.
            label += mark
        } else {
            for (index, part) in components(of: key[start..<end]).enumerated() {
                if index != 0 { label += mark }
                if !part.isEmpty { label += AttributedString(RedisKeyDetail.label(part)) }
            }
        }
        if end < key.endIndex { label += AttributedString("…") }
        return label
    }
}

struct RedisKeySeparatorField: View {
    @ObservedObject var model: RedisBrowserModel
    let revision: UUID

    var selection: Binding<String> {
        Binding(get: { model.separator.text }, set: { model.setSeparator($0, revision: revision) })
    }

    var body: some View {
        let sample = model.separator.sample(model.keys)
        HStack(spacing: 8) {
            Text("Split keys on").fixedSize()
            TextField("Split keys on", text: selection, prompt: Text("Flat"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: DataLook.column / 2)
                .font(DataLook.mono())
                .accessibilityLabel("Split keys on")
                .accessibilityIdentifier("data.redis.separator")
                .help("Use up to \(Limits.redisSeparatorMax) characters. Leave empty for a flat list.")
            if let key = sample.example {
                VStack(alignment: .leading, spacing: 2) {
                    let count = sample.count.formatted()
                    let scope = sample.count < model.keys.count ? "first \(count) loaded" : "\(count) loaded"
                    Text(verbatim: "\(sample.matches.formatted()) of \(scope) split")
                        .foregroundStyle(DataLook.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.redis.separator.count")
                    let example = Text(model.separator.example(key))
                    example.font(DataLook.mono()).lineLimit(1).truncationMode(.middle)
                        .help(example)
                        .accessibilityIdentifier("data.redis.separator.example")
                }
            }
        }
    }
}
