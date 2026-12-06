import AppKit
import BastionKit

// Card A3002 (CONTRACTS-30.md 10.3). The lengths of what Chief adds to a
// chat: the strip above the message box, the head of a prompt that the
// owner did not write, the fold of a wake, and the level chip with its
// menu. Each one is taken from a part of the chat that exists, so the new
// views sit in the chat as if they had always been there: a row of the
// strip is a row of the queue above the box (`Theme.Chat.queue…`) grown to
// two lines, its buttons are the buttons under a notice
// (`Theme.Chat.noticeButton…`), the chip is the stage's line
// (`Theme.Stage`) and its menu the stage's popover (`StatusBarLook.menu…`).

extension Theme {
    enum ChiefChat {
        // MARK: The strip

        /// A row: two lines (what and where, then the text), 50 high, as
        /// the queue's row with a second line.
        static let rowHeight: CGFloat = 50
        /// Between two rows, and between the last one and what is under it: the queue's.
        static let rowGap: CGFloat = Theme.Chat.queueGap
        static let bottom: CGFloat = Theme.Chat.queueBottom
        /// The strip shows this many rows, then scrolls.
        static let rowsShown = 4
        /// A strip that scrolls fades over its top edge while rows are hidden above it.
        static let fade: CGFloat = 14
        static let rowPaddingX: CGFloat = 12
        /// The slot at a row's left (the ring, the mark, the sign of a failure), and the gap after it.
        static let lead: CGFloat = 18
        static let leadGap: CGFloat = 10
        /// The mark of a draft and of a plan in that slot.
        static let markSize: CGFloat = 12
        /// The ring of a held action: its line, in the slot.
        static let ringLine: CGFloat = 2
        /// The first line (what, in medium, then where), and the text under it.
        static let headSize: CGFloat = 12
        static let headLine: CGFloat = 16
        static let textSize: CGFloat = 13
        static let textLine: CGFloat = 18
        /// Between the words and the buttons, and between two buttons.
        static let buttonsGap: CGFloat = 12
        static let buttonGap: CGFloat = 6
        /// A button: a notice's, 26 high.
        static let buttonHeight: CGFloat = Theme.Chat.noticeButtonHeight
        static let buttonRadius: CGFloat = Theme.Chat.noticeButtonRadius
        static let buttonPaddingX: CGFloat = 11
        static let buttonSize: CGFloat = Theme.Chat.noticeButtonSize
        /// The ring and the words of a held action change this often while it runs, in seconds.
        static let tick: TimeInterval = 1.0 / 20

        // MARK: Who wrote a prompt

        /// The line above a bubble that the owner did not write: Chief's
        /// mark or a sign, and the author's name, at the bubble's right.
        static let authorLine: CGFloat = 18
        static let authorGap: CGFloat = 4
        static let authorSize: CGFloat = 12
        static let authorIcon: CGFloat = 11
        static let authorIconGap: CGFloat = 6
        /// A bubble that the owner did not write: the ground, a ring of 1
        /// around it, and for Chief the accent at these strengths.
        static let chiefFill: CGFloat = 0.07
        static let chiefRing: CGFloat = 0.32
        /// The head of a voice message, smaller than the text.
        static let voiceHeadSize: CGFloat = 12
        /// The bar of the voice agent's reading, at this share of the accent; the owner's own words have it whole.
        static let voiceReadingBar: CGFloat = 0.4
        /// The line that opens and closes a wake, under its events.
        static let foldLine: CGFloat = 20
        static let foldTop: CGFloat = 4
        static let foldSize: CGFloat = 12
        static let foldChevron: CGFloat = 8

        // MARK: The level chip

        /// On the stage's row, right of it: the stage line's height and padding.
        static let chipHeight: CGFloat = Theme.Stage.lineHeight
        static let chipPaddingX: CGFloat = Theme.Stage.linePaddingX
        static let chipRadius: CGFloat = Theme.Stage.lineRadius
        static let chipMark: CGFloat = 12
        static let chipGap: CGFloat = 6
        /// Between the stage line and the chip.
        static let chipLeftGap: CGFloat = 12
        /// The menu, a little wider than the stage's popover holds: each level has one line of meaning.
        static let menuWidth: CGFloat = 360
        static let menuMark: CGFloat = 14
    }
}

/// The colors of the tones of a plan (`PlanTone`), as the Mac draws them.
enum ChiefChatColors {
    @MainActor static func tone(_ tone: PlanTone) -> NSColor {
        switch tone {
        case .quiet: Theme.Color.soft
        case .working, .inReview: Theme.style.accent.color()
        case .needsYou: Theme.Color.amber
        case .done: Theme.Color.add
        case .failed: Theme.Color.del
        }
    }

    /// The accent of the theme: Chief's color.
    @MainActor static var accent: NSColor { Theme.style.accent.color() }
}
