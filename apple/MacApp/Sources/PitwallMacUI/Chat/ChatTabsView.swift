import AppKit
import PitwallKit

// Card A22. The chat tabs in the center of the header: one pill for each
// chat of the workspace, with the state dot of its agent, and "+". Every
// size, font and color is in `Theme.Chat` and `Theme.Color`.

/// One chat of the workspace, as a tab.
public struct ChatTab: Equatable, Sendable, Identifiable {
    /// The `chat_id`.
    public var id: String
    /// `Chat.title`. Empty: the tab shows "New chat".
    public var title: String
    /// From `AgentDot.of(chat:seenSeq:lastTurnFailed:)`.
    public var dot: AgentDot

    public init(id: String, title: String, dot: AgentDot) {
        self.id = id
        self.title = title
        self.dot = dot
    }
}

/// What the owner did in the tabs.
public enum ChatTabsAction: Equatable, Sendable {
    /// A click on a tab.
    case select(String)
    /// A click on "+".
    case new
    /// A double click on a tab: its owner shows a field for the new title.
    case rename(String)
}

/// The identifiers of the views of the tabs: `view.identifier?.rawValue`.
public enum ChatTabsID {
    /// The pill of a tab: an `NSControl`.
    public static func tab(_ id: String) -> String { "chatTabs.tab.\(id)" }
    /// The title of a tab: an `NSTextField` that is a label.
    public static func title(_ id: String) -> String { "chatTabs.title.\(id)" }
    /// The state dot of a tab.
    public static func dot(_ id: String) -> String { "chatTabs.dot.\(id)" }
    /// "+": an `NSControl`.
    public static let add = "chatTabs.new"
}

/// The chat tabs.
///
/// The view is "dumb": a click sends an action through `onAction` and
/// changes nothing. Its owner (card A23) sets the new `tabs` and
/// `selectedID`. The view draws nothing behind itself: the header shows
/// through. It lays out with no window on the screen.
///
/// A label of one line is as wide as its `fittingSize`: its
/// `intrinsicContentSize` is some points too narrow, and the text is then cut.
///
/// **The layout.** The tabs are in one row from the left edge, in the
/// order of `tabs`, `tabGap` apart, centered in the height of the view.
/// `tabGap` after the last tab comes "+". When the view is narrower than
/// `fittingWidth`, "+" stays at the right edge of the view, and the tabs
/// scroll sideways in the space at its left (`tabGap` before "+"), with no
/// scroller shown. After each change of `tabs`, of `selectedID` or of the
/// size, the selected tab is scrolled into that space, whole.
///
/// **A tab** is a control with the identifier `ChatTabsID.tab(id)`:
/// `tabHeight` high, round at both ends (`tabRadius`), with `tabPaddingX`
/// at each side. Inside it: the title, a label with the identifier
/// `ChatTabsID.title(id)` in `Theme.Font.ui(tabTitleSize)`, on one line, at
/// most `tabTitleMaxWidth` wide, cut with "…" at its end
/// (`lineBreakMode` `.byTruncatingTail`). An empty title shows "New chat".
/// Then, when `dot` is not `.idle`: `tabInnerGap` and the state dot, a
/// round view of `tabDot` with the identifier `ChatTabsID.dot(id)`. Its
/// layer has the color as `backgroundColor`: `.needsYou` `orange`,
/// `.working` `amber`, `.error` `del`, `.unread` `blue`. A `.working` dot
/// pulses as the working dot of the rail does (`RailRowButton` in
/// `Shell/ShellControls.swift`): a `CABasicAnimation` of the opacity of its
/// layer from 1 to 0.35 in 0.8 seconds, with `autoreverses` and no end,
/// under the key "pulse". The tooltip of the dot is `dot.label`. An `.idle`
/// tab has no dot view.
///
/// The selected tab has `raised` behind it and its title in `text`. Every
/// other tab has nothing behind it and its title in `mute`, and in `text`
/// while the pointer is over it.
///
/// A click on a tab sends `.select(id)`, also on the selected one. A
/// double click sends `.rename(id)` after the `.select(id)` of its first
/// click: the tab overrides `mouseDown(with:)`, and for an event with a
/// `clickCount` of 2 it sends `.rename(id)` and returns without calling
/// `super`.
///
/// **"+"** is a control with the identifier `ChatTabsID.add`: round,
/// `tabAddButton` wide, with the SF Symbol `plus` of `tabAddIcon` in
/// `mute`, and `Theme.Color.hoverWash` behind it while the pointer is over
/// it. Its tooltip is "New chat". A click sends `.new`.
@MainActor
public final class ChatTabsView: NSView {
    /// The chats of the workspace, in their order.
    public var tabs: [ChatTab] {
        get { notBuilt("A22") }
        set { notBuilt("A22") }
    }

    /// The `id` of the tab of the chat that is shown. `nil`, or an ID that
    /// no tab has: no tab is selected.
    public var selectedID: String? {
        get { notBuilt("A22") }
        set { notBuilt("A22") }
    }

    public var onAction: (@MainActor (ChatTabsAction) -> Void)?

    public init(tabs: [ChatTab], selectedID: String?) {
        notBuilt("A22")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ChatTabsView is made in code")
    }

    /// The width that shows every tab and "+" with nothing scrolled: the
    /// right edge of "+" in the layout above. The header centers a view of
    /// this width, or a narrower one when it has less room.
    /// `intrinsicContentSize` is this width and `Theme.Chat.tabHeight`.
    public var fittingWidth: CGFloat { notBuilt("A22") }
}
