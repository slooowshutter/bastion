import AppKit
import BastionKit
import SwiftUI

enum DataGridChoice { case single, range, toggle }

/// A responder inside the scrolling content. Its coordinates match the loaded
/// grid, including cells the lazy stacks have not instantiated yet.
@MainActor
final class DataGridKeys: NSView, ObservableObject {
    static let header: CGFloat = 40
    static let leading: CGFloat = 16
    weak var model: DataModel?
    var revision: UUID?
    var inspecting: Binding<Bool>?
    private var revealedY: CGFloat?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var current: DataModel? {
        guard let model, revision == model.gridID, model.page == .rows, model.browsing,
              model.object != nil, !model.busy, let window, !isHiddenOrHasHiddenAncestor,
              window.attachedSheet == nil, (window.contentView as? DockRootView)?.hasSheet != true,
              (window.windowController as? DockWindowController)?.palette.isOpen != true else { return nil }
        return model
    }

    func pick(row: Int, column: Int, revision: UUID, modifiers: NSEvent.ModifierFlags) {
        guard let model = current, revision == model.gridID else { return }
        let mode: DataGridChoice = modifiers.contains(.shift) ? .range : modifiers.contains(.command) ? .toggle : .single
        model.selectCell(row: row, column: column, mode: mode)
        _ = window?.makeFirstResponder(self)
    }

    var scrolledByKeyboard: Bool {
        guard let revealedY else { return false }
        return visibleRect.minY == revealedY
    }

    static func cellRect(row: Int, column: Int) -> CGRect {
        CGRect(x: leading + CGFloat(column) * DataLook.column, y: header + CGFloat(row) * DataLook.row,
               width: DataLook.column, height: DataLook.row)
    }

    func revealColumn(_ column: Int, revision: UUID) {
        guard let model = current, model.gridID == revision, model.columnReveal?.indices.first == column,
              model.rowColumns?.indices.contains(column) == true, !visibleRect.isEmpty else { return }
        // Move only horizontally. Vertical scrolling could request another page.
        let frame = Self.cellRect(row: 0, column: column)
        scrollToVisible(CGRect(x: frame.minX, y: visibleRect.minY, width: min(visibleRect.width, frame.width),
                               height: min(visibleRect.height, Self.header)))
    }

    private func move(_ model: DataModel, byRows dy: Int, columns dx: Int, tab: Bool = false) {
        guard let result = model.rows, !result.rows.isEmpty, !result.columns.isEmpty else { return }
        let row = min(result.rows.count - 1, max(0, (model.rowIndex ?? 0) + dy))
        let count = min(result.columns.count, result.rows[row].cells.count)
        guard count > 0 else { return }
        let col = min(count - 1, max(0, (model.columnIndex ?? 0) + dx))
        if tab, col == model.columnIndex {
            if dx < 0 { window?.selectPreviousKeyView(self) } else { window?.selectNextKeyView(self) }
            if window?.firstResponder === self { _ = window?.makeFirstResponder(nil) }
            return
        }
        model.selectCell(row: row, column: col)
        revealCell(row: row, column: col, revision: model.gridID)
    }

    func revealCell(row: Int, column: Int, revision: UUID) {
        guard let model = current, model.gridID == revision, model.rowIndex == row,
              model.columnIndex == column, model.cell != nil else { return }
        // The pinned column titles cover the top of the viewport.
        var target = Self.cellRect(row: row, column: column)
        target.origin.y -= Self.header
        target.size.height += Self.header
        if scrollToVisible(target) { revealedY = visibleRect.minY }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self,
              event.window == nil || event.window === window, let model = current else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if flags.isSubset(of: .shift), event.specialKey == .tab || event.specialKey == .backTab {
            move(model, byRows: 0, columns: flags.contains(.shift) || event.specialKey == .backTab ? -1 : 1, tab: true)
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.specialKey {
        case .leftArrow: move(model, byRows: 0, columns: -1)
        case .rightArrow: move(model, byRows: 0, columns: 1)
        case .upArrow: move(model, byRows: -1, columns: 0)
        case .downArrow: move(model, byRows: 1, columns: 0)
        case .delete, .deleteForward, .backspace, .enter, .carriageReturn: break
        default:
            if event.charactersIgnoringModifiers == " " {
                if model.cell == nil { move(model, byRows: 0, columns: 0) }
                if model.cell != nil { inspecting?.wrappedValue = true }
            } else if PairOverlayKeys.isEscape(event) {
                if inspecting?.wrappedValue == true { inspecting?.wrappedValue = false }
                else { _ = window?.makeFirstResponder(nil) }
            } else { return false }
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if !handle(event) { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handle(event) || super.performKeyEquivalent(with: event)
    }
}

struct DataGridResponder: NSViewRepresentable {
    let keys: DataGridKeys
    let model: DataModel
    let revision: UUID
    let inspecting: Binding<Bool>?

    func makeNSView(context: Context) -> DataGridKeys {
        keys.identifier = NSUserInterfaceItemIdentifier("data.grid.keys")
        keys.setAccessibilityElement(false)
        return keys
    }

    func updateNSView(_ view: DataGridKeys, context: Context) {
        view.model = model
        view.revision = revision
        view.inspecting = inspecting
    }
}
