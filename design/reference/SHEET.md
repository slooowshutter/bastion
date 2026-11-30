# Design 15, "Focus": the sheet for the Mac app

Source: `design/explorer/app/test/ide/variants/v15-focus-peek.tsx` (line numbers below). The same values are in code in `apple/MacApp/Sources/BastionMacUI/Theme.swift`. A view takes every color, size and font from `Theme`.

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

## What part 3 changes (card A23)

A workspace that has a chat shows the window of the design:

- The middle pane is the chat: the list from the top down to the composer, and the composer at the bottom. An error of a chat command is one line in `del` just above the composer, with an "x".
- The chat tabs are in the center of the header. The header shows the branch of the workspace after the branch mark of the design (line 954), in place of the long line of part 2.
- The terminal tabs and the terminal are in the Terminal drawer: its head with the name of the workspace, the tab row (line 742), a line, and the terminal on `bg`. A terminal that was just opened, and the terminal "Setup", open the drawer by themselves.
- The dot of a workspace in the rail is the state of its agents (line 97). A workspace with no chat keeps the dot of its status, as in part 2.
- The icon bar draws the four marks of the design and its search mark from their outlines (lines 937 to 941).

A workspace with no chat, and the window with no workspace, show the terminals in the middle as in part 1. The Terminal drawer then says "The terminals are in the middle while no chat is open."

Not in the app yet, and so not in its pictures: the count of changed lines in the header ("+32 -4") and the badge of the Changes icon (the `git:` stream is not read yet), "Always allow", and the line height of 20 in the terminal (the terminal view sets its own from the font).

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

## The chat

The values are in code in `Theme.Chat` (`Theme.swift`), under the same names. The line is the one of `v15-focus-peek.tsx`. "Ours" marks a part that design 15 does not draw: it is made in the same language. A line height is the full height of one line of text.

The picture `v15-chat.png` shows three things that the app does not have: the button "Always allow" (CONTRACTS-3.md section 14, decision 17), the result "14 passed" at the right of a tool line (the app shows "done": it does not read the output of a tool), and the line "Opus 5.5 2:21 PM" under the approval card (a turn has its end line when it ended). The app adds one line to the card: what the agent says about the command, under the title.

| Part | Value | Line |
|---|---|---|
| Column | 680 wide, centered, 16 inside at each side: text is 648 wide. 40 above the first row, 48 under the last | 395 |
| Gaps | 36 above a message of the owner and above the answer after it. 16 between the blocks of one answer. 12 between the blocks of one text. 8 between the items of one list | 395, 414, 306, 311 |
| Empty chat | Text 16 `mute`, centered, 128 under the top padding | 397 |
| Message of the owner | "You" 12 `mute`, 8, the time 12 `faint`: a line of 18. 6 under it. Text 19 medium `text`, line height 28.5. Inline code 15 | 404, 409 |
| "Restore to here" | 12 `mute`, at the right of the "You" line, shown while the pointer is over the row | Ours |
| Text of the agent | 16 `body`, line height 27.2 | 306 |
| Bold | Semibold, `text` | 309 |
| Inline code | 13.5 monospaced `text`, white at 9 percent behind, radius 6, 2 above and under | 307 |
| Link | `text`, a line under it in white at 35 percent. Only `http`, `https` and `mailto` | 308 |
| Headings | 20, 17 and 16, semibold `text`, line height 1.4 times the size | Ours |
| List | The mark "•" or "1." in `faint`. The text starts 20 after it. 20 more for each level | 310, `parts.tsx` 254 |
| Quote | A bar of 2 in `line`, the text in `soft`, 14 from the left | Ours |
| Rule | A line of 1 in `line`, 8 above and under | Ours |
| Code block | 13 monospaced `body`, line height 20, on `surface`, border `line`, radius 10, 14 at the sides and 12 above and under. A head of 28: the language 11.5 monospaced `mute`, and "Copy" | Ours |
| Table | Cells 14, line height 22, 12 at each side and 6 above and under. Lines `line`, radius 10. The head semibold `text` | Ours |
| End of a turn | 12 `faint`, a line of 18, 10 between its parts. A status in `mute`, a failure in `del` | 418 |
| Notice | 13.5, line height 20: `mute`, a warning `amber`, an error `del` | Ours |
| "Working" | A dot of 8 in `amber` that pulses, 10, the text 14 `mute`: a row of 20 | 427, 428 |
| Tool group, closed | A head of 34: a chevron of 16, 10, the title 13.5 `mute` (`text` and white at 5 percent behind, radius 8, under the pointer). At the right: a check of 14 and "done" in `add`, or "failed" in `del`, or "<n> failed", or a spinner of 12 | 331 to 336 |
| Tool group, open | 4 under the head. A line of 1 in `line` at 7 from the left, the lines 20 after it. A line is 26 high: the verb 13.5 `mute` in a column of at least 62, 10, the name 12.5 monospaced `body`, the status 11.5 monospaced at the right | 273 to 286, 341 |
| Tool output | 12 monospaced, line height 18: the command in `body`, the output in `soft`, 6 above and under. 12 lines, then "Show all <n> lines" (12 `mute`). "The output was cut by the host." in `faint` | Ours |
| Reasoning | A line of 26: an icon of 16, 10, the title 13.5 `mute`, 10, the first line in `faint`. Open: the text 13.5 `mute`, line height 21 | 317 to 321 |
| Approval card | `surface`, radius 16, a border of 1 in `orange` at 50 percent, 20 inside | 353 |
| Approval title | A line of 20: an icon of 18 in `orange`, 10, the title 14 `soft`, 10, a dot of 8 in the color of the machine, 6, its name 14 medium `text` | 354 to 358 |
| Approval detail | 4 under the title: what the agent says, 12.5 `soft`, one line of 18 | Ours |
| Approval box | 12 under the title. `bg`, radius 8, a line of 1 in `line` inside, 14 at the sides and 10 above and under. 13.5 monospaced `text`, line height 20, "$ " in `mute`, the body in `soft`. At most 8 lines high, then it scrolls | 361 |
| Approval notes | 6 under the box, each a line of 18, 12: "<n> lines: scroll to read all" in `mute`, the two warnings in `orange` | Ours |
| Approval buttons | 16 under the box or the notes, 36 high, round, 8 apart. "Allow": `text` behind, 14 semibold in `bg`, 20 at each side, 40 percent when it is off. "Deny": 14 medium `soft`, 16 at each side | 366 to 373 |
| Key hint | 12 `mute`, 6 between its parts. A key cap: 10.5 medium `soft`, white at 4 percent behind, border `line`, radius 5, 6 at the sides and 1 above and under | 376, 125 |
| Composer | At most 712 wide, centered, 16 at each side, 24 under it. `surface`, radius 20, border `lineStrong`, white at 25 percent while it has the keyboard | 442, 443 |
| Composer text | 16 `text`, line height 24, 20 at the sides, 16 above. 2 lines at least, 10 at most. The placeholder in `#55555b` | 453, 455 |
| Control row | 32 high, 4 above, 12 under, 12 at the sides, 4 between two controls. Text 13: the model medium `text`, the effort `soft`. A pill is 28 high with 10 at each side, then 6 and an arrow of 14 in `mute` | 458 to 465 |
| Round buttons | Attach 28 with an icon of 16. Dictate 30 with an icon of 18, 8 after "Runs on". Send 32 with an icon of 16: `text` behind and the arrow in `bg`, or `raised` and `mute` | 467 to 477 |
| "Runs on" | 12 `mute`, a dot of 6 in the color of the machine, 6 between them | 470, 471 |
| Queue | Rows above the box, 6 apart, 8 above the box. A row: 32 high, radius 10, `surface`, border `line`, 12 at the sides, 8 between its parts. "Queued" 12 `mute`, the text 13 `body` on one line, an "x" of 14 in `mute` | Ours |
| Attachment | A chip: 28 high, radius 8, `raised`, 8 at the sides, 6 between its parts and between two chips, 8 to the text. An icon of 13 in `soft`, the name 12.5 `body` (at most 180 wide), the size 11.5 `mute`, an "x" | Ours |
| Chat tabs | In the center of the header, 4 apart. A pill: 32 high, radius 16, 14 at each side, the title 13 (at most 160 wide), 8, a state dot of 6. Selected: `raised` behind, `text`. Not selected: `mute`. Then "+": round, 28, an icon of 16 in `mute` | 961 to 978 |
| State dot | Needs you `orange`, working `amber` (it pulses), error `del`, unread `blue`. Idle: no dot in a tab | 97 to 103 |

## Part 6: review (cards A25a to A36b)

The values are in code in `Theme.Code`, `Theme.Review`, `Theme.Sheet` and `Theme.Usage` (`Theme.swift`), under the same names. The line is the one of `v15-focus-peek.tsx`. "Ours" marks a part that design 15 does not draw. The reference pictures: `v15-drawer-files.png`, `v15-drawer-changes.png`, `v15-drawer-checks.png`, `v15-rail-open.png`. Design 15 has no picture of the peek: its source is lines 538 to 606.

Where the contract and the design differ, the contract wins:

- The diff has two columns of line numbers, the old side and the new side (CONTRACTS-6.md 4.3). The design draws one.
- Added and removed lines are on `add` and `del` at 12 percent (4.3). The design uses 10 percent.
- A check shows the word of its state ("passed", "running"). The design shows a duration ("41s") that the host does not give.
- Code has four colors (comment, keyword, string, number: decision 3). The design also colors types, functions, properties and punctuation.
- The peek has no "⌘ click a name to follow it", and its foot has no "Spaces: 4" and no "UTF-8".
- The Files drawer has a filter field above the tree (the fuzzy file finder of ARCHITECTURE.md section 9). The design has none. The tree shows the letter of every git state, not only "M".

| Part | Value | Line |
|---|---|---|
| Code colors | Plain `#d0d0d4`, comment `#5c5c63`, keyword `#9db4ff`, string `#9ed6b1`, number `#f0c078`. Line number `#3f3f45`, of the cursor line `#f4f4f5`. Behind the cursor line white at 4.5 percent. A flash: `blue` at 28 percent | 77 to 95 |
| Code | 13 monospaced on `bg`, line height 22. Gutter 60 wide, the number right aligned with 20 to the code. 10 above the first line, 120 under the last, 40 at the right | 592, `parts.tsx` 114, 133, 138 |
| Find and go to line | A bar of 320 by 36 at the top right of the code, 8 from the edges: `raised`, radius 8, border `lineStrong`, text 13, count 11.5 `mute`. A match: `amber` at 30 percent behind | Ours |
| Editor notice | A line of 32 above the code: `raised`, text 12.5, 16 from the left: read-only `soft`, changed on disk `amber`, an error `del` | Ours |
| Drawer body | 10 at each side of the rows, 16 under the tree. A row has radius 8, `hover` when selected, `hoverWash` under the pointer | 830, 621 |
| Files filter | 30 high, `raised`, radius 8, an icon of 14 in `mute`, text 13, 8 under it | Ours |
| Tree row | 29.5 high (13 with 5 above and under). Left: 8 + 14 for each level. A chevron of 14 in `faint`, 8, an icon of 16 (folder `mute`, file `soft`), 8, the name 13. The letter of the state 10.5 monospaced at the right, 10 from the edge | 621 to 637 |
| Tree colors | Clean `soft`. Modified and renamed `amber`. Added and untracked `add`. Deleted and conflict `del`. Ignored roots `mute`. The open file `text` | 622, CONTRACTS-6.md 3.2 |
| Peek | 80 percent by 76 percent of the middle pane, centered, `surface`, radius 16, border `lineStrong`, over black at 62 percent | 545, 547 |
| Peek head | 44 high, a line under it. 12 from the left, 8 between parts: back (icon 16 in `soft`, 30 percent when off), the file icon 16, the path 12.5 monospaced (folder `mute`, name `text`). Right, 8 from the edge: "Open full" (12.5 `soft`, icon 14, 28 high, 10 at each side), 4, the close button with the key cap "esc" | 551 to 568 |
| Peek tabs | 36 high, a line under it, 8 from the left, 2 apart. A tab: 26 high, radius 6, 12 monospaced, 10 at the left, an "x" of 12, 4 at the right. Selected: `hover`, `text`. Else `mute` | 571 to 584 |
| Peek foot | 28 high, a line above it, 16 at each side, 16 between parts, 11 `mute`: the language, a status. Right: a dot of 6 in the color of the machine and its name | 594 to 600 |
| Change row | 35.5 high (13 with 8 above and under), 10 at each side, 8 between parts: an icon of 14 in `soft`, the name 13 `text`, the folder 11.5 `mute`, the counts at the right. 10 under the list, then a line | 659 to 672 |
| Counts | "+12 -3": 11 monospaced, "+" part `add`, "-" part `del`. Above 999: "4.1k", "22k" | 133, `parts.tsx` 17 |
| Diff | 11.5 monospaced on `bg`, line height 20, 8 above and under. A hunk head: `mute`, 16 from the left, a row of 28. Two number columns of 40 (old, new), right aligned with 8, `faint`. A sign column of 16. Added: `add` at 12 percent behind, text `#c3ecd2`. Removed: `del` at 12 percent, text `#f6c0ba`. Context: `soft` | 677 to 702, CONTRACTS-6.md 4.3 |
| Check row | 41 high (14 with 10 above and under), 10 at each side, 12 between parts: an icon of 16 (passed `add`, running `amber` and pulsing, failed `del`, skipped `faint`), the name 14 `text` (`mute` when skipped), the word 11.5 monospaced `mute` at the right | 716 to 729 |
| Header parts | 12 between two parts at the right of the header, text 12. A chip or small button: 22 high, radius 6, 8 at each side, `raised`, text 11.5 (monospaced for "#412" and "localhost:3000", medium for "Push", "Open PR", "Rebase") | 981, ours |
| PR chip | "#<number>": open `add`, draft `soft`, merged `blue`, closed `mute` | CONTRACTS-6.md 5.5 |
| Behind | "Behind origin/main by 3" in `amber`, 8, the button "Rebase" | Ours |
| Port link | "localhost:3000" in a chip: `soft`; with an open forward `text` and a dot of 6 in `add`; opening `mute`; failed `del`. At most 3, then "+n" | Ours |
| Archived group | 12 above. A head of 16.5: "Archived" 11 medium `mute`, the count `faint` at the right, 8 at each side, 4 under. A row of 33.5: a dot of 7 in `faint`, 10, the name 13 `soft`; at the right, 11: the date `mute`, "Restore" `text`, "Delete" `del` | 218 to 250 |
| Rail count | A round badge of 14 on `blue`, 9 semibold in `bg`, 4 at each side for two digits | 1018 |
| Sheets | `surface`, 24 inside. Title 15 semibold, 16 under it. Text 13 `body`, line height 19. A field: 28 high, `raised`, radius 8, 10 at each side. A button: 28 high, radius 8, 13 medium, 14 at each side, 8 apart: `raised`; the main one `text` with its title in `bg`; one that destroys `del` with its title in `bg` | Ours, as the sheets of part 2 |
| Limit line | Above the composer: `surface`, radius 10, a border in `orange` at 50 percent, the text 13.5 `body`, then the buttons of a sheet | Ours |
| Usage sheet | 960 by 640. Tabs: pills of 28, 12 at each side, 13, 4 apart; selected `raised` and `text`. Buckets: input `blue`, cache read `faint`, cache write `mute`, output `add`, reasoning `amber`. Other series in turn: `blue`, `add`, `amber`, `orange`, `del`, `soft`. Grid cells: `blue` from 0 to 100 percent on `raised`, radius 3, 2 apart. Table rows 28, 12 | Ours |

Every picture of a part 6 test is in `apple/MacApp/.build/shots/`, named `<card>-<name>.png` (the card files list them).

## Fonts

Design 15 uses Inter and JetBrains Mono. The app uses the system font and the system monospaced font, and bundles no font file (CONTRACTS.md section 13, item 13).

## Motion

- A working dot fades between 100 and 35 percent, 1.6 seconds for one round (`globals.css`, `ide-pulse`).
- A drawer slides 24 points from the right and fades in, in 200 ms (line 802).
