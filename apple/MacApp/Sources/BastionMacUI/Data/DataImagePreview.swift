import BastionKit
import ImageIO
import SwiftUI

struct DataImage: Sendable {
    let picture: DashboardXPicture
    let format: String
    let base64: Bool

    enum Source: Sendable, Equatable {
        case redis(BNRedisKey)
        case cell(BNDataCell, BNDataResultColumn, expanded: Bool = false)

        // A prefix can offer the button but never authorizes decoding.
        var candidate: Bool {
            switch self {
            case .redis(let key):
                return !key.cut && (key.value.starts(with: DataImage.png) || key.value.starts(with: DataImage.jpeg) || encoded(key.value))
            case .cell(let cell, _, _):
                return !cell.cut && !cell.isNull && encoded(cell.text.utf8)
            }
        }

        private func encoded(_ bytes: some Collection<UInt8>) -> Bool {
            bytes.starts(with: "iVBORw0KGgo".utf8) || bytes.starts(with: "/9j/".utf8)
                || bytes.starts(with: "data:image/".utf8)
        }

        var completeCell: Bool {
            guard case .cell(let cell, let column, let expanded) = self else { return false }
            let limit = expanded ? Limits.dataCellFullMaxBytes : Limits.dataCellMaxBytes
            return !cell.isNull && !cell.cut && cell.bytes <= limit && cell.bytes == cell.text.utf8.count
                && !column.name.isEmpty && !DataExport.isPrivate(column) && !ToolCallText.sensitive(column.name)
        }

        func decode() -> DataImage? {
            switch self {
            case .redis(let key):
                guard key.kind == "string", key.hasValue, !key.cut, !key.hasStringBytes,
                      key.hasTtlMs, key.ttlMs >= -1,
                      RedisKeyDetail.copyableName(key.request.key) != nil else { return nil }
                return DataImage.decode(key.value)
            case .cell(let cell, _, _):
                guard completeCell else { return nil }
                return DataImage.decode(Data(cell.text.utf8))
            }
        }
    }

    private static let png: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    private static let jpeg: [UInt8] = [255, 216, 255]

    /// ImageIO can recover a partial frame. Require a complete container first.
    private static func decode(_ original: Data) -> DataImage? {
        guard !original.isEmpty, original.count <= Limits.dataCellFullMaxBytes else { return nil }
        var bytes = original
        var declared: String?
        let base64 = !bytes.starts(with: png) && !bytes.starts(with: jpeg)
        if base64 {
            for type in ["png", "jpeg"] {
                let header = "data:image/\(type);base64,".utf8
                if bytes.starts(with: header) {
                    declared = type
                    bytes = bytes.dropFirst(header.count)
                    break
                }
            }
            guard let raw = Data(base64Encoded: bytes), raw.base64EncodedData() == bytes else { return nil }
            bytes = raw
        }
        let type: String
        if bytes.starts(with: png), bytes.suffix(12).elementsEqual([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]) {
            type = "png"
        } else if bytes.starts(with: jpeg), bytes.suffix(2).elementsEqual([255, 217]) {
            type = "jpeg"
        } else { return nil }

        guard declared == nil || declared == type, !Task.isCancelled,
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetType(source) as String? == "public." + type,
              CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int,
              (1...Limits.ideaPhotoMaxEdge).contains(width), (1...Limits.ideaPhotoMaxEdge).contains(height),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete, !Task.isCancelled,
              let picture = DashboardXPicture.decode(bytes, edge: Limits.ideaPhotoMaxEdge) else { return nil }
        return DataImage(picture: picture, format: type.uppercased(), base64: base64)
    }
}

/// Only the selected value gets this control. The original source stays readable.
struct DataImageButton: View {
    let source: DataImage.Source
    var presentation: Binding<Bool>?
    @State private var requested: DataImage.Source?

    var body: some View {
        if source.candidate {
            let open = presentation ?? Binding(get: { requested == source }, set: { requested = $0 ? source : nil })
            if open.wrappedValue {
                DataImagePreview(source: source, close: { open.wrappedValue = false }, current: presentation)
                    .onDisappear { requested = nil }
            } else {
                Button("View as Image", systemImage: "photo") { open.wrappedValue = true }
                    .accessibilityIdentifier("data.image.open")
            }
        }
    }
}

struct DataImagePreview: View {
    let source: DataImage.Source
    let close: () -> Void
    var current: Binding<Bool>?
    @State private var loaded: DataImage?
    @State private var failed = false
    @State private var actual = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if loaded != nil {
                    Picker("Zoom", selection: $actual) {
                        Text("Fit").tag(false)
                        Text("Actual Size").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                    .accessibilityIdentifier("data.image.zoom")
                }
                Spacer(minLength: 0)
                Button("Close preview", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly).accessibilityIdentifier("data.image.close")
            }
            if let loaded {
                let image = loaded.picture.image
                let description = "\(loaded.format) · \(image.width) × \(image.height) px" + (loaded.base64 ? " · base64" : "")
                Text(verbatim: description).monospacedDigit().accessibilityIdentifier("data.image.size")
                let width = CGFloat(image.width) / scale, height = CGFloat(image.height) / scale
                let content = Image(decorative: image, scale: scale)
                Group {
                    if actual {
                        ScrollView([.horizontal, .vertical]) { content.fixedSize() }
                    } else {
                        content.resizable().scaledToFit().frame(maxWidth: width, maxHeight: height)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: min(height, DataLook.sidebar))
                .background(DataLook.wash).accessibilityIdentifier("data.image.preview")
            } else if failed {
                Text("Preview unavailable. Choose a complete, nonsensitive PNG or JPEG within the size limit.")
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("data.image.unavailable")
            } else {
                Text("Reading image…")
            }
        }
        .privacySensitive()
        .task(id: source) {
            loaded = nil
            failed = false
            actual = false
            let task = Task.detached(priority: .userInitiated) { [source] in source.decode() }
            let image = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, current?.wrappedValue != false else { return }
            loaded = image
            failed = image == nil
        }
    }
}
