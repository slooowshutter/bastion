import SwiftUI

/// Keep both panes mounted when the split changes direction. Reparenting
/// the AppKit editor can interrupt undo, text selection and completion.
struct DataConsoleLayout<Query: View, Answer: View>: View {
    let sideBySide: Bool
    var notebook = false
    var folded = false
    @Binding var sizes: DataConsoleSplit
    @ViewBuilder let query: () -> Query
    @ViewBuilder let answer: () -> Answer
    @State private var hovering = false
    @GestureState private var dragged: CGFloat? = nil
    @Namespace private var split

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let handle = DataLook.row / 2
            let minimumWidth = DataLook.inspector(size.width)
            let horizontal = sideBySide && !notebook && !folded && size.width >= minimumWidth * 2 + handle
            let length = max(0, (horizontal ? size.width : size.height) - handle)
            let minimum = min(length / 2, horizontal ? minimumWidth : 100)
            let edge = sizes.edge(horizontal: horizontal, length: length, minimum: minimum, position: dragged)
            let layout = notebook ? AnyLayout(NotebookStack())
                : horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                query()
                    .frame(width: horizontal ? edge : size.width, height: horizontal || folded ? size.height : edge)
                    .clipped()
                divider(horizontal: horizontal, handle: handle, length: length, minimum: minimum, edge: edge)
                    .consoleFolded(folded)
                answer()
                    .frame(width: horizontal ? length - edge : size.width, height: horizontal ? size.height : length - edge,
                           alignment: .top)
                    .consoleFolded(folded)
            }
            .coordinateSpace(name: split)
        }
    }

    private func divider(horizontal: Bool, handle: CGFloat, length: CGFloat, minimum: CGFloat, edge: CGFloat) -> some View {
        func position(_ point: CGPoint) -> CGFloat {
            let y = notebook ? length + handle - point.y : point.y
            return (horizontal ? point.x : y) - handle / 2
        }
        func resize(_ position: CGFloat) {
            sizes.resize(horizontal: horizontal, position: position, length: length, minimum: minimum)
        }
        return Rectangle()
            .fill(hovering ? DataLook.soft : DataLook.line)
            .frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
            .frame(width: horizontal ? handle : nil, height: horizontal ? nil : handle)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(split))
                .updating($dragged) { drag, edge, _ in edge = position(drag.location) }
                .onEnded { resize(position($0.location)) })
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("data.console.divider")
            .accessibilityLabel("Resize the query and its answer")
            .accessibilityValue(notebook ? "Notebook" : horizontal ? "Side by side" : "Stacked")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: resize(edge + DataLook.row)
                case .decrement: resize(edge - DataLook.row)
                @unknown default: break
                }
            }
    }
}

private extension View {
    // Keep the result at its split size so folding doesn't reset the grid's scroll position.
    func consoleFolded(_ folded: Bool) -> some View {
        frame(height: folded ? 0 : nil, alignment: .top)
            .clipped()
            .disabled(folded)
            .allowsHitTesting(!folded)
            .accessibilityHidden(folded)
    }
}

/// Place the same three fixed-size panes in reverse order without reparenting the editor.
private struct NotebookStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.reduce(.zero) { size, child in
            let cell = child.sizeThatFits(proposal)
            return CGSize(width: max(size.width, cell.width), height: size.height + cell.height)
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for child in subviews.reversed() {
            let size = child.sizeThatFits(proposal)
            child.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            y += size.height
        }
    }
}
