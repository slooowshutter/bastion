import AppKit
import BastionKit

/// The chat measures a row before it asks for its view. Using the same
/// geometry for both passes keeps wrapped text clear of the next row.
@MainActor
struct ChatMarkdownTable {
    private typealias Style = Theme.Chat
    private struct Cell {
        let value: NSAttributedString
        var frame: NSRect
    }

    private var cells: [[Cell]] = []
    private var heights: [CGFloat] = []
    let width: CGFloat
    let height: CGFloat

    init(header: [[InlineRun]], rows: [[[InlineRun]]], width: CGFloat, scale: CGFloat) {
        let count = max(1, header.count)
        let head = Theme.Font.ui(Style.tableHeaderSize * scale, .medium)
        let key = Theme.Font.ui(Style.tableTextSize * scale, .medium)
        let body = Theme.Font.ui(Style.tableTextSize * scale)
        let label = NSTextField(wrappingLabelWithString: "")
        var natural = [CGFloat](repeating: 0, count: count)
        for (index, row) in ([header] + rows).enumerated() {
            let isHeader = index == 0
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = (isHeader ? Style.tableHeaderLineHeight : Style.tableLineHeight) * scale
            var line: [Cell] = []
            for column in 0..<count {
                let text = column < row.count ? row[column].map(\.text).joined() : ""
                let font = isHeader ? head : column == 0 ? key : body
                let color: NSColor
                if isHeader { color = Theme.Color.soft }
                else if column == 0 { color = Theme.Color.text }
                else if count > 2 && column == count - 1 { color = Style.tableDetail }
                else { color = Theme.Color.body }
                let value = NSMutableAttributedString(string: text, attributes: [
                    .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
                ])
                // In a breadcrumb the final name distinguishes the row.
                if !isHeader, column == 0, let slash = text.range(of: " / ", options: .backwards) {
                    let prefix = NSRange(text.startIndex..<slash.upperBound, in: text)
                    value.addAttributes([.font: body, .foregroundColor: Theme.List.mute], range: prefix)
                }
                label.attributedStringValue = value
                let size = label.fittingSize
                natural[column] = max(natural[column], ceil(size.width))
                line.append(Cell(value: value, frame: NSRect(origin: .zero, size: size)))
            }
            cells.append(line)
        }

        let gaps = CGFloat(count - 1) * Style.tableColumnGap
        let widths = Self.columnWidths(natural, available: max(0, width - gaps), scale: scale)
        self.width = widths.reduce(gaps, +)
        for row in cells.indices {
            let top = row == 0 ? Style.tableHeaderTop : Style.tableCellPadding
            let bottom = row == 0 ? Style.tableHeaderBottom : Style.tableCellPadding
            var space = ceil((row == 0 ? Style.tableHeaderLineHeight : Style.tableLineHeight) * scale)
            var x: CGFloat = 0
            for column in widths.indices {
                let cell = cells[row][column]
                let bounds = NSRect(x: 0, y: 0, width: widths[column], height: .greatestFiniteMagnitude)
                var height = cell.frame.height
                if cell.frame.width > bounds.width {
                    label.attributedStringValue = cell.value
                    height = label.cell?.cellSize(forBounds: bounds).height ?? height
                }
                space = max(space, ceil(height))
                cells[row][column].frame = NSRect(x: x, y: 0, width: bounds.width, height: ceil(height))
                x += bounds.width + Style.tableColumnGap
            }
            for column in widths.indices {
                let extra = space - cells[row][column].frame.height
                cells[row][column].frame.origin.y = top + floor(extra / 2)
            }
            heights.append(top + space + bottom + Style.ruleHeight)
        }
        height = heights.reduce(0, +)
    }

    private static func columnWidths(_ natural: [CGFloat], available: CGFloat, scale: CGFloat) -> [CGFloat] {
        // Reserve room for row names across consecutive tables. Narrow columns
        // such as counts can stay small, leaving more room for prose.
        var widths = natural.map { min($0, ceil(Style.tableWrapWidth * scale)) }
        widths[0] = max(widths[0], min(Style.tableFirstColumnWidth, floor(available / CGFloat(widths.count))))
        var spare = available - widths.reduce(0, +)
        guard spare > 0 else { return widths }
        let demand = widths.indices.map { max(0, min(available, natural[$0]) - widths[$0]) }
        var remaining = demand.reduce(0, +)
        for column in widths.indices.dropLast() where remaining > 0 {
            var extra = floor(spare * demand[column] / remaining)
            if column == 0 { extra = min(extra, demand[column]) }
            widths[column] += extra
            spare -= extra
            remaining -= demand[column]
        }
        widths[widths.count - 1] += spare
        return widths
    }

    func addRows(to grid: NSView) {
        var top: CGFloat = 0
        for (index, line) in cells.enumerated() {
            let row = MarkdownRowView(frame: NSRect(x: 0, y: top, width: width, height: heights[index]))
            row.isHeader = index == 0
            grid.addSubview(row)
            for (column, cell) in line.enumerated() {
                let field = NSTextField(wrappingLabelWithString: "")
                field.attributedStringValue = cell.value
                field.frame = cell.frame
                let heading = cells[0][column].value.string
                if index > 0, !heading.isEmpty { field.setAccessibilityLabel(heading) }
                row.addSubview(field)
            }
            top += heights[index]
        }
    }
}

private final class MarkdownRowView: NSView {
    override var isFlipped: Bool { true }
    var isHeader = false
    private var hovered = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard !isHeader else { return }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        if hovered {
            Theme.Color.hoverWash.setFill()
            bounds.fill()
        }
        (isHeader ? Theme.Color.lineStrong : Theme.Color.line).setFill()
        let rule = Theme.Chat.ruleHeight
        NSRect(x: 0, y: bounds.maxY - rule, width: bounds.width, height: rule).fill()
    }
}
