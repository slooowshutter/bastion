import SwiftUI

// Card A3011 (CONTRACTS-30.md 11.1). The numbers of Chief's screens on the
// phone: the tab, the strip above the message box, the level chip and its
// sheet, and the author of a prompt. In namespaces of their own, beside
// `PhoneTheme.Chief` of card A3000, so that no two cards write one name.

extension PhoneTheme {
    /// The Chief tab: its head, the rows of the threads and their states.
    enum ChiefTab {
        /// Chief's mark inside the accent square of the head.
        static let headMark: CGFloat = 18
        /// The mark beside "Chief" in the head of a thread.
        static let threadMark: CGFloat = 18
        static let threadMarkGap: CGFloat = 9
        /// "Opening Chief on charlot…", a refusal, an older host: the lines of a host with no threads.
        static let noteTop: CGFloat = 14
        static let noteGap: CGFloat = 12
        static let noteLine: CGFloat = 20
        static let retryHeight: CGFloat = 40
        static let retrySide: CGFloat = 18
        static let retrySize: CGFloat = 14.5
        /// The name of a Mac over its threads, when more than one Mac is paired.
        static let machineHeadSize: CGFloat = 12.5
        /// The tab with no thread: what Chief does, in three lines.
        static let emptyTop: CGFloat = 20
        static let emptyTitleSize: CGFloat = 17
        static let emptyTextTop: CGFloat = 6
        static let emptyStepsTop: CGFloat = 24
        static let emptyGap: CGFloat = 18
        static let emptyBox: CGFloat = 36
        static let emptyRadius: CGFloat = 10
        static let emptyIcon: CGFloat = 16
        static let emptyMark: CGFloat = 16
        static let emptyIconGap: CGFloat = 14
        static let emptySize: CGFloat = 14.5
        static let emptyLine: CGFloat = 20
    }

    /// The strip of what Chief does, above the message box (10.3 rules 1 to 3).
    enum ChiefStrip {
        /// One card of rows, as wide as the composer, this far above it.
        static let bottom: CGFloat = 8
        static let radius: CGFloat = 16
        static let inside: CGFloat = 14
        static let rowVertical: CGFloat = 11
        /// The column of the ring, the glyph of a draft, of a failure and of a plan.
        static let glyph: CGFloat = 30
        static let glyphIcon: CGFloat = 13
        static let glyphGap: CGFloat = 12
        /// The ring of a held action: its line, and the seconds inside it.
        static let ringLine: CGFloat = 2.5
        static let ringSize: CGFloat = 12
        static let placeSize: CGFloat = 13
        static let textSize: CGFloat = 14.5
        static let textLine: CGFloat = 20
        static let lineGap: CGFloat = 2
        static let failureSize: CGFloat = 13
        static let failureTop: CGFloat = 6
        /// The buttons: drawn this high, and 44 points under the finger.
        static let buttonHeight: CGFloat = 32
        static let buttonSide: CGFloat = 14
        static let buttonSize: CGFloat = 14
        static let buttonGap: CGFloat = 8
        static let buttonsTop: CGFloat = 10
        static let buttonGapToText: CGFloat = 10
        /// The strip never takes more than this share of the screen's height: past it, it scrolls.
        static let tallest: CGFloat = 0.42
        /// The line inside the composer while a draft is in it.
        static let editSize: CGFloat = 12.5
        static let editIcon: CGFloat = 11
        static let editGap: CGFloat = 6
        static let editTop: CGFloat = 10
        static let editClose: CGFloat = 11
    }

    /// The level chip of a chat's head, and the sheet that it opens (11.1 rule 5).
    enum Level {
        static let chipSize: CGFloat = 12
        static let chipMark: CGFloat = 10
        static let chipGap: CGFloat = 5
        static let chipSide: CGFloat = 8
        static let chipHeight: CGFloat = 22
        static let chipRadius: CGFloat = 7
        static let chipArrow: CGFloat = 8
        /// The chip on a line of its own under the branch: this far under it.
        static let chipTop: CGFloat = 4
        /// The mark on the row of a workspace that Chief steers or drafts for.
        static let rowMark: CGFloat = 12
        static let rowMarkGap: CGFloat = 6
        /// The crown fills the top two rows of its square: this far down, in sides, it sits on the middle of the name.
        static let rowMarkDrop: CGFloat = 1.0 / 8
        // The sheet.
        static let markBox: CGFloat = 34
        static let markInBox: CGFloat = 15
        static let markRadius: CGFloat = 9
        static let nameSize: CGFloat = 16
        static let meaningSize: CGFloat = 13.5
        static let meaningLine: CGFloat = 19
        static let check: CGFloat = 14
        static let rowVertical: CGFloat = 12
        static let rowGap: CGFloat = 12
        static let lineGap: CGFloat = 3
        static let takeBackIcon: CGFloat = 14
    }

    /// Who wrote a prompt (10.3 rule 4): the name over a bubble that is not the owner's.
    enum Author {
        static let nameSize: CGFloat = 12
        static let nameMark: CGFloat = 10
        static let nameIcon: CGFloat = 10.5
        static let nameGap: CGFloat = 5
        /// Between the name and the bubble.
        static let nameBottom: CGFloat = 6
        /// The first line of a voice message, over the rest.
        static let headSize: CGFloat = 12.5
        static let headLine: CGFloat = 17
        static let headBottom: CGFloat = 6
        /// Between the two parts of a voice message.
        static let partGap: CGFloat = 12
        /// "+ 3 more" of a wake that is folded.
        static let moreSize: CGFloat = 12.5
        static let moreTop: CGFloat = 8
        static let moreIcon: CGFloat = 9
        static let eventGap: CGFloat = 6
    }
}
