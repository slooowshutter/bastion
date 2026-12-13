import AppKit
import BastionKit
import SwiftUI
import UniformTypeIdentifiers

struct DataExportBar: View {
    let model: DataModel
    let result: BNDataResult
    @State private var feedback: String?

    var body: some View {
        if !result.hasError, !result.columns.isEmpty, model.selected != nil {
            let count = result.rows.count
            let label = "\(count.formatted()) \(count == 1 ? "row" : "rows") shown"
            HStack(spacing: 10) {
                DataExportMenu(model: model, label: label, feedback: $feedback)
                    .id(model.exportID).fixedSize()
                Text(verbatim: feedback ?? (result.more ? label + " · More rows excluded" : label))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.export.status")
                Spacer(minLength: 0)
            }
            .font(DataLook.ui(12)).foregroundStyle(DataLook.soft)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .onChange(of: model.exportID) { feedback = nil }
        }
    }
}

private struct DataExportMenu: NSViewRepresentable {
    let model: DataModel
    let label: String
    @Binding var feedback: String?

    func makeNSView(context: Context) -> DataExportButton {
        let button = DataExportButton(frame: .zero, pullsDown: true)
        button.configure(model: model, label: label) { feedback = $0 }
        return button
    }

    func updateNSView(_ button: DataExportButton, context: Context) {
        button.isEnabled = !model.busy && !button.pending
    }

    static func dismantleNSView(_ button: DataExportButton, coordinator: ()) {
        button.model = nil
    }
}

@MainActor
final class DataExportButton: NSPopUpButton {
    weak var model: DataModel?
    private(set) var pending = false
    private var revision: UUID?
    private var report: ((String) -> Void)?
    private weak var savePanel: NSSavePanel?

    var copyText: (String) -> Bool = { DataDefinition.copy($0, to: .general) }
    lazy var chooseFile: @MainActor (DataExport.Format, NSWindow, @escaping @MainActor (URL?) -> Void) -> Void = {
        [weak self] format, owner, finish in
        let panel = NSSavePanel()
        self?.savePanel = panel
        panel.allowedContentTypes = [format == .csv ? .commaSeparatedText : .json]
        panel.nameFieldStringValue = format == .csv ? "rows.csv" : "rows.json"
        panel.beginSheetModal(for: owner) { response in
            let url = response == .OK ? panel.url : nil
            // Recheck the window after AppKit has detached the sheet.
            Task { @MainActor in finish(url) }
        }
    }

    func configure(model: DataModel, label: String, report: @escaping (String) -> Void) {
        self.model = model
        self.revision = model.exportID
        self.report = report
        identifier = NSUserInterfaceItemIdentifier("data.export")
        setAccessibilityLabel("Export \(label)")
        controlSize = .small
        addItem(withTitle: "Export")
        menu?.autoenablesItems = false
        for note in [label, "Shortened cells end in …", "Files and detected secrets are omitted"] {
            let item = NSMenuItem(title: note, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu?.addItem(item)
        }
        menu?.addItem(.separator())
        for format in DataExport.Format.allCases {
            let item = NSMenuItem(title: format.rawValue, action: #selector(exportRows), keyEquivalent: "")
            item.target = self
            item.representedObject = format
            menu?.addItem(item)
        }
    }

    private func current(in owner: NSWindow) -> BNDataResult? {
        guard window === owner, !isHiddenOrHasHiddenAncestor,
              owner.attachedSheet == nil || owner.attachedSheet === savePanel,
              (owner.contentView as? DockRootView)?.hasSheet != true,
              (owner.windowController as? DockWindowController)?.palette.isOpen != true,
              let model, model.exportID == revision, model.browsing, !model.busy, model.selected != nil
        else { return nil }
        if let dock = owner.windowController as? DockWindowController, dock.data?.model !== model { return nil }
        switch model.page {
        case .rows: return model.object == nil ? nil : model.rows
        case .console: return model.console
        case .structure, .sql: return nil
        }
    }

    @objc private func exportRows(_ sender: NSMenuItem) {
        guard !pending, let format = sender.representedObject as? DataExport.Format,
              let owner = window, current(in: owner) != nil else { return }
        pending = true
        isEnabled = false
        if format == .markdown {
            prepare(format, in: owner, url: nil)
        } else {
            chooseFile(format, owner) { [weak self, weak owner] url in
                guard let self else { return }
                guard let owner, let url else { finish(nil); return }
                prepare(format, in: owner, url: url)
            }
        }
    }

    private func prepare(_ format: DataExport.Format, in owner: NSWindow, url: URL?) {
        guard let result = current(in: owner) else { finish(nil); return }
        Task { [weak self, weak owner] in
            let message: String
            do {
                let export = try await Task.detached { try DataExport(result, as: format) }.value
                guard let self, let owner, current(in: owner) != nil else { self?.finish(nil); return }
                if let url {
                    try await Task.detached { try export.save(to: url) }.value
                } else if !copyText(export.text) {
                    finish("Couldn’t write the table to the clipboard.")
                    return
                }
                var status = url == nil ? "Copied as Markdown." : "Export saved."
                if export.shortened { status += " Shortened values end in …" }
                if export.omitted { status += " Some values were omitted." }
                message = status
            } catch DataExport.Failure.invalidResult {
                message = "Couldn’t export these rows. Their columns don’t match."
            } catch DataExport.Failure.notLocal {
                message = "Choose a folder on this Mac."
            } catch {
                // Foundation's description may include the destination or a cell.
                message = "Couldn’t save the export. Check folder access and storage (error \((error as NSError).code))."
            }
            guard let self, let owner, current(in: owner) != nil else { self?.finish(nil); return }
            finish(message)
        }
    }

    private func finish(_ message: String?) {
        pending = false
        savePanel = nil
        isEnabled = model?.busy == false
        guard let message else { return }
        setAccessibilityHelp(message)
        report?(message)
        AccessibilityNotification.Announcement(message).post()
    }
}
