# A953 What the style check found (20 Nov)

The check (`apple/MacApp/Tests/PitwallMacUITests/A953StyleCheckTests.swift`) draws the main screens off screen in three themes of the catalog, `ember`, `ultraviolet` and `terminal`. They share one shape (`cursor`), so every screen has one layout in the three, and each of their six colors (window, sheet, raised, text, soft, accent) differs by at least 14 in one channel between any two. A region whose color is the same in the three was not drawn from the theme.

Screens: the dock window of the fixture (chats, a terminal, Changes, the workspaces, the status bar), with Files, with Checks and with the command bar open; part 8's dialogs (the move sheet, "Add a machine" ready and failing, the old copy's question over the moved rows); the Get started tab; the Settings window on each built page (Appearance, Theme, Status bar, Chat, Editor, Terminal, Notifications, Keyboard shortcuts).

A second check scans `apple/MacApp/Sources/PitwallMacUI` for colors written in a view (`NSColor(red:` and its kin, `Color(red:`, `#colorLiteral`, `NSColor.systemX`, `NSColor.white`, `NSColor.black`, SwiftUI's `Color.white` and the like), outside the files that make the colors (`Theme.swift`, `Style/`, the metrics files).

Each finding below is in a named list of the test, with its reason. A new one fails the test. One that is fixed prints a note to take it off its list.

## Allowed by design (`a953Allowed`, never a fault)

- The window's lights (#ff5f57, #febc2e, #28c840), and the pictures of them (Get started's small window, the Theme page's preview).
- The colors of a change and of a signal, the same in every theme by design (`Theme.Palette`: add, del, amber, orange, and approvalWarm, orange and amber mixed).
- The colors of code, a token of their own that stays in every theme (`Theme.Code`, card A916), and the diff's lines in them (`changes.diffRow`).
- The one blue of the settings controls and of a dialog's main button, the web's `c.blue` #4f86ec (v11-palette.tsx), and the white knob of a switch on the Settings pages.
- A terminal's text in its program's colors, also seen through the fade at its edge.
- The Theme page: its cards and its preview draw each theme in its own colors, and the preview's code in the web's first code colors (`SettingsMetrics.Code`).
- The Status bar page's preview: it is the app's own bar, in the app's theme (`Theme.style`), which a Settings window drawn alone does not set. The dock's screens check that bar.

## To fix, by the card that holds the file

### A940 (the Get started tab; A940b and A944 list the folder too)

| File | Line | Color | Screen |
|---|---|---|---|
| Onboarding/GetStartedParts.swift | 28 | `GS.green`, #7bc58f | Get started (source) |
| Onboarding/GetStartedParts.swift | 30 | `GS.warm`, #e9c29c | Get started (source) |
| Onboarding/GetStartedParts.swift | 31 | `GS.apricot`, #f2a65a: drawn as #db9652, the first line of the small window | Get started (seen on the screen, and source) |
| Onboarding/GetStartedParts.swift | 212 | the main button's hover, the text mixed with `NSColor.white` | Get started (source) |
| Onboarding/GetStartedView.swift | 986 | `NSColor(white: 0, alpha: 0.25)`, a field of the small window | Get started (source) |
| Onboarding/GetStartedView.swift | 1005 | #e5857b at 12 percent, a wash of removed lines (`Theme.Color.del` is the theme's) | Get started (source) |

Allowed in the same file: `GetStartedView.swift` 945, the lights of the small window (a picture of the window's lights).

### A911 (pairing)

| File | Line | Color | Screen |
|---|---|---|---|
| Pairing/PairingController.swift | 536 | a sheet's scrim, `NSColor.black` at 60 percent, written by hand here and in WorkController (no token holds it) | the pairing sheet (source) |

### A926, A927 (the work shell)

| File | Line | Color | Screen |
|---|---|---|---|
| Work/WorkController.swift | 1162 | the scrim of `SheetOverlay`, `NSColor.black` at 60 percent | every sheet of the dock window (source) |

### A951 (the chat; my own file)

| File | Line | Color | Screen |
|---|---|---|---|
| Chat/ComposerView.swift | 1612 | the shadow of the composer's menu, `NSColor.black`, where the theme has its shadows (`StyleTokens.cardShadow`) | an open menu of the composer (source) |

## Allowed in the source list (`a953SourcesKnown`)

- Work/WorkspaceListView.swift 405: the alpha mask that fades the end of a long name (black at 0 to 1). Its colors are never seen.

## Counts

- On the screens: 1 region to fix (Get started's small window), none elsewhere.
- In the sources: 12 matches on 11 lines in 6 files: 9 to fix (6 in Onboarding/, 1 each in PairingController, WorkController and ComposerView), 3 allowed (the 2 of WorkspaceListView's mask, and the small window's lights).
