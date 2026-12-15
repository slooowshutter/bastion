import BastionKit
import SwiftUI

/// A preorder list keeps both rendering and teardown off the call stack.
struct RedisJSONTree {
    struct Row: Identifiable {
        let id: Int
        let depth: Int
        let name: String?
        let value: String
        var children = 0

        var label: String {
            guard children > 0 else { return value }
            return value == "{" ? "{ \(children.formatted()) \(children == 1 ? "field" : "fields") }"
                : "[ \(children.formatted()) \(children == 1 ? "item" : "items") ]"
        }
    }

    enum Display { case tree, text, unavailable }
    private(set) var display = Display.unavailable
    private(set) var rows: [Row] = []

    init(_ key: BNRedisKey) {
        guard key.kind == "ReJSON-RL", key.unknownFields.data.isEmpty, key.hasTtlMs, key.ttlMs >= -1,
              key.hasValue, !key.cut else {
            self.init(bytes: Data())
            return
        }
        self.init(bytes: key.value)
    }

    init(bytes: Data) {
        guard !bytes.isEmpty, bytes.count <= Limits.dataCellFullMaxBytes else { return }
        var parents: [Int] = []
        var field: String?
        var full = false
        let valid = BNRedisKey.validateJSON(bytes) { token, bytes in
            guard !full else { return }
            switch token {
            case .open, .value:
                guard rows.count < Limits.dataSchemaObjectsMax else {
                    full = true
                    return
                }
                let index = rows.count
                if let parent = parents.last {
                    if rows[parent].value == "[" { field = "[\(rows[parent].children)]" }
                    rows[parent].children += 1
                }
                rows.append(Row(id: index, depth: parents.count, name: field, value: String(decoding: bytes, as: UTF8.self)))
                field = nil
                if token == .open { parents.append(index) }
            case .field: field = String(decoding: bytes, as: UTF8.self)
            case .close: parents.removeLast()
            case .colon, .comma: break
            }
        }
        // Keep validating after the cap. A malformed tail is not a document.
        if !valid || full { rows.removeAll() }
        if valid { display = full ? .text : .tree }
    }

    func visible(expanded: Set<Int>) -> [Row] {
        var hiddenBelow: Int?
        return rows.filter { row in
            if let hiddenBelow, row.depth > hiddenBelow { return false }
            hiddenBelow = row.children > 0 && !expanded.contains(row.id) ? row.depth : nil
            return true
        }
    }
}

struct RedisJSONView: View {
    private let key: BNRedisKey
    private let tree: RedisJSONTree

    init(key: BNRedisKey) {
        self.key = key
        tree = RedisJSONTree(key)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch tree.display {
            case .unavailable:
                Text("JSON document unavailable. Read the key again.")
                    .foregroundStyle(DataLook.amber)
                    .accessibilityIdentifier("data.redis.json.unavailable")
            case .tree, .text:
                Text("Read with JSON.GET")
                    .font(DataLook.ui(12, .medium))
                    .accessibilityIdentifier("data.redis.json.source")
                if tree.display == .text {
                    Text("This tree exceeds \(Limits.dataSchemaObjectsMax.formatted()) rows. Showing the complete document in sections.")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.redis.json.limit")
                    RedisStringInspector(preview: RedisStringPreview(key), prefix: "data.redis.json")
                } else {
                    DataJSONFields(tree: tree, prefix: "data.redis.json")
                }
            }
        }
        .privacySensitive()
    }
}

struct DataJSONFields: View {
    let tree: RedisJSONTree
    let prefix: String
    @State private var expanded: Set<Int> = [0]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if (tree.rows.first?.children ?? 0) > 0 {
                HStack {
                    Button("Open all") { expanded = Set(tree.rows.lazy.filter { $0.children > 0 }.map(\.id)) }
                        .accessibilityIdentifier(prefix + ".open")
                    Button("Fold all") { expanded.removeAll() }
                        .accessibilityIdentifier(prefix + ".fold")
                }
                .buttonStyle(.bordered)
            }
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(tree.visible(expanded: expanded)) { row in
                    line(row)
                }
            }
        }
    }

    private func line(_ row: RedisJSONTree.Row) -> some View {
        let open = expanded.contains(row.id)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            if row.children > 0 {
                Button {
                    if open { expanded.remove(row.id) }
                    else { expanded.insert(row.id) }
                } label: {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "Collapse children" : "Expand children")
                .accessibilityValue("Level \(row.depth + 1)")
                .accessibilityIdentifier(prefix + ".toggle.\(row.id)")
            }
            VStack(alignment: .leading, spacing: 3) {
                if let name = row.name {
                    token(name, id: "field.\(row.id)")
                        .foregroundStyle(DataLook.mute)
                }
                token(row.label, id: "value.\(row.id)")
                    .foregroundStyle(DataLook.text)
            }
        }
        .padding(.leading, min(CGFloat(row.depth) * 12, DataLook.column / 2))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func token(_ value: String, id: String) -> some View {
        let identifier = prefix + "." + id
        if value.utf8.count > Limits.dataCellMaxBytes {
            RedisStringInspector(preview: RedisStringPreview(bytes: Data(value.utf8)), prefix: identifier)
        } else {
            Text(verbatim: RedisStringPreview.escaped(value, key: false))
                .font(DataLook.mono())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
    }
}
