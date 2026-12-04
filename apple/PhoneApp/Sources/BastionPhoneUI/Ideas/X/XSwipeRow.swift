import SwiftUI

#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

// Card A1805 (CONTRACTS-18.md 11.5). A post's row swipes as in Mail: from
// the leading edge Read or Unread, which a full swipe does at once; from the
// trailing edge Category, a menu. The list is a scroll view, not a `List`,
// so the row draws its swipe itself.

private typealias C = PhoneTheme.Color
private typealias X = PhoneTheme.X

/// The corners of a row in its card: the first and the last are round.
private func xCardShape(first: Bool, last: Bool) -> UnevenRoundedRectangle {
    let radius = PhoneTheme.Metric.cardRadius
    return UnevenRoundedRectangle(
        topLeadingRadius: first ? radius : 0, bottomLeadingRadius: last ? radius : 0, bottomTrailingRadius: last ? radius : 0,
        topTrailingRadius: first ? radius : 0, style: .continuous)
}

/// The face of a post's row, the part that slides: the fill of the card,
/// pressed or not, with square edges, so that it slides as one piece; the
/// row clips it to the card's corners (`XSwipeRow`), and keeps the line
/// above it and the margins in place, as `PhoneCardRowStyle` draws them for
/// the other rows.
struct XCardFaceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, PhoneTheme.Metric.cardInside)
            .background(configuration.isPressed ? C.hover : C.surface)
            .contentShape(Rectangle())
    }
}

struct XSwipeRow<Content: View>: View {
    var row: XPostRow
    var first: Bool
    var last: Bool
    /// Where the line above the row starts, past the badge.
    var inset: CGFloat
    var categories: [PhoneXCategory]
    /// The post whose row is open: one at a time.
    @Binding var open: String?
    var mark: @MainActor (XMark) -> Void
    var newCategory: @MainActor () -> Void
    @ViewBuilder var content: Content

    /// How far the face moved: right shows the leading action, left the trailing one.
    @State private var offset: CGFloat = 0
    /// Where the face stood when the finger came down.
    @State private var start: CGFloat?
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var leading: XSwipeAction { .leading(row) }

    /// Past this, the leading action is done when the finger lifts.
    private var full: Bool { offset > max(X.swipeButton * 1.6, width * X.swipeFull) }

    var body: some View {
        content
            .offset(x: offset)
            .overlay {
                // An open row closes at a tap on its face, and opens no post.
                if offset != 0 {
                    Color.clear
                        .contentShape(Rectangle())
                        .offset(x: offset)
                        .onTapGesture { settle(0) }
                }
            }
            .background {
                HStack(spacing: 0) {
                    if offset > 0 { leadingAction }
                    Spacer(minLength: 0)
                    if offset < 0 { trailingAction }
                }
            }
            .clipShape(xCardShape(first: first, last: last))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .modifier(XSwipeGesture(changed: dragged, ended: lifted, cancelled: cancelled))
            .sensoryFeedback(.impact(weight: .medium), trigger: full) { _, now in now }
            .onChange(of: open) { _, now in
                if now != row.id, offset != 0 { settle(0) }
            }
            .overlay(alignment: .top) {
                if !first { PhoneHairline().padding(.leading, PhoneTheme.Metric.cardInside + inset) }
            }
            .padding(.horizontal, PhoneTheme.Metric.side)
    }

    /// Read or Unread, under the face at its left: its words follow the face
    /// once a full swipe would do it.
    private var leadingAction: some View {
        Button {
            if let action = leading.mark { mark(action) }
            settle(0)
        } label: {
            // The words keep their width: the face hides what the swipe has not shown yet.
            label(leading)
                .frame(width: max(offset, 0), alignment: full ? .trailing : .leading)
                .frame(maxHeight: .infinity)
                .background(C.accent)
                .animation(.easeOut(duration: 0.15), value: full)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityIdentifier("post.\(row.id).swipe.read")
    }

    /// Category, under the face at its right: a menu of the categories.
    private var trailingAction: some View {
        Menu {
            XCategoryItems(
                current: row.category, categories: categories,
                choose: { category in
                    mark(.category(category))
                    settle(0)
                },
                new: {
                    newCategory()
                    settle(0)
                })
        } label: {
            label(.trailing)
                .frame(width: max(-offset, 0), alignment: .leading)
                .frame(maxHeight: .infinity)
                .background(C.blue)
        }
        .menuStyle(.button)
        .buttonStyle(PhonePlainStyle())
        .accessibilityIdentifier("post.\(row.id).swipe.category")
    }

    private func label(_ action: XSwipeAction) -> some View {
        VStack(spacing: X.swipeLabelGap) {
            Image(systemName: action.symbol)
                .phoneFont(X.swipeIcon, .semibold)
            Text(action.title)
                .phoneFont(X.swipeSize, .semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(C.bg)
        .frame(width: X.swipeButton)
    }

    // MARK: The finger

    private func dragged(_ translation: CGFloat) {
        if start == nil {
            start = offset
            // Another row open closes: one at a time.
            open = row.id
        }
        let wanted = (start ?? 0) + translation
        if wanted >= 0 {
            offset = min(wanted, width)
        } else {
            // Past its button the trailing edge only gives a little, as in Mail.
            let past = min(0, wanted + X.swipeButton)
            offset = max(wanted, -X.swipeButton) + past * X.swipeGive
        }
    }

    private func lifted(_ translation: CGFloat, _ velocity: CGFloat) {
        defer { start = nil }
        if full {
            if let action = leading.mark { mark(action) }
            settle(0)
            return
        }
        // Where a flick would take the face: a quick short swipe still opens.
        let projected = offset + velocity * X.swipeFlick
        if offset > 0 {
            settle(projected > X.swipeButton / 2 ? X.swipeButton : 0)
        } else if offset < 0 {
            settle(projected < -X.swipeButton / 2 ? -X.swipeButton : 0)
        }
    }

    private func cancelled() {
        start = nil
        settle(0)
    }

    private func settle(_ target: CGFloat) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.32, bounce: 0.12)) { offset = target }
        if target != 0 {
            open = row.id
        } else if open == row.id {
            open = nil
        }
    }
}

/// A sideways drag on a row, and only that: a drag up or down scrolls the
/// list. `changed` gets the move so far; `ended` the move and its speed.
private struct XSwipeGesture: ViewModifier {
    var changed: @MainActor (CGFloat) -> Void
    var ended: @MainActor (_ translation: CGFloat, _ velocity: CGFloat) -> Void
    var cancelled: @MainActor () -> Void

    /// Set by the first move of a drag: sideways or not.
    @State private var sideways: Bool?

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            content.gesture(XSidewaysPanGesture(changed: changed, ended: ended, cancelled: cancelled))
        } else {
            content.simultaneousGesture(drag)
        }
        #else
        content.simultaneousGesture(drag)
        #endif
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: X.swipeStart)
            .onChanged { value in
                if sideways == nil { sideways = abs(value.translation.width) > abs(value.translation.height) }
                if sideways == true { changed(value.translation.width) }
            }
            .onEnded { value in
                if sideways == true { ended(value.translation.width, value.velocity.width) }
                sideways = nil
            }
    }
}

#if os(iOS)
/// A pan that starts only sideways. The list waits for it to fail before it
/// scrolls, and a move up or down fails it at once: a swipe never moves the
/// list, and a scroll never opens a row.
final class XSidewaysPan: UIPanGestureRecognizer {
    private var start: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if start == nil { start = touches.first?.location(in: view) }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let start, let point = touches.first?.location(in: view) {
            let dx = abs(point.x - start.x)
            let dy = abs(point.y - start.y)
            if max(dx, dy) >= PhoneTheme.X.swipeDecide, dy > dx {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        start = nil
    }

    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer && other.view is UIScrollView
    }
}

@available(iOS 18.0, *)
private struct XSidewaysPanGesture: UIGestureRecognizerRepresentable {
    var changed: @MainActor (CGFloat) -> Void
    var ended: @MainActor (_ translation: CGFloat, _ velocity: CGFloat) -> Void
    var cancelled: @MainActor () -> Void

    func makeUIGestureRecognizer(context: Context) -> XSidewaysPan { XSidewaysPan() }

    func handleUIGestureRecognizerAction(_ recognizer: XSidewaysPan, context: Context) {
        let moved = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed: changed(moved)
        case .ended: ended(moved, recognizer.velocity(in: recognizer.view).x)
        case .cancelled: cancelled()
        default: break
        }
    }
}
#endif
