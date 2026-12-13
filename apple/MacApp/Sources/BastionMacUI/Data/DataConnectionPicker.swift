import AppKit
import BastionKit
import SwiftUI

enum DataConnectionState: String {
    case open = "Open", cached = "Previously opened", untried = "Not opened"
    case unavailable = "Could not open", failed = "Previous attempt failed"
}

struct DataConnectionPicker: NSViewRepresentable {
    let model: DataModel
    let close: () -> Void

    private enum Choice {
        case home, refresh, connection(String)
    }

    final class Button: NSPopUpButton {
        weak var model: DataModel?
        var revision: UUID?
        var close: (() -> Void)?

        @objc func choose(_ item: NSMenuItem) {
            guard item.menu === menu, item.isEnabled, let choice = item.representedObject as? Choice,
                  let window, !isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
                  (window.contentView as? DockRootView)?.hasSheet != true,
                  let model, model.browsing, model.pickerID == revision, !model.workspaceID.isEmpty,
                  !model.hostID.isEmpty, model.selected != nil else { return }
            if let dock = window.windowController as? DockWindowController,
               dock.data?.model !== model || dock.palette.isOpen { return }
            @MainActor func unique(_ id: String) -> BNDataConnection? {
                let matches = model.connections.filter { $0.connectionID == id }
                return !id.isEmpty && matches.count == 1 ? matches.first : nil
            }
            switch choice {
            case .home:
                close?()
                model.home()
            case .refresh:
                guard !model.busy, unique(model.selectedID) != nil else { return }
                close?()
                model.refresh()
            case .connection(let id):
                guard unique(model.selectedID) != nil, let connection = unique(id) else { return }
                close?()
                model.switchConnection(connection)
            }
        }
    }

    func makeNSView(context: Context) -> Button {
        let button = Button(frame: .zero, pullsDown: true)
        button.model = model
        button.revision = model.pickerID
        button.close = close
        button.identifier = NSUserInterfaceItemIdentifier("data.connection.picker")
        button.isBordered = false
        button.toolTip = "Switch connection"
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        (button.cell as? NSPopUpButtonCell)?.altersStateOfSelectedItem = false
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(NSMenuItem(title: "", action: nil, keyEquivalent: ""))
        @MainActor func add(_ title: String, _ choice: Choice) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: #selector(Button.choose(_:)), keyEquivalent: "")
            item.target = button
            item.representedObject = choice
            return item
        }
        let groups = Dictionary(grouping: model.connections, by: \.connectionID)
        _ = add("All connections", .home)
        add("Refresh the schema", .refresh).isEnabled = !model.busy && groups[model.selectedID]?.count == 1
        menu.addItem(.separator())
        let details = model.connections.map { detail($0) }
        let repeats = Dictionary(grouping: details, by: { $0 })
        button.setAccessibilityLabel("Switch connection")
        for (index, connection) in model.connections.enumerated() {
            let id = connection.connectionID
            let unique = !id.isEmpty && groups[id]?.count == 1
            let status = unique ? model.connectionState(id).rawValue : "Duplicate or missing ID"
            let name = safe(connection.name) ? connection.name : "Connection \(index + 1)"
            let title = "\(name) · \(DataTagMark.name(connection.tag)) · \(status)"
            let detail = details[index]
            let subtitle = repeats[detail]?.count == 1 ? detail : "\(detail) · Connection \(index + 1)"
            let item = add(title, .connection(id))
            if #available(macOS 14.4, *) { item.subtitle = subtitle }
            else { item.title = "\(title) — \(subtitle)" }
            item.isEnabled = unique
            if unique, id == model.selectedID {
                item.state = .on
                button.setAccessibilityLabel("Switch connection, \(title), \(subtitle)")
            }
        }
        button.menu = menu
        return button
    }

    private func safe(_ value: String) -> Bool {
        !value.isEmpty && value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil &&
            !value.contains("://") && !value.contains("=") && !(value.contains(":") && value.contains("@"))
    }

    private func detail(_ connection: BNDataConnection) -> String {
        let kind = connection.kind == .sqlite || connection.kind == .postgres ? model.kindName(connection) : "Database"
        guard var source = connection.sources.first, safe(source.path) else { return kind }
        if !DataModel.isSourceKey(source.key) { source.key = "" }
        return "\(kind) · \(DataSourceLabel.source(source))"
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Button, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    // The representable is keyed by pickerID so a retained menu keeps its original revision.
    func updateNSView(_ button: Button, context: Context) {}
}
