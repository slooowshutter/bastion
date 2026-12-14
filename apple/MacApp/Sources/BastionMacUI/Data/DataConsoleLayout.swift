import SwiftUI

/// Keep both panes mounted when the split changes direction. Reparenting
/// the AppKit editor can interrupt undo, text selection and completion.
struct DataConsoleLayout<Query: View, Answer: View>: View {
    let sideBySide: Bool
    @ViewBuilder let query: () -> Query
    @ViewBuilder let answer: () -> Answer
    @State private var across: CGFloat = 0.5
    @State private var down: CGFloat = 0.5
    @State private var hovering = false
    @Namespace private var split

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let handle = DataLook.row / 2
            let minimumWidth = DataLook.inspector(size.width)
            let horizontal = sideBySide && size.width >= minimumWidth * 2 + handle
            let length = max(0, (horizontal ? size.width : size.height) - handle)
            let minimum = min(length / 2, horizontal ? minimumWidth : 100)
            let share = horizontal ? $across : $down
            let edge = min(length - minimum, max(minimum, length * share.wrappedValue))
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                query()
                    .frame(width: horizontal ? edge : size.width, height: horizontal ? size.height : edge)
                    .clipped()
                divider(horizontal: horizontal, handle: handle, length: length, minimum: minimum,
                        edge: edge, share: share)
                answer()
                    .frame(width: horizontal ? length - edge : size.width, height: horizontal ? size.height : length - edge,
                           alignment: .top)
                    .clipped()
            }
            .coordinateSpace(name: split)
        }
    }

    private func divider(horizontal: Bool, handle: CGFloat, length: CGFloat, minimum: CGFloat,
                         edge: CGFloat, share: Binding<CGFloat>) -> some View {
        func resize(_ position: CGFloat) {
            guard length > 0 else { return }
            share.wrappedValue = min(length - minimum, max(minimum, position)) / length
        }
        return Rectangle()
            .fill(hovering ? DataLook.soft : DataLook.line)
            .frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
            .frame(width: horizontal ? handle : nil, height: horizontal ? nil : handle)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(split)).onChanged { drag in
                resize((horizontal ? drag.location.x : drag.location.y) - handle / 2)
            })
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("data.console.divider")
            .accessibilityLabel("Resize the query and its answer")
            .accessibilityValue(horizontal ? "Side by side" : "Stacked")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: resize(edge + DataLook.row)
                case .decrement: resize(edge - DataLook.row)
                @unknown default: break
                }
            }
    }
}
