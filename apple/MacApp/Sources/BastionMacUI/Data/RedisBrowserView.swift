import BastionKit
import SwiftUI

struct RedisBrowserView: View {
    @ObservedObject var model: RedisBrowserModel
    var data: DataModel?
    let close: @MainActor () -> Void
    @State private var folders: [Data] = []
    @State private var grid: RedisKeyGrid?
    @State private var showingMemory = false
    @FocusState private var searching: Bool

    var body: some View {
        let revision = model.revision
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button(action: close) { Label("Data", systemImage: "chevron.left") }
                    .accessibilityLabel("Back to databases")
                    .accessibilityIdentifier("data.redis.back")
                Text("Redis").font(DataLook.ui(14, .semibold))
                Spacer(minLength: 0)
                Label("Read only", systemImage: "lock").foregroundStyle(DataLook.soft)
                Button {
                    guard model.revision == revision else { return }
                    folders = []
                    model.discover(revision: revision)
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .disabled(model.busy || model.showingServer)
                .accessibilityIdentifier("data.redis.discover")
                .accessibilityLabel("Check workspace connections again")
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            if model.showingServer {
                RedisServerView(model: model, showingMemory: $showingMemory)
            } else if let key = model.detail, let readAt = model.detailReadAt {
                Button {
                    model.closeDetail(revision: revision)
                } label: { Label("Keys", systemImage: "chevron.left") }
                    .padding(12)
                    .accessibilityIdentifier("data.redis.keys")
                if let data, key.kind != "none" {
                    DataAgentBar(model: data, result: nil, redis: (model, revision))
                }
                RedisKeyDetail(key: key, readAt: readAt, browser: model)
                    .id(readAt)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if !model.sources.isEmpty {
                        sources(revision)
                        if let source = model.selected {
                            HStack {
                                DataTagMark(tag: source.tag)
                                Text(verbatim: Self.endpoint(source)).font(DataLook.mono())
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("data.redis.target")
                                Spacer(minLength: 0)
                                Button("Server") {
                                    searching = false
                                    model.readServer(revision: revision)
                                }
                                .disabled(model.busy)
                                .fixedSize()
                                .help("Read server figures from this connection")
                                .accessibilityIdentifier("data.redis.server")
                            }
                            filters(revision)
                            RedisKeySeparatorField(model: model, revision: revision)
                        }
                    }
                    if model.cut {
                        Text("Connection search was limited. Some sources may be missing.").foregroundStyle(DataLook.amber)
                    }
                    if let message = model.error {
                        Text(verbatim: message).foregroundStyle(DataLook.red)
                            .accessibilityIdentifier("data.redis.error")
                    }
                    status(revision)
                    if !model.keys.isEmpty {
                        let order = grid
                        HStack(spacing: 8) {
                            RedisMeasurementView(count: model.measureCount, measured: model.measurements.count,
                                                 loaded: model.keys.count, oversized: model.oversizedCount) {
                                guard grid == order else { return }
                                model.measure(revision: revision)
                            }
                            Spacer(minLength: 0)
                            if !showingMemory {
                                Button(grid == nil ? "Grid" : "Tree") {
                                    guard model.revision == revision, grid == order, !showingMemory else { return }
                                    searching = false
                                    grid = grid == nil ? RedisKeyGrid(separator: model.separator) : nil
                                }
                                .fixedSize()
                                .help(grid == nil ? "Sort all loaded keys" : "Return to the key tree")
                                .accessibilityIdentifier("data.redis.grid")
                            }
                            if !model.measurements.isEmpty {
                                Button(showingMemory ? "Keys" : "Memory") {
                                    guard model.revision == revision, grid == order else { return }
                                    searching = false
                                    showingMemory.toggle()
                                }
                                .fixedSize()
                                .accessibilityIdentifier("data.redis.memory")
                                .help(showingMemory ? "Return to keys" : "Compare sizes from loaded measurements")
                            }
                        }
                        if let order, !order.prefix.isEmpty, !showingMemory, model.measureCount > 0 {
                            Text("Measure can include loaded keys outside this folder.")
                                .foregroundStyle(DataLook.soft).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("data.redis.grid.measureScope")
                        }
                    }
                }
                .padding(12)
                .fixedSize(horizontal: false, vertical: true)
                Divider()
                if model.keys.isEmpty {
                    if model.selected != nil && !model.busy {
                        Text(model.canNext ? "Choose Next batch to continue this scan." :
                                "Run reads one batch. Each additional batch contacts Redis again.")
                            .foregroundStyle(DataLook.soft).padding(12)
                    }
                } else if showingMemory && !model.measurements.isEmpty {
                    let summary = RedisMemorySummary(model.measurements, separator: model.separator)
                    RedisMemoryView(summary: summary, canOpen: model.canOpen) { key in
                        guard showingMemory, model.measurements[key]?.hasMemoryBytes == true else { return }
                        model.open(key, revision: revision)
                    }
                    .id(model.groupingID)
                } else {
                    keys(revision)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dataProductionFrame(model.selected?.tag, cornerRadius: CGFloat(Theme.style.panelRadius))
        .privacySensitive()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("data.redis.browser")
        .onChange(of: model.measurements.isEmpty) { _, empty in
            if empty { showingMemory = false }
        }
        .onChange(of: model.selected?.sourceID) { grid = nil }
        .onChange(of: model.groupingID) {
            folders = []
            grid?.regroup(model.separator)
            showingMemory = false
        }
        .onChange(of: model.keys.first.flatMap { model.firstSeen[$0] }) {
            // A new walk can return the same keys. Paging keeps the first receipt.
            grid?.move(to: Data())
        }
        .onExitCommand {
            if model.showingServer { model.closeServer(revision: revision) }
            else if model.detail != nil { model.closeDetail(revision: revision) }
            else if showingMemory && !searching { showingMemory = false }
            else if grid != nil && !searching { grid = nil }
            else if searching || !model.pattern.isEmpty {
                folders = []
                model.setPattern("", revision: revision)
                searching = false
            } else if !folders.isEmpty { folders.removeLast() }
            else { close() }
        }
    }

    static func endpoint(_ source: BNRedisSource) -> String {
        let address = source.host.contains(":") ? "[\(source.host)]" : source.host
        let transport = source.tls ? "TLS" : "Loopback"
        return "\(address):\(source.port) · db\(source.database) · \(transport)"
    }

    private func sources(_ revision: UUID) -> some View {
        Picker("Redis source", selection: Binding(
            get: { model.selected?.sourceID ?? "" },
            set: { model.select($0, revision: revision) }
        )) {
            Text("Choose a connection").tag("")
            ForEach(model.sources, id: \.sourceID) { source in
                Text(verbatim: "\(source.source.path) · \(source.source.key) — \(Self.endpoint(source))")
                    .tag(source.sourceID)
            }
        }
        .labelsHidden()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("data.redis.source")
    }

    nonisolated static func typeTitle(_ kind: String) -> String {
        switch kind {
        case "": "All types"
        case "zset": "Sorted set"
        case "ReJSON-RL": "JSON"
        default: kind.capitalized
        }
    }

    private func filters(_ revision: UUID) -> some View {
        let match = model.match
        let counts = model.measurements.values.reduce(into: [String: Int]()) { $0[$1.kind, default: 0] += 1 }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { searching = true } label: { Image(systemName: "magnifyingglass") }
                    .keyboardShortcut("f", modifiers: .command)
                    .accessibilityLabel("Find Redis keys")
                TextField("Filter keys", text: Binding(get: { model.pattern }, set: {
                    guard model.revision == revision else { return }
                    folders = []
                    model.setPattern($0, revision: revision)
                }))
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .accessibilityIdentifier("data.redis.pattern")
                Picker("Type", selection: Binding(get: { model.kind }, set: {
                    guard model.revision == revision else { return }
                    folders = []
                    model.setKind($0, revision: revision)
                })) {
                    ForEach(RedisBrowserModel.kinds, id: \.self) { kind in
                        Text(verbatim: RedisMeasurementView.typeTitle(kind, counts: counts)).tag(kind)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("data.redis.kind")
            }
            HStack(spacing: 8) {
                Text(verbatim: "MATCH " + match).font(DataLook.mono()).foregroundStyle(DataLook.soft)
                    .lineLimit(1).truncationMode(.middle).help(match)
                    .accessibilityIdentifier("data.redis.match")
                Spacer(minLength: 0)
                if !model.busy {
                    Button("Run") {
                        guard model.revision == revision, match.utf8.elementsEqual(model.match.utf8) else { return }
                        folders = []
                        searching = false
                        model.run(revision: revision)
                    }
                    .buttonStyle(.borderedProminent).disabled(!model.canRun)
                    .accessibilityIdentifier("data.redis.run")
                }
            }
        }
    }

    private func status(_ revision: UUID) -> some View {
        HStack(spacing: 8) {
            if let progress = model.progress {
                Text(verbatim: progress).foregroundStyle(DataLook.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.redis.progress")
            }
            Spacer(minLength: 0)
            if model.busy {
                ProgressView().controlSize(.small)
                Button("Stop waiting") { model.stop(revision: revision) }
                    .buttonStyle(.bordered).fixedSize()
                    .accessibilityIdentifier("data.redis.stop")
            } else if model.canNext {
                Button("Next batch") { model.next(revision: revision) }
                    .buttonStyle(.bordered).fixedSize()
                    .accessibilityIdentifier("data.redis.next")
            }
        }
    }

    @ViewBuilder private func keys(_ revision: UUID) -> some View {
        let order = grid
        let prefix = order == nil ? folders.last ?? Data() : Data()
        let rows = order?.rows(keys: model.keys, measurements: model.measurements)
            ?? RedisKeyTree(keys: model.keys, prefix: prefix, separator: model.separator).rows
        let list = keyList(rows, order: order, prefix: prefix, revision: revision)
        if let order {
            let children = RedisKeyTree(keys: model.keys, prefix: order.prefix, separator: order.separator).folders
            let table = VStack(alignment: .leading, spacing: 0) {
                order.controls { column in
                    guard model.revision == revision, !model.keys.isEmpty, !showingMemory, grid == order else { return }
                    grid?.select(column)
                }
                list
            }
            RedisGridFolders(grid: order, folders: children, count: rows.count, total: model.keys.count, content: table) { target in
                guard model.revision == revision, !model.keys.isEmpty, !showingMemory, grid == order else { return }
                grid?.move(to: target)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if !folders.isEmpty {
                    Button {
                        if model.revision == revision, grid == nil, !showingMemory, folders.last == prefix { folders.removeLast() }
                    } label: {
                        Label(RedisKeyDetail.label(prefix), systemImage: "chevron.left")
                            .font(DataLook.mono()).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(10)
                    .accessibilityLabel("Go up from " + RedisKeyDetail.label(prefix))
                    .accessibilityIdentifier("data.redis.up")
                }
                list
            }
        }
    }

    private func keyList(_ rows: [RedisKeyTree.Row], order: RedisKeyGrid?, prefix: Data, revision: UUID) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let order, !order.prefix.isEmpty {
                    RedisFolderSummary(
                        rows: rows, measurements: model.measurements, missing: model.missingKeys, canMeasure: model.measureCount > 0
                    ) {
                        model.measureFolder(prefix: order.prefix, revision: revision) { grid == order && !showingMemory }
                    }
                }
                ForEach(rows) { row in
                    switch row {
                    case .folder(let name, let count):
                        let label = model.separator.folderLabel(name, under: prefix)
                        Button {
                            guard model.revision == revision, grid == nil, !showingMemory,
                                  (folders.last ?? Data()) == prefix else { return }
                            folders.append(name)
                        } label: {
                            rowLabel(label, symbol: "folder", note: count.formatted())
                        }
                        .accessibilityLabel(Text(verbatim: "\(label), \(count) keys"))
                        .accessibilityIdentifier("data.redis.folder")
                    case .key(let name):
                        let label = RedisKeyDetail.label(Data(name.dropFirst(prefix.count)))
                        let missing = model.missingKeys.contains(name)
                        let measurement = model.measurements[name]
                        Button {
                            guard !showingMemory, grid == order, order != nil || (folders.last ?? Data()) == prefix else { return }
                            model.open(name, revision: revision)
                        } label: {
                            if let measurement {
                                measuredRow(label, measurement, received: order == nil ? nil : model.measuredAt[name])
                            } else {
                                let note = if missing { "Missing at last read" }
                                    else if name.count > Limits.dataCellMaxBytes { "Too long to open" }
                                    else { order == nil ? "" : "Unmeasured" }
                                rowLabel(label, symbol: "key", note: note)
                                    .foregroundStyle(missing ? DataLook.mute : DataLook.text)
                            }
                        }
                        .disabled(!model.canOpen(name))
                        .accessibilityIdentifier(order == nil ? "data.redis.key" : "data.redis.grid.key")
                    }
                }
            }
        }
        .id(prefix).id(order)
    }

    private func measuredRow(_ title: String, _ row: BNRedisMeasurement, received: Date?) -> some View {
        let note = RedisMeasurementView.note(row)
            + (received.map { " · Received " + $0.formatted(date: .abbreviated, time: .standard) } ?? "")
        return HStack(spacing: 8) {
            Image(systemName: "key").frame(width: 16).foregroundStyle(DataLook.soft)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(DataLook.mono()).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(row.kind == "none" ? DataLook.mute : DataLook.text)
                Text(verbatim: note).foregroundStyle(DataLook.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(DataLook.mute)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(title), \(note)"))
        .overlay(alignment: .bottom) { Divider() }
    }

    private func rowLabel(_ title: String, symbol: String, note: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 16).foregroundStyle(DataLook.soft)
            Text(verbatim: title).font(DataLook.mono()).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if !note.isEmpty { Text(verbatim: note).foregroundStyle(DataLook.soft) }
            Image(systemName: "chevron.right").foregroundStyle(DataLook.mute)
        }
        .padding(.horizontal, 12).frame(height: DataLook.row)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Divider() }
    }
}
