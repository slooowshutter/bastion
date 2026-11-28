import AppKit
import BastionKit

// Card A906. The lengths, alphas and fixed colors of the Settings window that
// `StyleTokens` does not have, in one place, each with the web's value
// (testing-ui/app/variants/v11-palette.tsx, the Settings window). Every other
// color is a token of the theme in front.

enum SettingsMetrics {
    // The window: the web's dialog, `min(1000px, 100vw - 96px)` by `min(780px, 100dvh - 96px)`.

    static let width: CGFloat = 1000
    static let height: CGFloat = 780
    static let screenMargin: CGFloat = 96
    /// The header with the title, and its line under it (`h-[46px]`).
    static let header: CGFloat = 46
    static let titleFont: CGFloat = 14.5
    static let line: CGFloat = 1
    /// The line height of text that sets none, as a share of its size: the web's `line-height: 1.5`.
    static let bodyLeading: CGFloat = 1.5

    // The side: the search, the sections, "Restore the defaults".

    static let side: CGFloat = 212
    static let sidePadding: CGFloat = 12
    static let searchHeight: CGFloat = 34
    static let searchRadius: CGFloat = 9
    static let searchPadding: CGFloat = 12
    static let searchSpacing: CGFloat = 10
    static let searchGlyph: CGFloat = 15
    static let searchFont: CGFloat = 13.5
    static let searchBottom: CGFloat = 8
    /// The ring of the search while it has the keyboard: white at this alpha.
    static let searchFocusAlpha = 0.14
    static let sectionHeight: CGFloat = 32
    static let sectionRadius: CGFloat = 8
    static let sectionPadding: CGFloat = 10
    static let sectionSpacing: CGFloat = 12
    static let sectionGlyph: CGFloat = 16
    static let sectionFont: CGFloat = 13.5
    static let restoreFont: CGFloat = 12.5
    static let resetGlyph: CGFloat = 13
    /// The line between two groups of sections (`mx-2.5 my-2 h-px`).
    static let groupLineInset: CGFloat = 10
    static let groupLineSpacing: CGFloat = 8

    // The page: `max-w-[720px] px-6 pb-10 pt-[18px]`.

    static let pageWidth: CGFloat = 720
    static let pageInset: CGFloat = 24
    static let pageTop: CGFloat = 18
    static let pageBottom: CGFloat = 40
    static let pageTitleFont: CGFloat = 15
    static let noteFont: CGFloat = 12.5
    /// The title row (`h-[30px] pb-3`), the space between its parts (`gap-2`), and under the preview (`pb-5`).
    static let titleRow: CGFloat = 30
    static let titleBottom: CGFloat = 12
    static let titleSpacing: CGFloat = 8
    static let previewBottom: CGFloat = 20
    /// "Reset to defaults" (`h-[30px] rounded-[8px] px-3 gap-2`), and the alpha of a button that is off.
    static let buttonHeight: CGFloat = 30
    static let buttonRadius: CGFloat = 8
    static let buttonPadding: CGFloat = 12
    static let buttonSpacing: CGFloat = 8
    static let buttonFont: CGFloat = 12.5
    static let offAlpha = 0.4
    /// "Try another word" under the results (`pt-6`).
    static let emptyTop: CGFloat = 24
    static let emptyFont: CGFloat = 13.5

    // Headings and rows.

    static let headingFont: CGFloat = 14
    static let headingTop: CGFloat = 28
    static let headingBottom: CGFloat = 4
    static let rowPadding: CGFloat = 12
    static let rowSpacing: CGFloat = 24
    static let labelFont: CGFloat = 13.5
    static let labelLeading: CGFloat = 20
    /// Its line height is the web's `leading-[1.5]`, `bodyLeading`.
    static let descriptionFont: CGFloat = 12.5
    static let descriptionGap: CGFloat = 2
    static let descriptionWidth: CGFloat = 460
    /// Card A960. The wash of a flashed row: `-mx-3 rounded-[10px]`, white at 0.06 (here the theme's text), fading
    /// over `duration-700`.
    static let flashOutset: CGFloat = 12
    static let flashRadius: CGFloat = 10
    static let flashAlpha = 0.06
    static let flashFade = 0.7
    /// The slot of the way back to the theme's own value (`w-7 -mr-3`), and its button (`size-7 rounded-[7px]`).
    static let resetSlot: CGFloat = 28
    static let resetSlotTuck: CGFloat = 12
    static let resetRadius: CGFloat = 7

    // The controls, and the one blue of the Claude app's settings (switches and sliders).

    static let blue = RGB(red: 0x4f, green: 0x86, blue: 0xec)
    /// Washes and rings of white, and shadows of black, at the alphas below.
    static let white = RGB(red: 0xff, green: 0xff, blue: 0xff)
    static let black = RGB(red: 0, green: 0, blue: 0)
    /// A field's ring while it has the keyboard: white at this alpha.
    static let focusAlpha = 0.22
    static let controlFont: CGFloat = 12.5
    static let segmentRadius: CGFloat = 9
    static let segmentPadding: CGFloat = 3
    static let segmentHeight: CGFloat = 26
    static let segmentItemRadius: CGFloat = 7
    static let segmentItemPadding: CGFloat = 12
    /// The choice in front: white at this alpha, with a shadow of black at `segmentShadowAlpha`, y 1, blur 2.
    static let segmentOnAlpha = 0.11
    static let segmentShadowAlpha = 0.25
    static let menuHeight: CGFloat = 32
    static let menuWidth: CGFloat = 132
    static let menuRadius: CGFloat = 8
    static let menuLeading: CGFloat = 12
    static let menuTrailing: CGFloat = 8
    static let menuSpacing: CGFloat = 8
    static let menuFont: CGFloat = 13
    static let menuGlyph: CGFloat = 14
    static let menuAlpha = 0.06
    static let sliderWidth: CGFloat = 176
    static let sliderHeight: CGFloat = 20
    static let sliderTrack: CGFloat = 4
    static let sliderThumb: CGFloat = 16
    static let sliderValueWidth: CGFloat = 42
    static let sliderSpacing: CGFloat = 12
    static let sliderRestAlpha = 0.14
    static let sliderShadowAlpha = 0.45
    static let sliderShadowBlur: CGFloat = 3
    static let colorWidth: CGFloat = 136
    static let colorHeight: CGFloat = 32
    static let colorRadius: CGFloat = 8
    static let colorLeading: CGFloat = 5
    static let colorTrailing: CGFloat = 8
    static let colorSpacing: CGFloat = 8
    static let colorWell: CGFloat = 22
    static let colorWellRadius: CGFloat = 5
    static let colorWellRingAlpha = 0.16
    static let colorFont: CGFloat = 12
    /// `tracking-[0.02em]` of the code.
    static let colorTracking: CGFloat = 0.02
    static let switchWidth: CGFloat = 34
    static let switchHeight: CGFloat = 20
    static let switchKnob: CGFloat = 16
    static let switchInset: CGFloat = 2
    static let switchOffAlpha = 0.16
    static let switchShadowAlpha = 0.35
    /// The shadows under a thumb and a knob: y 1.
    static let shadowY: CGFloat = 1
    static let knobShadowBlur: CGFloat = 2

    // The Shortcuts page (`ShortcutsSection`): a row `h-10 gap-4` with a line under it, its title as a label,
    // its keys as the command bar's (`Theme.Bar`).

    static let shortcutHeight: CGFloat = 40
    static let shortcutSpacing: CGFloat = 16

    // The grid of themes: four across (`grid-cols-4 gap-x-3 gap-y-3.5`).

    static let gridColumns = 4
    static let gridSpacingX: CGFloat = 12
    static let gridSpacingY: CGFloat = 14
    static let cardRadius: CGFloat = 10
    static let cardPadding: CGFloat = 3
    static let cardOutline: CGFloat = 1
    static let cardOutlineOn: CGFloat = 2
    static let cardNameTop: CGFloat = 6
    static let cardNameInset: CGFloat = 2
    static let cardNameSpacing: CGFloat = 6
    static let cardNameFont: CGFloat = 12.5
    static let cardChangedFont: CGFloat = 11.5

    // The drawing of a theme on its card (the web's `ThemeSwatch`).

    static let swatchHeight: CGFloat = 60
    static let swatchRadius: CGFloat = 7
    /// Panels apart sit this far from each other and from the edges, but for the top.
    static let swatchGap: CGFloat = 4
    /// The corner of a panel: this share of the theme's, at most `swatchCornerMost`.
    static let swatchCornerShare: CGFloat = 0.4
    static let swatchCornerMost: CGFloat = 7
    /// The text at this alpha, when the theme has no line color of its own.
    static let swatchLineAlpha = 0.12
    static let swatchSideShare: CGFloat = 0.34
    static let swatchSidePadding: CGFloat = 7
    static let swatchSideTop: CGFloat = 9
    static let swatchBar: CGFloat = 3
    static let swatchBarSpacing: CGFloat = 5
    static let swatchSideBars: [CGFloat] = [0.8, 0.62, 0.7]
    static let swatchTabBar: CGFloat = 16
    static let swatchTabInset: CGFloat = 3
    static let swatchTabBottom: CGFloat = 1
    static let swatchTabSpacing: CGFloat = 3
    static let swatchTabShare: CGFloat = 0.38
    static let swatchOtherTabShare: CGFloat = 0.3
    static let swatchTabPadding: CGFloat = 5
    static let swatchTabRadius: CGFloat = 3
    static let swatchTabEdge: CGFloat = 2
    /// The tab behind: the quiet text at this alpha.
    static let swatchOtherTabAlpha = 0.55
    static let swatchWorkPadding: CGFloat = 8
    static let swatchWorkBars: [CGFloat] = [0.54, 0.78]

    // The live preview: the window in small (the web's `ThemePreview`).

    static let previewRadius: CGFloat = 10
    /// A ring of white at this alpha, and a shadow of black at `previewShadowAlpha`: y 14, blur 34, spread -14.
    static let previewRingAlpha = 0.08
    static let previewShadowAlpha = 0.7
    static let previewShadowY: CGFloat = 14
    static let previewShadowBlur: CGFloat = 34
    static let previewShadowSpread: CGFloat = -14
    static let previewTitleBar: CGFloat = 26
    static let previewLights: CGFloat = 7
    static let previewLightsSpacing: CGFloat = 5
    static let previewLightsLead: CGFloat = 10
    static let previewTitleLead: CGFloat = 8
    static let previewTitleFont: CGFloat = 11
    static let previewBranchFont: CGFloat = 10.5
    static let previewBody: CGFloat = 150
    static let previewSide: CGFloat = 132
    static let previewTools: CGFloat = 150
    /// The tab bar is this share of the theme's, and so is the space above and below a tab, which leaves a tab
    /// at least `previewTabMinimum` high.
    static let previewBarShare: CGFloat = 0.7
    static let previewMarginShare: CGFloat = 0.55
    static let previewTabMinimum: CGFloat = 19
    static let previewTabPadding: CGFloat = 10
    static let previewTabFont: CGFloat = 11.5
    static let previewListInset: CGFloat = 6
    static let previewListTop: CGFloat = 4
    static let previewListSpacing: CGFloat = 1
    static let previewRow: CGFloat = 22
    static let previewRowRadius: CGFloat = 5
    static let previewRowPadding: CGFloat = 6
    static let previewRowSpacing: CGFloat = 6
    static let previewDot: CGFloat = 5
    static let previewListFont: CGFloat = 11
    static let previewCodeFont: CGFloat = 10.5
    static let previewCodeLeading: CGFloat = 17
    static let previewCodeTop: CGFloat = 4
    static let previewGutter: CGFloat = 30
    static let previewGutterPadding: CGFloat = 10
    /// Line numbers and quiet dots: the quiet text at this share over the panels' color.
    static let previewFaintShare = 0.55
    static let added = RGB(red: 0x7b, green: 0xc5, blue: 0x8f)
    static let removed = RGB(red: 0xe5, green: 0x85, blue: 0x7b)

    /// The colors of code in the preview: Vitesse Dark with its names in sky blue ("Names sky", the web's first
    /// code colors, `testing-ui/app/shared/code-colors.ts`). The rows of code colors come with the editor.
    enum Code {
        static let text = RGB(red: 0xdb, green: 0xd7, blue: 0xca)
        static let comment = RGB(red: 0x75, green: 0x85, blue: 0x75)
        static let keyword = RGB(red: 0x4d, green: 0x93, blue: 0x75)
        static let storage = RGB(red: 0xcb, green: 0x76, blue: 0x76)
        static let function = RGB(red: 0x80, green: 0xa6, blue: 0x65)
        static let name = RGB(red: 0x6a, green: 0xa8, blue: 0xc4)
        static let punctuation = RGB(red: 0x66, green: 0x66, blue: 0x66)
        static let type = RGB(red: 0x5d, green: 0xa9, blue: 0x94)
        static let property = RGB(red: 0xb8, green: 0xa9, blue: 0x65)
        static let number = RGB(red: 0x4c, green: 0x9a, blue: 0x91)
        static let string = RGB(red: 0xc9, green: 0x8a, blue: 0x7d)
    }

    // The question before "Restore the defaults". The web has none: it takes the web's dialog title, its
    // buttons (`h-[30px] rounded-[8px] px-3`) and the page's spaces.

    static let confirmWidth: CGFloat = 360
    static let confirmPadding: CGFloat = 20
    static let confirmTextTop: CGFloat = 6
    static let confirmTextFont: CGFloat = 13
    static let confirmButtonsTop: CGFloat = 20
    /// A button of the question: white at this alpha (the web's `Button`).
    static let confirmButtonAlpha = 0.08
}
