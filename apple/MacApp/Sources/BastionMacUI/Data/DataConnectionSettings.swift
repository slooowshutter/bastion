import AppKit
import BastionKit
import SwiftUI

struct DataConnectionLink {
    let open: @MainActor (BNDataConnection, UUID) -> Void
}

/// The inspector may live next to a running console. Only discovery belongs
/// to both pages. No selection, search or navigation flows back to the browser.
struct DataConnectionSettings: View {
    nonisolated static let panelID = "data:settings"

    @ObservedObject var model: DataModel
    var visit: UUID?
    var discovery: UUID?
    var initialID = ""
    var allowed: @MainActor () -> Bool = { false }
    var back: (@MainActor () -> Void)?

    var current: Bool {
        guard let discovery, discovery == model.discoveryID,
              !model.hostID.isEmpty, !model.workspaceID.isEmpty else { return false }
        return model.uniqueConnection(initialID)
    }

    func connections(matching search: String) -> [BNDataConnection] {
        guard current else { return [] }
        let words = search.split(whereSeparator: \.isWhitespace)
        return model.connections.filter { source in
            guard model.uniqueConnection(source.connectionID) else { return false }
            let fields = [Self.safe(source.name), model.kindName(source), DataTagMark.name(source.tag)]
                + source.sources.map(Self.origin)
            let metadata = fields.joined(separator: " ")
            return words.allSatisfy { metadata.localizedStandardContains(String($0)) }
        }
    }

    var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let back {
                    Button(action: back) {
                        Image(systemName: "chevron.left").frame(width: DataLook.row, height: DataLook.row)
                    }
                    .accessibilityLabel("Back to connections")
                    .accessibilityIdentifier("data.settings.back")
                }
                Text("Connection settings").font(DataLook.ui(14.5, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).frame(minHeight: DataLook.header)
            DataLook.line.frame(height: 1)
        }
    }

    var body: some View {
        Group {
            if current {
                ConnectionList(page: self, model: model).id(visit)
            } else {
                VStack(spacing: 0) {
                    header
                    Text("The connection list changed. Reopen Connection settings from Data.")
                        .foregroundStyle(DataLook.mute).padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("data.settings.changed")
                }
            }
        }
        .font(DataLook.ui()).foregroundStyle(DataLook.text)
        .buttonStyle(.plain)
        .background(DataLook.work)
        .environment(\.colorScheme, AgentsMetrics.isLight(Theme.style) ? .light : .dark)
    }

    static func safe(_ text: String) -> String {
        guard !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              !text.contains("="), !text.contains("@"),
              !text.contains(/(?:^|[\s"'(])(?:~?\/|[A-Za-z]:\\)/),
              !DataExport.hasPrivateContent(text), !DataExport.unsafeForChat(text) else { return "—" }
        return text
    }

    static func address(_ source: BNDataConnection) -> String {
        if source.kind == .sqlite { return path(source.address) }
        guard source.kind == .postgres, let parts = URLComponents(string: source.address),
              parts.scheme == "postgres", parts.user != nil,
              let host = parts.host, safe(host) == host, let port = parts.port,
              host.wholeMatch(of: /[a-zA-Z0-9._-]+|\[[0-9a-fA-F:.]+\]/) != nil else { return "—" }
        return "postgres://••••@\(host):\(port)"
    }

    private static func path(_ text: String) -> String {
        guard !text.contains("\\"), !text.split(separator: "/").contains("..") else { return "—" }
        return safe(text)
    }

    static func publicSource(_ source: BNDataSource) -> BNDataSource {
        let path = path(source.path)
        return .with {
            $0.path = path
            if path != "—", DataModel.isSourceKey(source.key), safe(source.key) == source.key {
                $0.key = source.key
            }
        }
    }

    static func origin(_ source: BNDataSource) -> String {
        DataSourceLabel.source(publicSource(source))
    }

    static func notice(in model: DataModel) -> String? {
        guard let message = model.error, !model.failures.values.contains(message) else { return nil }
        // The disconnected placeholder's instructions are generated locally by DataController.
        if model.hostID.isEmpty && model.workspaceID.isEmpty { return safe(message) }
        return publicReason(message) ?? "Bastion couldn’t load the connection details."
    }

    private static func publicReason(_ message: String) -> String? {
        switch message {
        case "The database did not respond.", "Connection unavailable.", "Connection attempt timed out.",
             "No connection to this host.", "this workspace is not ready", DataModel.unexpected.message,
             "The connection is not in this workspace any more. Refresh the list.",
             "This address needs a certificate file (sslcert, sslkey or sslrootcert), which Bastion cannot use yet.":
            message
        default: nil
        }
    }

    // Opening errors can contain a full address, a local path or arbitrary driver output.
    // Only repeat known public reasons, including a timeout for this exact address.
    static func failure(_ source: BNDataConnection, in model: DataModel) -> String? {
        let id = source.connectionID
        guard model.openingID != id, model.uniqueConnection(id), model.connections.contains(source),
              let message = model.failures[id] else { return nil }
        if message == "Could not connect to \(source.address): connection timed out."
            || message == "Could not connect to \(source.address): no answer within \(Int(Limits.dataConnectTimeout)) seconds." {
            return "Connection attempt timed out."
        }
        return publicReason(message) ?? "The connection failed. Details are hidden to protect private information."
    }

    func currentFailure(_ source: BNDataConnection) -> String? {
        guard current, visit != nil, allowed() else { return nil }
        return Self.failure(source, in: model)
    }
}

private struct ConnectionList: View {
    let page: DataConnectionSettings
    @State private var selected: String?
    @State private var search = ""
    @State private var visible = false
    @ObservedObject var model: DataModel
    private typealias Details = DataConnectionSettings

    var body: some View {
        let rows = page.connections(matching: search)
        let current = rows.first { $0.connectionID == (selected ?? page.initialID) } ?? rows.first
        VStack(spacing: 0) {
            page.header
            columns(rows, current: current)
        }
        .dataProductionFrame(current?.tag, cornerRadius: CGFloat(Theme.style.panelRadius))
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private func columns(_ rows: [BNDataConnection], current: BNDataConnection?) -> some View {
        GeometryReader { box in
            let wide = box.size.width >= DataLook.sidebar + DataLook.inspector(box.size.width)
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                VStack(spacing: 10) {
                    DataSearchField(prompt: "Find a connection…", text: Binding(get: { search }, set: {
                        if page.current, page.allowed() { search = $0 }
                    }))
                    if wide {
                        ScrollView { choices(rows, current: current) }
                    } else if let current {
                        Menu {
                            ForEach(rows.indices, id: \.self) { index in
                                let source = rows[index]
                                Button {
                                    choose(source)
                                } label: {
                                    title(source)
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                row(current)
                                Image(systemName: "chevron.up.chevron.down").foregroundStyle(DataLook.mute)
                            }
                            .padding(8).background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .menuStyle(.button).menuIndicator(.hidden)
                        .accessibilityLabel("Choose connection").accessibilityValue(title(current))
                    }
                }
                .padding(12)
                .frame(width: wide ? DataLook.sidebar : nil)
                DataLook.line.frame(width: wide ? 1 : nil, height: wide ? nil : 1)
                if let current {
                    facts(current)
                } else {
                    Text("No matching connections").foregroundStyle(DataLook.mute).padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func title(_ source: BNDataConnection) -> Text {
        Text(verbatim: "\(Details.safe(source.name)) · \(model.kindName(source)) · \(DataTagMark.name(source.tag))")
    }

    private func choose(_ source: BNDataConnection) {
        guard page.allowed(), page.connections(matching: search).contains(source) else { return }
        selected = source.connectionID
    }

    private func choices(_ rows: [BNDataConnection], current: BNDataConnection?) -> some View {
        VStack(spacing: 4) {
            ForEach(rows.indices, id: \.self) { index in
                let source = rows[index]
                let chosen = source.connectionID == current?.connectionID
                Button {
                    choose(source)
                } label: {
                    row(source)
                        .padding(8)
                        .background(chosen ? DataLook.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("data.settings.row.\(index)")
            }
        }
    }

    private func row(_ source: BNDataConnection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: Details.safe(source.name)).font(DataLook.ui(13, .medium)).lineLimit(1)
            HStack(spacing: 6) {
                Text(model.kindName(source)).foregroundStyle(DataLook.mute).lineLimit(1)
                DataTagMark(tag: source.tag)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func facts(_ source: BNDataConnection) -> some View {
        let id = source.connectionID
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: Details.safe(source.name)).font(DataLook.ui(19, .semibold)).textSelection(.enabled)
                    .accessibilityIdentifier("data.settings.name")
                DataTagMark(tag: source.tag)
                fact("Store", model.kindName(source))
                fact("Runs on", Details.safe(model.hostName))
                fact("Address", Details.address(source))
                fact("Found in", source.sources.map(Details.origin).joined(separator: "\n"))
                fact("State", model.homeState(id))
                if visible, let failure = page.currentFailure(source) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: failure).foregroundStyle(DataLook.amber)
                            .accessibilityIdentifier("data.settings.failure")
                        if model.repeatedFailureID == id {
                            Text("The last retry returned the same error.").foregroundStyle(DataLook.mute)
                                .accessibilityIdentifier("data.settings.repeated")
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let server = model.schemas[id]?.server {
                    fact("Last reported server", Details.safe(server))
                }
                DataLook.line.frame(height: 1)
                fact("Access", "Bastion opens this connection for reading only.")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fact(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(DataLook.mute)
            Text(verbatim: detail.isEmpty ? "—" : detail).textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
