# Design 15, "Focus": the sheet for the Mac app

Source: `design/explorer/app/test/ide/variants/v15-focus-peek.tsx` (line numbers below). The same values are in code in `apple/MacApp/Sources/PitwallMacUI/Theme.swift`. A view takes every color, size and font from `Theme`.

The screenshots in this folder are the reference, at 1512 by 945 points and 2 pixels for each point. Make them again with `design/explorer/shot-v15.mjs`.

| File | Shows |
|---|---|
| `v15-chat.png` | The window with no drawer |
| `v15-drawer-terminal.png` | The Terminal drawer: the terminal tabs with the dot and the name of the machine |
| `v15-drawer-files.png`, `v15-drawer-changes.png`, `v15-drawer-checks.png` | The other drawers |
| `v15-rail-open.png` | The rail, opened into the full list |

## What part 1 builds of it

The design shows the chat in the middle. Part 1 has no chat. So in part 1 (ARCHITECTURE.md section 10):

- The header, the rail and the icon bar are as in the design.
- The middle pane shows the terminals: the tab row of the Terminal drawer of the design (line 742) at its top, and the selected terminal under it.
- The header has no chat tabs in its center.
- A drawer opens over the middle pane, as in the design. In part 1 each drawer shows its title and one line of text.
- Not in part 1: the chat, the composer, the peek window, the search sheet, the open rail list.

## Colors (lines 58 to 75)

| Name | Value | Used for |
|---|---|---|
| `bg` | `#000000` | The window, the terminal |
| `surface` | `#0b0b0c` | Drawers |
| `raised` | `#131314` | The button of the rail, menus |
| `hover` | `#19191b` | The selected tab, the pressed tool |
| `line` | white, 8 percent | Thin lines |
| `lineStrong` | white, 14 percent | The border of a drawer |
| `hoverWash` | white, 6 percent | The pointer is over a row or a button |
| `text` | `#f4f4f5` | Titles, the selected tab |
| `body` | `#d0d0d4` | Body text |
| `soft` | `#a0a0a6` | Second text |
| `mute` | `#6c6c73` | Icons, tabs that are not selected |
| `faint` | `#3f3f45` | An idle dot |
| `add`, `del` | `#74d39a`, `#f0766b` | Good, bad |
| `amber`, `orange`, `blue` | `#f0b545`, `#f5894d`, `#6ea8ff` | Working, needs you, unread |

Machines (`shared/data.ts`, line 9): Home Mac `#4ade80`, This Mac `#60a5fa`, Work Mac `#f59e0b`.

## Sizes, in points

| Part | Value | Line |
|---|---|---|
| Window | At least 1180 wide | 945 |
| Header | 48 high, 16 at each side. Title 13 medium. Small text 12 | 946 |
| Rail | 44 wide. Rows 28 high. Dot 8. Selected mark 2 by 16 at the left edge. 8 above the first row, 12 under the button. Between groups: 8, a line, 8 | 148 to 177 |
| Rail button | 28 by 28, radius 8, `raised`, text 11 semibold | 171 |
| Icon bar | 44 wide. Buttons 32 by 32, radius 8, icon 17, 4 between them, 8 above the first. Then a line of 20 by 1, then the search button | 996 to 1035 |
| Drawer | 440 wide, from the top of the middle pane to 8 above the bottom, at the right edge. Radius 12, border `lineStrong`, `surface` | 802 |
| Drawer head | 48 high. Title 15 semibold at 20 from the left. Small text 12 `mute`. Close button at the right | 814 to 827 |
| Tab row | Tabs 4 apart, 10 from the left. A tab: radius 8, 10 at each side, dot 6, 8 between its parts, title 12.5 monospaced, machine name 11.5 in the color of the machine. Selected: `hover` behind, title `text`. Not selected: title `mute`. Then a "+" icon of 16 | 742 to 763 |
| Terminal | Text 12 monospaced, on `bg`. 16 at each side, 8 above, 16 under | 765 |

## Fonts

Design 15 uses Inter and JetBrains Mono. The app uses the system font and the system monospaced font, and bundles no font file (CONTRACTS.md section 13, item 13).

## Motion

- A working dot fades between 100 and 35 percent, 1.6 seconds for one round (`globals.css`, `ide-pulse`).
- A drawer slides 24 points from the right and fades in, in 200 ms (line 802).
