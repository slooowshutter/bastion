import BastionKit
import SwiftUI

extension BNRedisKey {
    func sizeLabel(count: UInt64?) -> String? {
        if hasValue, !cut { return "\(value.count) " + (value.count == 1 ? "byte" : "bytes") }
        guard let count = count ?? (hasElementCount ? elementCount : nil) else { return nil }
        if kind == "stream" { return count == 1 ? "1 entry" : "\(count) entries" }
        let item = kind == "hash" ? "field" : "item"
        return "\(count) " + item + (count == 1 ? "" : "s")
    }
}

/// A snapshot. Only the local estimate of the remaining lifetime changes.
struct RedisKeyDetail: View {
    let key: BNRedisKey
    let readAt: Date
    var browser: RedisBrowserModel?
    var copyText: (String) -> Bool = { DataDefinition.copy($0, to: .general) }
    @State private var copyResult: String?

    nonisolated static func copyableName(_ bytes: Data) -> String? {
        guard !bytes.isEmpty, bytes.count <= Limits.dataCellMaxBytes,
              let name = RedisStringPreview.utf8(bytes), name.utf8.elementsEqual(bytes),
              name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "._-:".unicodeScalars.contains($0) }),
              DataAgentFile.safeRedisName(name) else { return nil }
        return name
    }

    nonisolated static func label(_ bytes: Data) -> String {
        if bytes.isEmpty { return "\"\"" }
        if let text = RedisStringPreview.utf8(bytes) {
            return RedisStringPreview.escaped(text, key: true)
        }
        // Never collapse distinct binary keys to the same replacement character.
        let digits = Array("0123456789ABCDEF".utf8)
        var escaped = [UInt8]()
        for byte in bytes {
            if (32...126).contains(byte), byte != UInt8(ascii: "\\"), byte != UInt8(ascii: "\"") {
                escaped.append(byte)
            } else {
                escaped += [UInt8(ascii: "\\"), UInt8(ascii: "x"), digits[Int(byte >> 4)], digits[Int(byte & 15)]]
            }
        }
        return String(decoding: escaped, as: UTF8.self)
    }

    var hierarchy: String {
        key.request.key.split(separator: UInt8(ascii: ":"), omittingEmptySubsequences: false)
            .map { Self.label(Data($0)) }.joined(separator: "  ›  ")
    }

    var missing: Bool { key.kind == "none" || (key.hasTtlMs && key.ttlMs == -2) }

    // The full length of a prefix belongs in this inspector only. Keep the
    // summary used for chat attachments unchanged.
    var headerSize: String? {
        if key.kind == "string", key.cut {
            return key.hasStringBytes ? "\(key.stringBytes) bytes total" : nil
        }
        return key.sizeLabel(count: browser?.entryCount)
    }

    func lifetime(at date: Date) -> String {
        if missing { return "Missing at last read" }
        guard key.hasTtlMs, key.ttlMs >= -1 else { return "Lifetime unavailable" }
        if key.ttlMs == -1 { return "Persistent" }
        let seconds = Double(key.ttlMs) / 1000 - max(0, date.timeIntervalSince(readAt))
        guard seconds > 0 else { return "Expiry estimate passed. Read again to check." }
        let whole = Int64(ceil(seconds))
        if whole < 60 { return "About \(whole) s left" }
        return "About \(whole / 60) min \(String(format: "%02lld", whole % 60)) s left"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if key.request.key.contains(UInt8(ascii: ":")) {
                    line(hierarchy, name: "Hierarchy", id: "path")
                        .font(DataLook.ui()).foregroundStyle(DataLook.mute)
                }
                HStack {
                    line(Self.label(key.request.key), name: "Key", id: "key")
                        .font(DataLook.mono(15)).foregroundStyle(DataLook.text)
                    if let browser, Self.copyableName(key.request.key) != nil {
                        let revision = browser.revision
                        Button {
                            Task {
                                copyResult = await browser.copyName(key, revision: revision, write: copyText)
                            }
                        } label: { Label("Copy name", systemImage: "doc.on.doc").labelStyle(.iconOnly) }
                        .help("Copy name on this Mac")
                        .disabled(browser.busy)
                        .accessibilityIdentifier("data.redis.copyName")
                    }
                }
                if let copyResult {
                    Text(verbatim: copyResult)
                        .accessibilityIdentifier("data.redis.copyResult")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: missing ? "Missing at last read" : key.kind)
                        .font(DataLook.ui(12, .medium)).foregroundStyle(DataLook.text)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 5))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.redis.kind")
                    if missing, let seen = browser?.firstSeen[key.request.key] {
                        Text("Seen in scan \(seen.formatted(date: .abbreviated, time: .standard))")
                            .accessibilityIdentifier("data.redis.seen")
                        Text("Checked \(readAt.formatted(date: .abbreviated, time: .standard))")
                            .accessibilityIdentifier("data.redis.missing")
                    }
                    if !missing {
                        if let headerSize {
                            Text(verbatim: headerSize)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("data.redis.size")
                        }
                        Text(verbatim: key.hasMemoryBytes ? "\(key.memoryBytes) bytes in memory" : "Memory unavailable")
                            .accessibilityIdentifier("data.redis.memory")
                        Text("Checked \(readAt.formatted(date: .abbreviated, time: .standard))")
                            .accessibilityIdentifier("data.redis.checked")
                    }
                }
                if key.hasTtlMs && key.ttlMs > 0 && !missing {
                    TimelineView(.periodic(from: readAt, by: 1)) { context in
                        expiry(at: context.date)
                    }
                } else if !missing {
                    expiry(at: readAt)
                }
                if let browser {
                    ReadAgain(browser: browser, request: key.request, readAt: readAt)
                }
                if !missing && key.kind == "string" {
                    Divider()
                    if key.hasValue {
                        DataImageButton(source: .redis(key))
                            .id(readAt).id(browser?.revision)
                        RedisStringInspector(preview: RedisStringPreview(key), totalKnown: key.hasStringBytes, offersDetection: true)
                            .id(key.request.key)
                            .id(readAt)
                    } else {
                        Text("String value unavailable").accessibilityIdentifier("data.redis.unavailable")
                    }
                } else if !missing, key.kind == "ReJSON-RL" {
                    Divider()
                    RedisJSONView(key: key)
                        .id(key.request.key)
                        .id(readAt)
                } else if !missing, let browser {
                    if key.kind == "stream" {
                        RedisStreamView(model: browser, key: key)
                    } else {
                        RedisCollectionView(model: browser, key: key)
                    }
                }
            }
            .font(DataLook.ui())
            .foregroundStyle(DataLook.soft)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(DataLook.work)
    }

    // Paging changes the browser revision even when the displayed key is unchanged.
    struct ReadAgain: View {
        @ObservedObject var browser: RedisBrowserModel
        let request: BNReadRedisKey
        let readAt: Date

        private var available: Bool {
            guard let source = browser.selected, source.sourceID.utf8.elementsEqual(request.target.sourceID.utf8),
                  browser.detail?.request == request, browser.detailReadAt == readAt else { return false }
            return browser.canOpen(request.key)
        }

        var body: some View {
            let revision = browser.revision
            Button("Read key again", systemImage: "arrow.clockwise") { read(revision: revision) }
                .buttonStyle(.bordered)
                .disabled(!available)
                .accessibilityIdentifier("data.redis.readAgain")
        }

        func read(revision: UUID) {
            guard browser.revision == revision, available else { return }
            browser.open(request.key, revision: revision)
        }
    }

    private func expiry(at date: Date) -> some View {
        Text(verbatim: lifetime(at: date))
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("data.redis.lifetime")
    }

    private func line(_ value: String, name: String, id: String) -> some View {
        ScrollView(.horizontal) {
            Text(verbatim: value).lineLimit(1).fixedSize()
                .accessibilityLabel(Text(verbatim: name))
                .accessibilityValue(Text(verbatim: value))
                .accessibilityIdentifier("data.redis." + id)
        }
    }
}

struct RedisStringInspector: View {
    enum Mode: String, CaseIterable {
        case text = "Text"
        case json = "JSON"
        case hex = "Hex"
        case number = "Number"
    }

    private enum Choice: Hashable {
        case detected
        case explicit(Mode)
    }

    private let preview: RedisStringPreview
    private let formatted: String?
    private let prefix: String
    private let partialCount: String?
    private let offersDetection: Bool
    @State private var selected: Choice?
    @State private var section = 0

    init(
        preview: RedisStringPreview, detectJSON: Bool = false, prefix: String = "data.redis",
        totalKnown: Bool = false, offersDetection: Bool = false
    ) {
        self.preview = preview
        self.offersDetection = offersDetection
        partialCount = preview.cut && totalKnown ? "Partial string · \(preview.bytes.count) bytes received" : nil
        self.prefix = prefix
        formatted = detectJSON ? preview.json : nil
    }

    private var presentation: (mode: Mode, json: String?) {
        if case .explicit(let mode) = selected { return (mode, formatted) }
        if preview.number != nil { return (.number, nil) }
        // A Redis string stays raw until the owner asks for detection or JSON.
        if let json = selected == .detected ? preview.json : formatted { return (.json, json) }
        return (preview.text == nil ? .hex : .text, nil)
    }

    var body: some View {
        let (mode, json) = presentation
        let choice = selected ?? .explicit(mode)
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: partialCount ?? preview.size)
                .monospacedDigit()
                .foregroundStyle(preview.cut ? DataLook.amber : DataLook.soft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(prefix + (partialCount == nil ? ".size" : ".prefixSize"))
            Picker("View as", selection: Binding(get: { choice }, set: { selected = $0; section = 0 })) {
                if offersDetection {
                    Text("Detected").tag(Choice.detected)
                }
                ForEach(Mode.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag(Choice.explicit($0)) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier(prefix + ".mode")
            if choice == .detected {
                Text("Showing \(mode.rawValue)")
                    .accessibilityIdentifier(prefix + ".detected")
            }
            switch mode {
            case .hex:
                if preview.bytes.isEmpty {
                    Text("Empty string")
                } else {
                    navigation(bytes: preview.bytes.count)
                    ScrollView(.horizontal) {
                        Text(verbatim: preview.hex(section: section))
                            .fixedSize().font(DataLook.mono())
                            .accessibilityIdentifier(prefix + ".hex.\(section)")
                    }
                }
            case .text:
                if let text = preview.text {
                    if text.isEmpty { Text("Empty string") }
                    else { content(RedisStringPreview.escaped(text, key: false)) }
                } else {
                    Text("This preview isn’t valid UTF-8. Choose Hex to inspect the bytes.")
                }
            case .json:
                if preview.cut { Text("JSON requires the complete value.") }
                else if let json = json ?? preview.json { content(json) }
                else { Text("This value isn’t valid JSON.") }
            case .number:
                if preview.cut { Text("Number requires the complete value.") }
                else if let number = preview.number { content(number, number: true) }
                else { Text("This value isn’t a number.") }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func navigation(bytes: Int) -> some View {
        let count = (bytes + Limits.dataCellMaxBytes - 1) / Limits.dataCellMaxBytes
        if count > 1 {
            HStack {
                Button { if section > 0 { section -= 1 } } label: { Image(systemName: "chevron.left") }
                    .disabled(section == 0)
                    .accessibilityLabel("Previous section")
                Text("Section \(section + 1) of \(count)").monospacedDigit()
                if section + 1 < count {
                    Button { if section + 1 < count { section += 1 } } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Show next section")
                        .accessibilityIdentifier(prefix + ".more")
                }
            }
        }
    }

    @ViewBuilder private func content(_ value: String, number: Bool = false) -> some View {
        navigation(bytes: value.utf8.count)
        Text(verbatim: RedisStringPreview.section(value, at: section))
            .font(DataLook.mono(number ? 24 : 12))
            .foregroundStyle(DataLook.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier(prefix + ".content")
    }
}
