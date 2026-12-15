import BastionKit
import SwiftUI

struct DataJSONCell: View {
    private let preview: RedisStringPreview?
    private let tree: RedisJSONTree
    private let prefix = "data.cell.json"
    @State private var fields = false

    init(cell: BNDataCell) {
        guard !cell.isNull, !cell.cut, cell.bytes == cell.text.utf8.count, cell.bytes <= Limits.dataCellFullMaxBytes else {
            preview = nil
            tree = RedisJSONTree(bytes: Data())
            return
        }
        let bytes = Data(cell.text.utf8)
        preview = RedisStringPreview(bytes: bytes)
        tree = RedisJSONTree(bytes: bytes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let preview {
                switch tree.display {
                case .unavailable:
                    // SQLite accepts ordinary text in a column declared JSON.
                    Text("This value isn’t valid JSON. Showing the original text.")
                        .foregroundStyle(DataLook.amber)
                        .accessibilityIdentifier(prefix + ".invalid")
                    RedisStringInspector(preview: preview, prefix: prefix)
                case .text:
                    Text("This tree exceeds \(Limits.dataSchemaObjectsMax.formatted()) rows. Showing the original text in sections.")
                        .foregroundStyle(DataLook.mute)
                        .accessibilityIdentifier(prefix + ".limit")
                    RedisStringInspector(preview: preview, prefix: prefix)
                case .tree:
                    HStack(spacing: 0) {
                        DataSegment(title: "Fields", selected: fields) { fields = true }
                            .accessibilityIdentifier(prefix + ".fields")
                        DataSegment(title: "JSON", selected: !fields) { fields = false }
                            .accessibilityIdentifier(prefix + ".document")
                    }
                    .buttonStyle(.plain)
                    if fields {
                        DataJSONFields(tree: tree, prefix: prefix)
                    } else {
                        RedisStringInspector(preview: preview, detectJSON: true, prefix: prefix)
                    }
                }
            } else {
                Text("The complete JSON value is unavailable.")
                    .foregroundStyle(DataLook.mute)
                    .accessibilityIdentifier(prefix + ".unavailable")
            }
        }
        .textSelection(.enabled)
        .privacySensitive()
    }
}
