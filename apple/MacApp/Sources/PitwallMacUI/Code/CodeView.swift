import AppKit
import PitwallKit

// Card A26b. The code view of the app (PLAN.md B18): an `NSTextView` with
// line numbers, the colors of `Theme.Code` from `SyntaxRules`, "find" and
// "go to line". The peek (card A25b) shows it read-only, the editor (card
// A26c) lets the owner write in it. CONTRACTS-6.md 3.6.

/// What the owner did in a code view.
public enum CodeViewAction: Equatable, Sendable {
    /// The text changed by the hand of the owner (a key, a paste, a cut,
    /// an undo). The owner of the view reads `text`.
    case textChanged
    /// cmd-S, in a view that can be edited.
    case save
}

/// The identifiers of the views of a code view.
public enum CodeViewID {
    /// The `NSTextView` with the code.
    public static let text = "code.text"
    /// The column of the line numbers.
    public static let gutter = "code.gutter"
    /// The bar of "find", its text field, its count ("2 of 7"), and its
    /// three buttons.
    public static let findBar = "code.find"
    public static let findField = "code.find.field"
    public static let findCount = "code.find.count"
    public static let findPrevious = "code.find.previous"
    public static let findNext = "code.find.next"
    public static let findClose = "code.find.close"
    /// The bar of "go to line" and its text field.
    public static let lineBar = "code.line"
    public static let lineField = "code.line.field"
}

/// A code view.
///
/// **The parts.** The view fills its bounds with `Theme.Color.bg` and holds
/// a scroll view (both scrollers, of the overlay style, no border). The
/// document of the scroll view is an `NSTextView` (a subclass, for the
/// keys) with the identifier `CodeViewID.text`:
/// - plain text only (`isRichText` false), no background of its own, undo
///   allowed, and none of the helpers of AppKit that change what is typed:
///   no automatic quotes, dashes, text replacement, spelling correction,
///   link detection or data detection;
/// - `Theme.Font.mono(Theme.Code.size)` in `Theme.Code.fg`, every line
///   `Theme.Code.lineHeight` high (the minimum and the maximum line height
///   of the paragraph style), tab stops every `Theme.Code.tabColumns`
///   columns of that font;
/// - lines never wrap: the text container is as wide as the longest line,
///   and the view scrolls sideways;
/// - a line fragment padding of 0, and around the text
///   `Theme.Code.paddingTop` above, `paddingBottom` under and
///   `paddingRight` at the right;
/// - a white insertion point (`Theme.Color.text`), and a selection in
///   white at 18 percent.
///
/// **The gutter** is at the left of the scroll view and does not scroll
/// sideways: a view (an `NSRulerView` of the scroll view, or a view beside
/// the clip view) with the identifier `CodeViewID.gutter`,
/// `Theme.Code.gutterWidth` wide, on `bg`. It draws the number of each
/// line that is on the screen, beside the first row of that line, right
/// aligned with `Theme.Code.gutterPaddingRight` to the code, in the font
/// of the code: `Theme.Code.gutter`, and `Theme.Code.gutterActive` for the
/// line of the cursor. A line is what ends at "\n"; an empty text has the
/// line 1; a text that ends with "\n" has one more, empty, line. The
/// gutter draws again when the text, the scroll place or the cursor changes.
///
/// **The line of the cursor** has `Theme.Code.activeLine` behind it, over
/// the whole width of the text, while the selection is empty.
///
/// **The colors.** After every change of the text and of `language`, the
/// view asks `SyntaxRules.spans(text, language:)` and sets the foreground
/// color of the whole text: `Theme.Code.fg`, and for each span the color of
/// `color(of:)`. It does this before the change returns to its caller (no
/// timer), inside one `beginEditing` and `endEditing` of the text storage,
/// and it is not an undo step and sends no action.
///
/// **Keys** go through `handleKey` first.
///
/// **Find.** A bar with the identifier `CodeViewID.findBar` at the top
/// right of the view, `Theme.Code.barInset` from the top and from the
/// right, over the code: `barWidth` by `barHeight`, `raised`, corners of
/// `barRadius`, a border of 1 in `lineStrong`. From the left, with
/// `barPaddingX` at the sides and `barGap` between the parts: a text field
/// (`CodeViewID.findField`, no border, no background, no focus ring,
/// `Theme.Font.ui(barTextSize)` in `text`, the placeholder "Find"), the
/// count (`CodeViewID.findCount`, `Theme.Font.ui(barMetaSize)`, `mute`),
/// and three buttons with the SF Symbols `chevron.up`
/// (`CodeViewID.findPrevious`), `chevron.down` (`CodeViewID.findNext`) and
/// `xmark` (`CodeViewID.findClose`), in `soft`. The bar is hidden until
/// `openFind()`.
/// - The matches are the places of the text of the field in the code,
///   with no regard to case, taken from the start, never overlapping. An
///   empty field has no match.
/// - Each change of the field (by its notification and by its action, as
///   in every field of part 6) searches again and makes the first match at
///   or after the cursor the current one (with none after it: the first of
///   the text).
/// - Every match has `Theme.Code.findMatch` behind it (a temporary
///   attribute of the layout manager: it is no change of the text). The
///   current match is also the selection of the text view and is scrolled
///   into the view.
/// - The count reads "<n> of <count>" (the current match from 1), "No
///   results" for a field with text and no match, and nothing for an
///   empty field.
/// - Return in the field and the button `findNext` go to the next match,
///   Shift+Return and `findPrevious` to the one before; both go around the
///   ends. With no match they do nothing.
/// - `closeFind()` (the button `findClose`, and Escape) hides the bar,
///   removes the backgrounds and gives the keyboard back to the code.
///
/// **Go to line.** A bar with the identifier `CodeViewID.lineBar` at the
/// same place and of the same look, with one text field
/// (`CodeViewID.lineField`, the placeholder "Go to line"). Return in the
/// field calls `goToLine` with its text and, when that answers true, hides
/// the bar and gives the keyboard back to the code. Escape hides it. Only
/// one of the two bars shows at a time.
///
/// The view lays out with no window on the screen, and a test reads and
/// drives it with no key window.
@MainActor
public final class CodeView: NSView {
    /// The whole text. Setting it replaces the text, empties the undo
    /// stack, puts the cursor at the start, scrolls to the top, closes no
    /// bar, and sends no action. Setting the text that the view has
    /// already changes nothing (the cursor and the scroll place stay).
    public var text: String {
        get { notBuilt("A26b") }
        set { notBuilt("A26b") }
    }

    /// The language of the colors. `nil`: one color.
    public var language: CodeLanguage? {
        get { notBuilt("A26b") }
        set { notBuilt("A26b") }
    }

    /// False: the owner can select and copy, and cannot change the text.
    /// cmd-S then sends nothing.
    public var isEditable: Bool {
        get { notBuilt("A26b") }
        set { notBuilt("A26b") }
    }

    public var onAction: (@MainActor (CodeViewAction) -> Void)?

    /// An empty view that can be edited, with no language.
    public init() {
        notBuilt("A26b")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("CodeView is made in code")
    }

    /// The color of a span: `Theme.Code.comment`, `.keyword`, `.string`
    /// or `.number`.
    public static func color(of color: CodeColor) -> NSColor {
        notBuilt("A26b")
    }

    /// The count of lines: 1 for an empty text, and one more for each "\n".
    public var lineCount: Int { notBuilt("A26b") }

    /// The line of the cursor (of the start of the selection), from 1.
    public var cursorLine: Int { notBuilt("A26b") }

    /// The foreground color of the character at this place (in UTF-16
    /// units) of the text, as the text storage has it. `nil` outside the
    /// text. A test reads the colors with it.
    public func textColor(at offset: Int) -> NSColor? {
        notBuilt("A26b")
    }

    /// Puts the cursor at the start of a line (from 1; a number outside
    /// the text counts as the nearest line) and scrolls so that the line
    /// is in the middle of the view. With `flash`, `Theme.Code.flash` is
    /// behind the line and fades out in 1.2 seconds (the peek calls it for
    /// a line of a diff).
    public func show(line: Int, flash: Bool) {
        notBuilt("A26b")
    }

    /// A key that goes to the text view. The text view calls it first in
    /// `keyDown(with:)` and in `performKeyEquivalent(with:)`, and passes
    /// the event on to `super` only when the answer is false. A test calls
    /// it with an event that it made. With exactly the Command key held
    /// (and Shift only where it is named), by `charactersIgnoringModifiers`
    /// in lower case:
    /// - "f": `openFind()`. True.
    /// - "l": `openGoToLine()`. True.
    /// - "g": the next match; with Shift the one before. True.
    /// - "s": in a view that can be edited, sends `.save`. True in both cases.
    ///
    /// Escape (the key code 53) with a bar open: closes it. True. Every
    /// other key, and Escape with no bar: false.
    public func handleKey(_ event: NSEvent) -> Bool {
        notBuilt("A26b")
    }

    /// Shows the bar of "find", with the keyboard in its field and the
    /// text of the field selected. A selection of the code on one line
    /// becomes the text of the field.
    public func openFind() {
        notBuilt("A26b")
    }

    /// Hides the bar of "find" (see the type).
    public func closeFind() {
        notBuilt("A26b")
    }

    /// The matches of the bar of "find", in the order of the text. Empty
    /// while the bar is hidden.
    public var findMatches: [NSRange] { notBuilt("A26b") }

    /// The place of the current match in `findMatches`. `nil`: none.
    public var currentMatch: Int? { notBuilt("A26b") }

    /// Shows the bar of "go to line", with the keyboard in its field.
    public func openGoToLine() {
        notBuilt("A26b")
    }

    /// Goes to the line that `input` names: a whole number in decimal
    /// digits, with white space around it allowed. A number below 1 goes
    /// to line 1, one above `lineCount` to the last line, as
    /// `show(line:flash:)` with no flash. Any other text: false, and
    /// nothing moves.
    public func goToLine(_ input: String) -> Bool {
        notBuilt("A26b")
    }
}
