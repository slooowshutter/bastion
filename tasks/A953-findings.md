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

None.

## Fixed by A958 (each from the theme now)

| File | Was | Now |
|---|---|---|
| Onboarding/GetStartedParts.swift | `GS.green`, #7bc58f | `Theme.Color.add` (#74d39a in Graphite) |
| Onboarding/GetStartedParts.swift | `GS.warm`, #e9c29c | `Theme.GetStarted.warm`: apricot (`Theme.Chat.approvalWarm`) at half over the theme's `text` |
| Onboarding/GetStartedParts.swift | `GS.apricot`, #f2a65a, the first line of the small window (seen on the screen) | `Theme.Chat.approvalWarm` (#f39f49), the web's apricot |
| Onboarding/GetStartedParts.swift | the main button's hover, the text mixed with `NSColor.white` | `GS.primaryHover`: the theme's `text` brighter by 8 percent, the web's `hover:brightness-[1.08]` |
| Onboarding/GetStartedView.swift | `NSColor(white: 0, alpha: 0.25)`, a field of the small window | `Theme.Chat.approvalBoxFill`, the theme's `window` at 50 percent |
| Onboarding/GetStartedView.swift | #e5857b at 12 percent, a wash of removed lines | `Theme.Color.del` at 12 percent |
| Onboarding/GetStartedView.swift | the lights of the small window, written by hand (allowed) | `DockMetrics.lights` |
| Pairing/PairingController.swift | a sheet's scrim, `NSColor.black` at 60 percent | `Theme.Dialog.scrim`: the web's dark (`Theme.Dialog.dark`) at 60 percent |
| Chat/ComposerView.swift | the shadow of the composer's menu, `NSColor.black` | the deepest layer of the theme's `panelShadow` (its color and alpha) |

## Fixed by A970

| File | Was | Now |
|---|---|---|
| Work/WorkController.swift | the scrim of `SheetOverlay` under every sheet of the dock window, `NSColor.black` at 60 percent | `Theme.Dialog.scrim`: the web's dark (`Theme.Dialog.dark`) at 60 percent, as the pairing sheet's |

## Allowed in the source list (`a953SourcesKnown`)

- Work/WorkspaceListView.swift 405: the alpha mask that fades the end of a long name (black at 0 to 1). Its colors are never seen.

## Counts

- On the screens: none to fix (A958 drew Get started's small window from the theme).
- In the sources: 2 matches on 1 line in 1 file: none to fix, 2 allowed (WorkspaceListView's mask). WorkController's scrim is the theme's since A970.
