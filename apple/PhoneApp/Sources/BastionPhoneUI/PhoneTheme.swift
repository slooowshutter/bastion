import BastionKit
import os
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Select the palette before creating the first view. Embedded Drawer clients retain their original colors.
extension PhoneRoot {
    public static func useStudioAppearance() {
        PhoneTheme.studio.withLock { $0 = true }
    }
}

enum PhoneTheme {
    fileprivate static let studio = OSAllocatedUnfairLock(initialState: false)

    enum Color {
        private static func surfacePair(_ light: UInt32, _ dark: UInt32, paper: UInt32, studio: UInt32) -> SwiftUI.Color {
            PhoneTheme.studio.withLock { $0 } ? pair(paper, studio) : pair(light, dark)
        }

        /// The screen, behind everything.
        static let bg = surfacePair(0xFAF9F5, 0x262624, paper: 0xFFFEFA, studio: 0x181615)
        /// The drawer, a step darker than the screen.
        static let drawer = surfacePair(0xF1EEE6, 0x1C1B19, paper: 0xEEEFEA, studio: 0x201E1C)
        /// Cards, the composer, sheets.
        static let surface = surfacePair(0xFFFFFF, 0x30302E, paper: 0xFFFFFF, studio: 0x252220)
        /// Sunk fields and the grouped background of a sheet.
        static let sunk = surfacePair(0xF0EDE5, 0x1F1E1C, paper: 0xF6F7F3, studio: 0x1E1C1A)
        /// Pills, the row in front, the owner's bubble.
        static let raised = surfacePair(0xECE7DD, 0x141413, paper: 0xE7EFEB, studio: 0x302925)
        /// Under the finger, and the key that is on.
        static let hover = surfacePair(0xE9E7E1, 0x3A3936, paper: 0xD7E3DB, studio: 0x35312E)
        /// The ink at 8 percent: every thin line.
        static let line = pair(0x1F1E1B, 0xF5F3EE, light: 0.08, dark: 0.08)
        /// The same at 14 percent.
        static let lineStrong = pair(0x1F1E1B, 0xF5F3EE, light: 0.14, dark: 0.14)
        static let text = surfacePair(0x1F1E1B, 0xF5F3EE, paper: 0x212B28, studio: 0xF0EEEC)
        /// What sits on `text` when `text` is a fill (the dark Allow button).
        static let onText = surfacePair(0xFFFFFF, 0x1F1E1C, paper: 0xFFFEFA, studio: 0x181615)
        static let body = surfacePair(0x3D3A35, 0xDEDAD2, paper: 0x384A43, studio: 0xE1DCD8)
        static let soft = surfacePair(0x74706A, 0xA29E96, paper: 0x56645D, studio: 0xC3BEBA)
        static let mute = surfacePair(0x8C877E, 0x86827A, paper: 0x65706B, studio: 0xA39D98)
        static let faint = surfacePair(0xA9A49B, 0x6F6B64, paper: 0x6F7973, studio: 0x9B9590)
        /// The active control and link color.
        static let accent = surfacePair(0xC96442, 0xD97757, paper: 0x28715C, studio: 0xE6B490)
        /// The fill behind an accent icon.
        static let accentSoft = accent.opacity(0.13)
        /// The sand of the Talk button, and its ink.
        static let sand = pair(0xE9DCC2, 0x4A4033)
        static let sandInk = pair(0x3B3226, 0xF2E6CF)
        static let add = surfacePair(0x2F8F55, 0x5FBF83, paper: 0x1B7355, studio: 0x81D6A5)
        static let del = surfacePair(0xC2453A, 0xEC7B6D, paper: 0xB24739, studio: 0xF49389)
        /// The states of an agent (working, needs you, unread).
        static let amber = surfacePair(0xD49A1A, 0xE3B040, paper: 0x915E11, studio: 0xE8BB75)
        static let orange = pair(0xD9622B, 0xE8834F)
        static let blue = surfacePair(0x3A78DC, 0x6FA3F5, paper: 0x2B6591, studio: 0x95BBEE)
        /// A merged pull request.
        static let merged = pair(0x8250DF, 0xA57FF0)
        /// The placeholder of the composer.
        static let placeholder = surfacePair(0xA9A49B, 0x77736B, paper: 0x65706B, studio: 0xA39D98)
        /// Inline code in the text of the agent.
        static let codeWash = pair(0xEEEAE1, 0xF5F3EE, light: 1, dark: 0.08)
        /// The line under a file link.
        static let linkLine = pair(0x1F1E1B, 0xF5F3EE, light: 0.35, dark: 0.35)
        /// The border of the approval card.
        static let approvalBorder = pair(0xD9622B, 0xE8834F, light: 0.45, dark: 0.45)
        /// The fill of the approval card: a warm card.
        static let approvalFill = pair(0xFFFAF6, 0x332C27)
        /// Over the screen while the drawer or a sheet is open.
        static let scrim = pair(0x1F1E1B, 0x000000, light: 0.35, dark: 0.5)
        /// The toast at the bottom, dark in both modes.
        static let toast = pair(0x2A2925, 0x3B3A37)
    }

    /// The color of a machine (SHEET.md, "Machines").
    enum Machine {
        static let home = hex(0x4ade80)
        static let work = hex(0xf59e0b)
    }

    // MARK: Sizes of every screen

    enum Metric {
        /// The side margin of the content.
        static let side: CGFloat = 16
        /// The least size of a thing under the finger.
        static let tap: CGFloat = 44
        /// Every thin line.
        static let hairline: CGFloat = 1
        /// A dot of the state in a row, in a tab, at the host.
        static let hostDotSmall: CGFloat = 6
        static let hostDot: CGFloat = 7
        /// The pulse of a working dot (SHEET.md "Motion"): the low end of the
        /// fade and the time of one round.
        static let pulseLow: Double = 0.35
        static let pulseRound: Double = 1.6
        /// The list has moved when it is more than this far from its top.
        static let moved: CGFloat = 0.5
        /// The right end of a row of tabs that is wider than the screen fades
        /// into `bg` over this width.
        static let tabsFade: CGFloat = 24
        /// A button under the finger.
        static let pressed: Double = 0.6
        /// The side of the field that takes the keyboard and that nobody sees.
        static let unseen: CGFloat = 1
        /// Graphite's soft panel (`ShapeSpec` `soft`): the corner of a card
        /// of rows, and the space inside it at each side.
        static let cardRadius: CGFloat = 14
        static let cardInside: CGFloat = 14
    }

    enum Head {
        static let height: CGFloat = 52
        static let backIcon: CGFloat = 17
        static let titleSize: CGFloat = 16
        static let metaSize: CGFloat = 11.5
        static let branchMark: CGFloat = 11
        static let hostSize: CGFloat = 12.5
        static let hostGap: CGFloat = 6
        /// Between the branch mark and the branch, and before the host.
        static let gap: CGFloat = 6
        static let hostToButton: CGFloat = 4
        static let terminalIcon: CGFloat = 18
    }

    enum Workspaces {
        static let headHeight: CGFloat = 64
        static let orgSquare: CGFloat = 34
        static let orgRadius: CGFloat = 9
        static let orgLetterSize: CGFloat = 15
        static let orgGap: CGFloat = 12
        static let orgNameSize: CGFloat = 17
        static let orgMetaSize: CGFloat = 12.5
        static let pillHeight: CGFloat = 30
        static let pillSide: CGFloat = 12
        static let pillGap: CGFloat = 6
        static let pillSize: CGFloat = 13
        static let groupTop: CGFloat = 28
        static let groupTopFirst: CGFloat = 12
        static let groupBottom: CGFloat = 8
        static let groupSize: CGFloat = 12.5
        static let rowMinHeight: CGFloat = 62
        static let rowVertical: CGFloat = 11
        static let rowDot: CGFloat = 9
        static let rowDotGap: CGFloat = 12
        static let rowLineGap: CGFloat = 3
        static let nameSize: CGFloat = 16.5
        /// Height of the first line, for the dot to sit on its middle.
        static let nameLine: CGFloat = 20
        static let ageSize: CGFloat = 12.5
        static let detailSize: CGFloat = 13.5
        static let countsSize: CGFloat = 11.5
        static let machineSize: CGFloat = 11.5
        static let machineDot: CGFloat = 6
        static let machineGap: CGFloat = 5
        static let detailGap: CGFloat = 8
        static let washInset: CGFloat = 8
        static let washRadius: CGFloat = 12
        static let listBottom: CGFloat = 24
    }

    /// Pulling from the chat title or the top of the transcript in d5-command.tsx.
    enum PullSearch {
        static let topTolerance: CGFloat = 2
        static let start: CGFloat = 8
        static let slope: CGFloat = 1.2
        static let resistance: CGFloat = 0.6
        static let travel: CGFloat = 120
        static let release: CGFloat = 54
        static let fadeMiddle: CGFloat = 30
        static let fadeFull: CGFloat = 60
        static let middleOpacity: CGFloat = 0.6
        static let pillTravel: CGFloat = Metric.tap + 40
        static let contentTravel: CGFloat = 50
        static let height: CGFloat = 36
        static let text: CGFloat = 14
        static let icon: CGFloat = 15
        static let gap: CGFloat = 8
        static let shadow = SwiftUI.Color.black.opacity(0.12)
        static let blur: CGFloat = 18
        static let shadowY: CGFloat = 6
        static let settle = Animation.interpolatingSpring(stiffness: 420, damping: 40)
    }

    enum Chat {
        /// The fade of a chat's history when its replay lands: short, so it
        /// reads as the chat opening, not as a load.
        static let landFade: Double = 0.18
        static let tabsHeight: CGFloat = 44
        static let tabsLeft: CGFloat = 12
        static let tabsGap: CGFloat = 6
        static let tabHeight: CGFloat = 32
        /// Over and under a tab, so that the row is as high as `tabsHeight`
        /// and grows with the tab.
        static let tabsVertical: CGFloat = (tabsHeight - tabHeight) / 2
        /// Graphite's soft tab: a rounded box, not a pill.
        static let tabRadius: CGFloat = 9
        static let tabSide: CGFloat = 14
        static let tabSize: CGFloat = 13.5
        static let tabDotGap: CGFloat = 8
        /// "+" at the right end of the tabs.
        static let plusIcon: CGFloat = 15
        static let plusSide: CGFloat = 6
        /// Over and under the line of a "+" that made no chat.
        static let failureVertical: CGFloat = 8
        static let listTop: CGFloat = 20
        /// Space under the last block: as high as the fade above the
        /// composer, so the fade never lies over the last block.
        static let listBottom: CGFloat = 24
        static let blockGap: CGFloat = 14
        static let turnGap: CGFloat = 28
        static let textSize: CGFloat = 16
        static let textLine: CGFloat = 25
        static let codeSize: CGFloat = 13.5
        static let codeSide: CGFloat = 5
        static let codeVertical: CGFloat = 2
        static let codeRadius: CGFloat = 6
        static let linkLineWidth: CGFloat = 1
        static let bulletIndent: CGFloat = 18
        static let itemGap: CGFloat = 8
        static let toolHeight: CGFloat = 36
        static let toolChevron: CGFloat = 13
        static let toolGap: CGFloat = 8
        static let toolSize: CGFloat = 14
        static let toolStatus: CGFloat = 13
        static let toolStatusGap: CGFloat = 4
        static let endSize: CGFloat = 12.5
        static let endGap: CGFloat = 10
        /// The time under the owner's bubble.
        static let ownerHeadSize: CGFloat = 12
        static let ownerHeadGap: CGFloat = 8
        static let ownerHeadToText: CGFloat = 6
        /// The owner's message: a bubble in `raised` at the right, as in the
        /// chat of the Mac.
        static let ownerSize: CGFloat = 16
        static let ownerLine: CGFloat = 23
        static let bubbleRadius: CGFloat = 18
        static let bubbleSide: CGFloat = 14
        static let bubbleVertical: CGFloat = 10
        /// The bubble never comes closer than this to the left edge.
        static let bubbleLead: CGFloat = 48
        static let fade: CGFloat = 24
        /// The list fades into `bg` this far under the tab row.
        static let fadeTop: CGFloat = 16
    }

    /// Card A1901. The retry line of a chat, above the composer
    /// (`RetryLineBar`): the line in `amber`, and the tries that a tap opens.
    enum Retry {
        /// The tries open and close in one short move.
        static let open: Double = 0.22
        static let size: CGFloat = 13.5
        static let line: CGFloat = 19
        static let icon: CGFloat = 12
        static let gap: CGFloat = 8
        static let chevron: CGFloat = 10
        static let vertical: CGFloat = 8
        /// The rest of the line after the count: `amber`, a step quieter.
        static let quiet: Double = 0.78
        static let rowSize: CGFloat = 12.5
        static let rowTop: CGFloat = 6
        static let rowGap: CGFloat = 4
        static let timeWidth: CGFloat = 78
        static let titleWidth: CGFloat = 88
    }

    /// The screen of a workspace with no chat yet (`WorkspaceStartScreen`).
    enum Start {
        static let top: CGFloat = 28
        static let titleSize: CGFloat = 17
        static let spinnerGap: CGFloat = 10
        static let lineSize: CGFloat = 14.5
        static let lineHeight: CGFloat = 21
        static let lineGap: CGFloat = 8
        static let buttonTop: CGFloat = 20
        static let buttonHeight: CGFloat = 44
        static let buttonSide: CGFloat = 20
        static let buttonSize: CGFloat = 15
        static let buttonIcon: CGFloat = 13
        static let buttonGap: CGFloat = 7
    }

    /// "New workspace": the button at the foot of the list and its sheet.
    enum NewWorkspace {
        static let footHeight: CGFloat = 52
        static let footIcon: CGFloat = 15
        static let footSize: CGFloat = 15
        static let footGap: CGFloat = 10
        static let radius: CGFloat = 20
        static let headTop: CGFloat = 12
        static let headHeight: CGFloat = 60
        static let titleSize: CGFloat = 18
        static let cancelSize: CGFloat = 16
        static let gap: CGFloat = 12
        static let lineHeight: CGFloat = 20
        static let introBottom: CGFloat = 10
        static let failureTop: CGFloat = 12
        static let rowHeight: CGFloat = 56
        static let rowGap: CGFloat = 12
        static let icon: CGFloat = 16
        static let iconWidth: CGFloat = 22
        static let chevron: CGFloat = 13
    }

    /// Card A3101: the rows of the machines sheet.
    enum Machines {
        static let glyph: CGFloat = 40
        static let glyphRadius: CGFloat = 10
        static let glyphIcon: CGFloat = 17
        static let glyphGap: CGFloat = 12
        /// The color of the machine under its glyph, and on its edge.
        static let glyphWash: Double = 0.14
        static let glyphEdge: Double = 0.28
        /// The chevron of the host pill, that says it opens.
        static let pillChevron: CGFloat = 9
    }

    enum Approval {
        static let radius: CGFloat = 16
        static let border: CGFloat = 1
        static let inside: CGFloat = 16
        static let icon: CGFloat = 17
        static let titleSize: CGFloat = 14.5
        static let titleGap: CGFloat = 8
        static let dot: CGFloat = 8
        static let dotGap: CGFloat = 6
        static let detailTop: CGFloat = 6
        static let detailSize: CGFloat = 13
        static let boxTop: CGFloat = 12
        static let boxRadius: CGFloat = 10
        static let boxInside: CGFloat = 12
        static let commandSize: CGFloat = 13.5
        static let boxMaxLines: CGFloat = 6
        static let buttonsTop: CGFloat = 14
        static let buttonHeight: CGFloat = 48
        static let buttonGap: CGFloat = 8
        static let denyShare: CGFloat = 1.0 / 3.0
        static let buttonSize: CGFloat = 16
    }

    enum Composer {
        static let side: CGFloat = 12
        static let bottom: CGFloat = 8
        static let radius: CGFloat = 22
        static let textSize: CGFloat = 16
        static let textLine: CGFloat = 22
        static let textSide: CGFloat = 16
        static let textTop: CGFloat = 13
        static let maxLines = 6
        static let rowHeight: CGFloat = 44
        static let rowSide: CGFloat = 8
        static let pillSize: CGFloat = 13.5
        static let pillSide: CGFloat = 8
        static let arrow: CGFloat = 11
        static let arrowGap: CGFloat = 5
        /// The name of the effort shrinks this far before it is cut.
        static let effortMinScale: CGFloat = 0.7
        static let attachIcon: CGFloat = 17
        static let send: CGFloat = 34
        static let sendIcon: CGFloat = 15
        // Card A2803: the row while the mic dictates (CONTRACTS-28.md 4.2).
        static let cancelIcon: CGFloat = 15
        /// The bars of the level of the mic: the width of one, the space
        /// between two, the height of silence and of a loud voice.
        static let waveBar: CGFloat = 3
        static let waveGap: CGFloat = 2.5
        static let waveLow: CGFloat = 3
        static let waveHigh: CGFloat = 22
        /// The level of the mic (`Dictation.level`, 0 to 1) of a quiet room,
        /// drawn as `waveLow`, and of a loud voice, drawn as `waveHigh`.
        static let waveQuiet: Float = 0.18
        static let waveLoud: Float = 0.8
        /// As many bars as the widest row shows; a new one each step.
        static let waveBars = 64
        static let waveStep: Double = 0.1
        /// The oldest bars fade into the composer over this width.
        static let waveFade: CGFloat = 36
        /// Between ✕ and the bars, the bars and the time, the time and ✓.
        static let dictateGap: CGFloat = 10
    }

    enum Terminal {
        /// The terminal is dark in both modes, as in the design: its own
        /// colors, the dark screen's, never the light ones.
        static let background = SwiftUI.Color(hex: 0x262624)
        static let foreground = SwiftUI.Color(hex: 0xEDEAE4)
        static let titleSize: CGFloat = 16
        static let nameSize: CGFloat = 11.5
        static let tabsHeight: CGFloat = 44
        static let tabsLeft: CGFloat = 10
        static let tabsGap: CGFloat = 4
        static let tabHeight: CGFloat = 32
        /// Over and under a tab, as in the chat.
        static let tabsVertical: CGFloat = (tabsHeight - tabHeight) / 2
        static let tabRadius: CGFloat = 8
        static let tabSide: CGFloat = 10
        static let tabDot: CGFloat = 6
        static let tabGap: CGFloat = 8
        static let tabTitleSize: CGFloat = 13
        static let tabMachineSize: CGFloat = 12
        static let viewSide: CGFloat = 8
        static let viewTop: CGFloat = 8
        static let fontSize: CGFloat = 11
        static let keyBarHeight: CGFloat = 52
        static let keyBarLeft: CGFloat = 8
        static let keyBarRight: CGFloat = 8
        static let keyGap: CGFloat = 6
        static let keyHeight: CGFloat = 36
        static let keyMinWidth: CGFloat = 44
        /// The key of the keyboard is drawn narrower, so that the seven keys
        /// and this one fit a phone of 402 points without a scroll.
        static let keyboardKeyWidth: CGFloat = 36
        static let keyRadius: CGFloat = 8
        static let keySide: CGFloat = 6
        static let keySize: CGFloat = 13
        static let keyboardIcon: CGFloat = 15
        /// The 16 ANSI colors, tuned to sit with Graphite: no pure primary.
        /// Green is the green of the prompt.
        static let ansi: [UInt32] = [
            0x30302e, 0xf0766b, 0x4ade80, 0xf0b545, 0x6ea8ff, 0xc39bf0, 0x62c8c8, 0xd5d3ce,
            0x7f7e79, 0xf79a91, 0x86efac, 0xf6cd7b, 0x9cc3ff, 0xd8bcf6, 0x8fe0e0, 0xedecea,
        ]
        static let promptGreen: UInt32 = 0x4ade80
    }

    /// The tab bar of the two main screens (card A1001).
    enum TabBar {
        static let height: CGFloat = 50
        static let icon: CGFloat = 19
        static let labelSize: CGFloat = 10.5
        static let iconToLabel: CGFloat = 4
        /// The dot of a talk that runs, on the Ideas tab while another tab shows.
        static let talkDot: CGFloat = 7
        static let talkDotOffset: CGFloat = 4
    }

    /// The Ideas tab and an idea (card A1001).
    enum Ideas {
        static let headIcon: CGFloat = 16
        static let talkTop: CGFloat = 8
        static let talkHeight: CGFloat = 64
        static let talkRadius: CGFloat = 18
        static let talkIcon: CGFloat = 19
        static let talkSize: CGFloat = 18
        static let talkGap: CGFloat = 10
        static let liveSide: CGFloat = 18
        static let liveDot: CGFloat = 10
        static let liveDotGap: CGFloat = 12
        static let liveSize: CGFloat = 17
        static let stopHeight: CGFloat = 40
        static let stopSide: CGFloat = 20
        static let stopSize: CGFloat = 15
        static let linesTop: CGFloat = 14
        static let lineGap: CGFloat = 10
        static let whoSize: CGFloat = 12
        static let whoGap: CGFloat = 2
        static let saidSize: CGFloat = 15
        static let saidLine: CGFloat = 21
        static let saidMaxLines = 2
        static let noteTop: CGFloat = 10
        static let noteSize: CGFloat = 13.5
        static let fieldTop: CGFloat = 16
        static let fieldHeight: CGFloat = 48
        static let fieldRadius: CGFloat = 14
        static let fieldSize: CGFloat = 16
        static let fieldSide: CGFloat = 16
        static let fieldButtonSide: CGFloat = 9
        static let saveButton: CGFloat = 30
        static let saveIcon: CGFloat = 13
        static let listTop: CGFloat = 12
        static let pendingSize: CGFloat = 12
        // The tab with no idea yet: how a talk goes, in three lines.
        static let stepsTop: CGFloat = 32
        static let stepsGap: CGFloat = 20
        static let stepBox: CGFloat = 36
        static let stepRadius: CGFloat = 10
        static let stepIcon: CGFloat = 16
        static let stepGap: CGFloat = 14
        static let stepSize: CGFloat = 14.5
        static let stepLine: CGFloat = 20
        // An idea.
        static let titleTop: CGFloat = 8
        static let titleSize: CGFloat = 24
        static let titleLine: CGFloat = 30
        static let metaTop: CGFloat = 8
        static let metaSize: CGFloat = 12.5
        static let metaGap: CGFloat = 6
        static let bodyTop: CGFloat = 20
        static let bodySize: CGFloat = 16
        static let bodyLine: CGFloat = 25
        static let sectionTop: CGFloat = 30
        static let sectionHeadSize: CGFloat = 12.5
        static let sectionHeadGap: CGFloat = 10
        static let turnGap: CGFloat = 16
        static let turnSize: CGFloat = 15.5
        static let turnLine: CGFloat = 23
        static let bottom: CGFloat = 32
    }

    // MARK: Text size (Dynamic Type)

    /// The largest setting that the app follows: the root caps the whole
    /// app at this size once.
    static let largestTextSize = DynamicTypeSize.accessibility1

    /// How much a size at the standard setting (`.large`) grows or shrinks
    /// at `setting`. A fixed table, the same on the phone and on the Mac.
    static func factor(_ setting: DynamicTypeSize) -> CGFloat {
        switch setting {
        case .xSmall: 0.82
        case .small: 0.88
        case .medium: 0.94
        case .large: 1
        case .xLarge: 1.12
        case .xxLarge: 1.24
        case .xxxLarge: 1.35
        case .accessibility1: 1.65
        case .accessibility2: 1.94
        case .accessibility3: 2.35
        case .accessibility4: 2.76
        case .accessibility5: 3.12
        @unknown default: 1
        }
    }

    /// The extra space between two lines for `lineHeight` points in all at
    /// the standard setting, for text of `size` in the system font (or the
    /// monospaced one), both scaled by `factor`. SwiftUI of iOS 17 has no line
    /// height: it has the space between lines.
    static func lineSpacing(_ lineHeight: CGFloat, size: CGFloat, mono: Bool = false, factor: CGFloat) -> CGFloat {
        max(0, lineHeight * factor - naturalLineHeight(size: size * factor, mono: mono))
    }

    /// The height of a control that is `base` points high at the standard
    /// setting, whose text is `size` points at the standard setting: never
    /// less than one line of its text.
    static func controlHeight(_ base: CGFloat, text size: CGFloat, mono: Bool = false, factor: CGFloat) -> CGFloat {
        max(base, naturalLineHeight(size: size * factor, mono: mono))
    }

    /// The height of one line of text of `size` points at the standard
    /// setting, scaled by `factor`.
    static func naturalLine(_ size: CGFloat, mono: Bool = false, factor: CGFloat) -> CGFloat {
        naturalLineHeight(size: size * factor, mono: mono)
    }

    /// The font of the terminal: the system monospaced font. It does not
    /// follow Dynamic Type: the owner will zoom a terminal on its own.
    #if canImport(UIKit)
    static func terminalFont() -> UIFont {
        UIFont.monospacedSystemFont(ofSize: Terminal.fontSize, weight: .regular)
    }
    #elseif os(macOS)
    static func terminalFont() -> NSFont {
        NSFont.monospacedSystemFont(ofSize: Terminal.fontSize, weight: .regular)
    }
    #endif

    private static func naturalLineHeight(size: CGFloat, mono: Bool) -> CGFloat {
        #if canImport(UIKit)
        let font = mono ? UIFont.monospacedSystemFont(ofSize: size, weight: .regular) : UIFont.systemFont(ofSize: size)
        return font.lineHeight
        #else
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size)
        return font.ascender - font.descender + font.leading
        #endif
    }

    private static func hex(_ value: UInt32) -> SwiftUI.Color { SwiftUI.Color(hex: value) }

    /// A color that is `light` in Light mode and `dark` in Dark mode, each
    /// with its opacity. The platform color resolves it at drawing time, so
    /// the whole app follows the iPhone's setting with no view knowing.
    static func pair(_ light: UInt32, _ dark: UInt32, light lightOpacity: Double = 1, dark darkOpacity: Double = 1) -> SwiftUI.Color {
        #if canImport(UIKit)
        let made = UIColor { traits in
            traits.userInterfaceStyle == .dark ? platform(dark, darkOpacity) : platform(light, lightOpacity)
        }
        return SwiftUI.Color(uiColor: made)
        #else
        let made = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? platform(dark, darkOpacity) : platform(light, lightOpacity)
        }
        return SwiftUI.Color(nsColor: made)
        #endif
    }

    #if canImport(UIKit)
    private static func platform(_ value: UInt32, _ opacity: Double) -> UIColor {
        UIColor(red: channel(value, 16), green: channel(value, 8), blue: channel(value, 0), alpha: opacity)
    }
    #else
    private static func platform(_ value: UInt32, _ opacity: Double) -> NSColor {
        NSColor(srgbRed: channel(value, 16), green: channel(value, 8), blue: channel(value, 0), alpha: opacity)
    }
    #endif

    private static func channel(_ value: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((value >> shift) & 0xff) / 255 }
}

/// The font of `size` points at the standard setting, scaled by the Dynamic
/// Type setting of the environment, and the line height that goes with it.
private struct PhoneFontModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var setting
    var size: CGFloat
    var weight: Font.Weight
    var mono: Bool
    var lineHeight: CGFloat?

    func body(content: Content) -> some View {
        let factor = PhoneTheme.factor(setting)
        content
            .font(.system(size: size * factor, weight: weight, design: mono ? .monospaced : .default))
            .lineSpacing(lineHeight.map { PhoneTheme.lineSpacing($0, size: size, mono: mono, factor: factor) } ?? 0)
    }
}

/// A frame that is at least as high as `base` points, and as one line of
/// its text.
private struct PhoneMinHeightModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var setting
    var base: CGFloat
    var size: CGFloat
    var mono: Bool

    func body(content: Content) -> some View {
        content.frame(
            minHeight: PhoneTheme.controlHeight(base, text: size, mono: mono, factor: PhoneTheme.factor(setting)))
    }
}

extension View {
    /// The font of every text and icon: a size in points at the standard
    /// setting. `lineHeight`, if given, is the height of a line at the
    /// standard setting.
    func phoneFont(_ size: CGFloat, _ weight: Font.Weight = .regular, mono: Bool = false, lineHeight: CGFloat? = nil)
        -> some View
    {
        modifier(PhoneFontModifier(size: size, weight: weight, mono: mono, lineHeight: lineHeight))
    }

    /// A frame at least `base` points high that also holds a line of text of
    /// `size` points, at any setting.
    func phoneMinHeight(_ base: CGFloat, text size: CGFloat, mono: Bool = false) -> some View {
        modifier(PhoneMinHeightModifier(base: base, size: size, mono: mono))
    }
}

extension Color {
    /// A color of the sRGB space from `0xRRGGBB`.
    init(hex value: UInt32) {
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xff) / 255,
            green: Double((value >> 8) & 0xff) / 255,
            blue: Double(value & 0xff) / 255,
            opacity: 1)
    }
}

// MARK: The colors of the machines (card A708)

extension PhoneTheme {
    /// The colors that a new host record takes, in order, as "#rrggbb"
    /// (SHEET.md "Machines": Home Mac, Work Mac, This Mac).
    static let machineColors = ["#4ade80", "#f59e0b", "#60a5fa"]

    /// The color of a new record (4.7): the first of `machineColors` that no
    /// record of `records` has (compared without regard to case), else the
    /// first. `PhoneRoot` passes it as `colorFor` to `PhoneModel`, which
    /// hands it to each `PairingSession` (cards A707, A703, A723).
    @Sendable static func nextFreeColor(_ records: [HostRecord]) -> String {
        let taken = Set(records.map { $0.colorHex.lowercased() })
        return machineColors.first { !taken.contains($0) } ?? machineColors[0]
    }

    /// The color of a record, from its "#rrggbb" (`HostRecord.colorHex`);
    /// a text that is not one gives `mute`. For the machine of a workspace
    /// and of a terminal tab built from a record (card A708).
    static func color(hex: String) -> SwiftUI.Color {
        let digits = hex.dropFirst()
        guard hex.hasPrefix("#"), digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else {
            return Color.mute
        }
        return SwiftUI.Color(hex: value)
    }
}
