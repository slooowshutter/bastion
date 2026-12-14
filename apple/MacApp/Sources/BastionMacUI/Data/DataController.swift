import AppKit
import BastionKit
import SwiftUI

@MainActor
final class DataController {
    nonisolated static let panelID = "data"

    private weak var owner: DockWindowController?
    fileprivate let sample: Bool
    private(set) lazy var history = DataHistory(url: sample ? nil : owner?.dataHistoryURL)
    private var cache: [ReviewController.Key: DataModel] = [:]
    private var key: ReviewController.Key?
    private weak var currentConnection: Connection?
    private var versionCheck: Task<Void, Never>?
    private let view: NSHostingView<DataBrowserView>
    private(set) var model: DataModel
    let button = NSButton()

    init(owner: DockWindowController, sample: Bool) {
        self.owner = owner
        self.sample = sample
        model = Self.empty()
        view = NSHostingView(rootView: DataBrowserView(model: model))
        view.sizingOptions = []
        view.identifier = NSUserInterfaceItemIdentifier(Self.panelID)
        button.identifier = NSUserInterfaceItemIdentifier("data.button")
        button.isBordered = false
        button.image = NSImage(systemSymbolName: "cylinder", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.font = Theme.Font.ui(12)
        button.contentTintColor = Theme.Color.mute
        button.target = self
        button.action = #selector(showConnections)
        owner.root.addSubview(button)
        setCount(0)
        owner.dock.onPlace.append { [weak self] in self?.placed() }
        if sample {
            let fixture = DataModel(hostID: "sample", hostName: "This Mac", workspaceID: "fitfight",
                                    history: history, request: { try DataSample.answer($0) })
            DataSample.show("home", on: fixture)
            present(fixture)
        } else {
            follow()
        }
    }

    private static func empty() -> DataModel {
        let model = DataModel(hostID: "", hostName: "", workspaceID: "", history: DataHistory(url: nil)) { _ in
            throw CommandError(code: .unspecified, message: "No connection to this host.")
        }
        model.error = "Select a ready workspace to browse databases."
        return model
    }

    func follow() {
        guard !sample, let owner else { return }
        guard let selection = owner.work?.selected, selection.workspace.state == .ready else {
            if key != nil {
                versionCheck?.cancel()
                key = nil
                present(Self.empty())
            }
            return
        }
        let next = ReviewController.Key(hostID: selection.hostID, workspaceID: selection.workspace.workspaceID)
        let ready = owner.review?.isReady(next.hostID) == true
        let connection = ready ? owner.review?.connection(next.hostID) : nil
        guard next != key || currentConnection !== connection else { return }
        versionCheck?.cancel()
        key = next
        currentConnection = connection
        let host = owner.review?.hosts().first { $0.chip.id == next.hostID }?.chip.name ?? next.hostID
        let placeholder = Self.empty()
        placeholder.error = connection == nil ? "No connection to \(host)." : nil
        present(placeholder)
        guard let connection else { return }
        versionCheck = Task { [weak self] in
            let version = await connection.connectionVersion
            guard let self, !Task.isCancelled, key == next else { return }
            guard let version else {
                // A workspace from the saved list can appear before the welcome.
                currentConnection = nil
                model.error = "Waiting for \(host) to connect."
                return
            }
            if version == 1 {
                model.error = "Update Bastion on \(host) to browse its databases."
            } else if let saved = cache[next] {
                saved.hostName = host
                saved.request = Self.live(connection)
                present(saved)
            } else {
                let fresh = DataModel(hostID: next.hostID, hostName: host, workspaceID: next.workspaceID,
                                      history: history, request: Self.live(connection))
                cache[next] = fresh
                present(fresh)
                fresh.refresh()
            }
        }
    }

    private static func live(_ connection: Connection) -> DataModel.Request {
        { [weak connection] body in
            guard let connection else { throw CommandError(code: .unspecified, message: "No connection to this host.") }
            switch body {
            case .listDataConnections(let read): return .dataConnections(try await connection.listDataConnections(read))
            case .readDataSchema(let read): return .dataSchema(try await connection.readDataSchema(read))
            case .readDataStructure(let read): return .dataStructure(try await connection.readDataStructure(read))
            case .searchFiles(let search):
                return .searchResults(try await connection.searchFiles(workspaceID: search.workspaceID, query: search.query))
            case .readDataRows(let read): return .dataResult(try await connection.readDataRows(read))
            case .runDataQuery(let query): return .dataResult(try await connection.runDataQuery(query))
            case .readDataCell(let read): return .dataResult(try await connection.readDataCell(read))
            case .stopDataRun(let stop):
                try await connection.stopDataRun(stop)
                return .done(BNDone())
            default: throw DataModel.unexpected
            }
        }
    }

    private func present(_ next: DataModel) {
        model.onCount = nil
        model.home()
        model = next
        let current: @MainActor () -> (DockWindowController, ReviewController, ReviewController.Key)? = { [weak self, weak next] in
            guard let self, let next, model === next, let owner, owner.data === self,
                  let window = owner.window, window.attachedSheet == nil, !owner.root.hasSheet, !owner.palette.isOpen,
                  let group = owner.dock.model.group(holding: Self.panelID), group.active == Self.panelID,
                  owner.dock.model.maximized == nil || owner.dock.model.maximized == group.id,
                  let key, let selection = owner.work?.selected, selection.workspace.state == .ready,
                  selection.hostID == key.hostID, selection.workspace.workspaceID == key.workspaceID,
                  let review = owner.review, review.key == key, review.movedReason(key) == nil,
                  let currentConnection, review.connection(key.hostID) === currentConnection, review.isReady(key.hostID)
            else { return nil }
            return (owner, review, key)
        }
        model.explainConnection = { [weak next] in
            guard let (_, review, key) = current(), next?.hostID == key.hostID,
                  next?.workspaceID == key.workspaceID else { return nil }
            return review.connection(key.hostID)
        }
        model.codeSource = {
            guard let (_, review, key) = current() else { return nil }
            return DataStructureCode.Source(key: key, listing: review.chatFiles(for: key), open: review.openChatFile)
        }
        model.attachmentChat = {
            guard let (owner, review, key) = current(), let chat = owner.chat,
                  let link = review.connection(key.hostID), chat.connection(key.hostID) === link,
                  chat.selection() == owner.work?.selected else { return nil }
            return chat
        }
        model.onCount = { [weak self] count in self?.setCount(count) }
        setCount(model.connections.count)
        applyColors()
    }

    func applyColors() {
        button.contentTintColor = Theme.Color.mute
        view.rootView = DataBrowserView(model: model)
    }

    private func setCount(_ count: Int) {
        button.title = count == 0 ? "" : " \(count)"
        button.setAccessibilityLabel("Open the databases (\(count))")
        let noun = count == 1 ? "connection" : "connections"
        button.toolTip = "Data: \(count) \(noun) found in this workspace"
        owner?.root.updateDataButton()
    }

    @objc func showConnections() {
        guard let owner, owner.data === self, !owner.root.hasSheet,
            owner.window?.attachedSheet == nil, !model.connections.isEmpty
        else { return }
        // A running console belongs to its tab. Bring it forward without cancelling it.
        if !model.isRunning {
            model.home()
            model.search = ""
            model.kind = ""
            model.tag = .unspecified
        }
        open()
    }

    @objc func open() {
        guard let owner, !owner.root.hasSheet else { return }
        owner.home.leave()
        owner.chief.leave()
        let dock = owner.dock
        if let group = dock.model.group(holding: Self.panelID) {
            dock.setGroup(holding: Self.panelID, visible: true)
            dock.change {
                if let maximized = $0.maximized, maximized != group.id { $0.restore() }
                $0.activate(Self.panelID)
            }
        } else {
            var panel = DockPanel(id: Self.panelID, title: "Data", isWork: true, view: view)
            panel.glyph = .database
            let chats = dock.model.groups.first { $0.tabs.contains { $0.hasPrefix("chat:") } }?.id
            let tools = dock.model.group(holding: SearchController.panelID)?.id
            dock.open(panel, in: dock.model.maximized ?? chats ?? tools)
        }
        owner.root.layoutSubtreeIfNeeded()
    }

    private func placed() {
        guard let dock = owner?.dock else { return }
        let group = dock.model.group(holding: Self.panelID)
        if group == nil { dock.forget(Self.panelID) }
        if group?.active != Self.panelID || (dock.model.maximized != nil && dock.model.maximized != group?.id) {
            model.structureCode.cancel()
            if model.isRunning { model.stop() }
        }
    }
}

extension DockWindowController {
    public func showDataSample(_ state: String?) {
        guard let data, data.sample else { return }
        DataSample.show(state ?? "home", on: data.model)
        data.open()
        if dock.model.maximized == nil, let group = dock.model.group(holding: DataController.panelID)?.id {
            dock.change { $0.maximize(group) }
        }
        root.layoutSubtreeIfNeeded()
    }
}
