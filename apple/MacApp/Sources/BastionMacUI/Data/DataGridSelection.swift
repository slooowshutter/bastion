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
    var numberWidth: CGFloat = 0
    private var revealedY: CGFloat?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func available(_ view: NSView) -> Bool {
        guard let window = view.window, !view.isHiddenOrHasHiddenAncestor else { return false }
        return window.attachedSheet == nil && (window.contentView as? DockRootView)?.hasSheet != true
            && (window.windowController as? DockWindowController)?.palette.isOpen != true
    }

    private var current: DataModel? {
        guard let model, revision == model.gridID, model.page == .rows, model.browsing,
              model.object != nil, !model.busy, Self.available(self) else { return nil }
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

    /// Include the covered area in the requested rectangle so an item just behind
    /// the pinned column still scrolls into view. The first cell moves only vertically.
    private func revealRect(row: Int, column: Int) -> CGRect {
        var target = Self.cellRect(row: row, column: column)
        if numberWidth > 0 {
            let frozen = numberWidth + DataLook.column
            if column == 0 {
                target.origin.x = visibleRect.minX
                target.size.width = frozen
            } else {
                target.origin.x += numberWidth - Self.leading - frozen
                target.size.width += frozen
            }
        }
        return target
    }

    func revealColumn(_ column: Int, revision: UUID) {
        guard let model = current, model.gridID == revision, model.columnReveal?.indices.first == column,
              model.rowColumns?.indices.contains(column) == true, !visibleRect.isEmpty else { return }
        // Move only horizontally. Vertical scrolling could request another page.
        let frame = revealRect(row: 0, column: column)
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
        var target = revealRect(row: row, column: column)
        target.origin.y -= Self.header
        target.size.height += Self.header
        if numberWidth > 0, row == model.rows?.rows.indices.last {
            // At the last row the lazy stack can still be estimating its height.
            // Include the bottom of the content if it fits so the pinned cell is mounted.
            let remaining = max(0, bounds.maxY - target.maxY)
            target.size.height += min(remaining, max(0, visibleRect.height - target.height))
        }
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
                if model.cell == nil {
                    move(model, byRows: 0, columns: 0)
                } else if inspecting == nil, !event.isARepeat, !event.modifierFlags.contains(.function),
                          let image = model.inspectedImage {
                    model.imageControl?.present(true, for: image, from: self)
                }
                if model.cell != nil { inspecting?.wrappedValue = true }
            } else if PairOverlayKeys.isEscape(event) {
                if inspecting?.wrappedValue == true {
                    inspecting?.wrappedValue = false
                } else if inspecting == nil, let image = model.inspectedImage, let control = model.imageControl,
                          control.isOpen(image) {
                    control.present(false, for: image, from: self)
                } else {
                    _ = window?.makeFirstResponder(nil)
                }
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
    var numberWidth: CGFloat = 0

    func makeNSView(context: Context) -> DataGridKeys {
        keys.identifier = NSUserInterfaceItemIdentifier("data.grid.keys")
        keys.setAccessibilityElement(false)
        return keys
    }

    func updateNSView(_ view: DataGridKeys, context: Context) {
        view.model = model
        view.revision = revision
        view.inspecting = inspecting
        view.numberWidth = numberWidth
    }
}

/// The grid can only operate the control mounted by this inspector visit.
@MainActor
final class DataGridImage: NSView, ObservableObject {
    struct Selection: Equatable {
        let cell: DataKeySelection
        let visit: UUID
        let source: DataImage.Source
    }

    private weak var model: DataModel?
    private var selection: Selection?
    private var wide = false
    private var mountID = UUID()
    @Published private var opened: UUID?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func mount(_ model: DataModel, selection: Selection, wide: Bool) {
        // SwiftUI can update an outgoing background after mounting its replacement.
        guard model.inspectedImage == selection else { detach(); return }
        if self.model !== model || self.selection != selection || self.wide != wide { detach() }
        self.model = model
        self.selection = selection
        self.wide = wide
        model.imageControl = self
        setAccessibilityElement(false)
    }

    func detach() {
        if model?.imageControl === self { model?.imageControl = nil }
        model = nil
        selection = nil
        mountID = UUID()
    }

    private func matches(_ image: Selection) -> Bool {
        guard let model, model.imageControl === self, selection == image else { return false }
        return model.inspectedImage == image
    }

    func isOpen(_ image: Selection) -> Bool {
        opened == mountID && matches(image)
    }

    func present(_ show: Bool, for image: Selection, from keys: DataGridKeys? = nil) {
        guard matches(image), let window, DataGridKeys.available(self), !window.isMiniaturized,
              NSApp.keyWindow == nil || window.isKeyWindow,
              !window.isVisible || (window.isKeyWindow && NSApp.isActive),
              NSApp.modalWindow == nil, TourPresenter.current == nil,
              !bounds.intersection(visibleRect).isEmpty,
              !PageCover.isCovered(self, in: bounds.intersection(visibleRect)) else { return }
        if let text = window.firstResponder as? NSTextView, text.isEditable || text.hasMarkedText() { return }
        if let keys {
            guard wide, keys.model === model, keys.revision == image.cell.grid, keys.inspecting == nil,
                  keys.window === window, window.firstResponder === keys, DataGridKeys.available(keys),
                  !keys.bounds.intersection(keys.visibleRect).isEmpty,
                  !PageCover.isCovered(keys, in: keys.bounds.intersection(keys.visibleRect)) else { return }
        }
        opened = show ? mountID : nil
    }
}
