# A902 report: the dock in AppKit, a spike

Date: 17 Nov 2026. Package: `apple/DockSpike` (AppKit, Foundation, BastionKit by path; no new dependency).

Short answer: a VS Code style dock in AppKit is our own code of about 1,600 lines, and it is not risky. The model and the drag took the time I expected. The look took longest, because CSS `box-shadow`, tab sizes and the hover rules of the web each need care in AppKit. What the spike skips (real panels as views, keyboard, VoiceOver, motion) is about as much work again.

## What works

- **The model** (`Sources/DockModel/Layout.swift`, no AppKit): a tree of splits (axis, children, fractions) whose leaves are groups (tabs in order, the one in front). Operations: add, activate, close, move into a group at an index, move onto an edge (a new group beside it), resize a sash with a minimum, maximize and restore. Cleanup: an empty group goes, a split of one child is replaced by the child, a split inside a split of the same axis joins it, and a group that goes leaves its room to the one before it (else after), as VS Code does. `Codable` reads like the tree (`{"axis":"row","children":[…],"fractions":[…]}`, `{"id":"g2","tabs":[…],"active":…}`). `isSound` checks a saved file before use. The default layout is the web's `buildDefault`: Workspaces 272 points, the chats, then Changes, Files, Checks and Search 470 points wide over the terminals 250 points high.
- **The view** (`DockView`, `GroupView`, `Look.swift`): groups with their tab bars in the `soft` look (Graphite, Clay: groups apart by the gap, round corners, the outline, lit top edge and shadows of `panelShadow`, rounded tabs on `raised`) and the `cursor` look (flush groups with one line between them, square tabs, the accent top edge and side lines, the tab in front in its panel's color). The work (chats, files) sits on `work`, the tools on `frame`. Sashes drag in both looks. Each tab has its count or host, a close button (on the tab in front, and over the end of a hovered one, as on the web), and a "+" at the end of the bar that lists the closed panels and "Reset the layout". Tabs that do not fit dissolve under the "+". A double click on a tab maximizes its group and another restores it. A title bar as the web's header.
- **The drag** (`mouseDown`, `mouseDragged`, `mouseUp`; no `NSDraggingSession`): after 4 points the tab follows the pointer as a lifted card (`cardShadow`); the target shows as Dockview shows it: the whole group to join it, the half on the side of an edge, or the tab it goes before in a tab bar. The tab left behind waits, faded. A drop applies the model operation, Escape cancels. A click brings a tab forward; a press that becomes a drag does not, so the group keeps its tab in front, as in the web's picture `v11-drag-right`.
- **Saving** (`LayoutStore`): JSON written on each change (a sash on release), read at start; an unreadable or unsound file is logged with its cause and the default is used. "Reset the layout" in the "+" menu and the View menu (⌘R).
- **Tests**, 22, all `a902_`: 16 on the model (every operation, the cleanup, placement, a round trip through JSON, the store), 6 that drive the real view in an offscreen window with `NSEvent`s: Files dragged onto the right edge of the chats makes a new group there; the target while dragging (edge, middle, bottom) and Escape; a drop on a tab bar; double click to maximize; a sash drag and the close button; the close of a tab not in front works only once it shows.
- **The pictures**, 13 PNGs at 1512 × 945 points (3024 × 1890 pixels, as the web's), drawn by `swift run --package-path apple/DockSpike DockSpike --shots <folder>`. Each one is reached with real events from the default layout, not by setting the model:
  - `a902-default-graphite.png`, `a902-default-cursor.png`, `a902-default-clay.png`
  - `a902-files-right-{graphite,cursor}.png`: Files dropped on the right edge of the chats
  - `a902-terminal-below-{graphite,cursor}.png`: the terminal "tests" dropped under the chats
  - `a902-chat-into-tools-{graphite,cursor}.png`: "Review before merge" dropped on the tab bar of the tools
  - `a902-maximized-{graphite,cursor}.png`: the chats group maximized
  - `a902-dragging-{graphite,cursor}.png`: Files on its way, the right half of the chats lit

  They are 3.3 MB together, over the 2 MB limit, so they are not committed: they are in `/tmp/a902-shots`. The command above draws them again in a few seconds.

I compared each picture with the web's (`v11-wide`, `-drag-right`, `-drag-bottom`, `-split-chats`, `-maximized`, `-close-hover`), at 1:1 for the tab bars, over three rounds. Fixed on the way: tabs spaced twice the web's (every tab kept room for its close button; the web keeps it on the tab in front only); a "+" pushed out of a full group; a dragged tab hard to see on the lit target (now with the card's edge and shadow); the group's tab in front changing when a background tab was dragged out; no branch glyph in the title bar. Where the pictures still differ from the web's: the web pictures predate the themes as values, so their panels are a little lighter (`#1e1e1d` there, `frame` `#1a1a19` here) and their outline fainter (the tokens' line is the text at 9 percent); the chat's state dot (apricot, not a token) is left out; the three window buttons are grey (see "Not sure").

## Lines

1,578 lines of code, 1,998 with comments and blank lines (the card asked for about 1,500).

| Part | Lines of code |
|---|---|
| Model: tree, operations, cleanup, placement, coding | 275 |
| View: tokens to AppKit, tab art, groups, dock, sashes, overlay, panels, title bar | 600 |
| Drag: in the dock and the group, target and highlight | 145 |
| Event driver for tests and pictures (`Pointer`) | 54 |
| Saving: the store, load and save in the app | 40 |
| The program: window, menu, `--shots`, `DockScene` | 165 |
| Tests | 300 |

## What was hard, and what I would do differently

- **CSS shadows by hand.** The tokens are CSS `box-shadow` items. `NSShadow` has no spread (I shrink the shape that casts it), ignores the flip of a view (a CSS `y` of 18 is a height of -18), and has no inset shadows (drawn as even-odd bands). It works and matches. The real card should put this in one small `Depth` helper, as here, and test it with a pixel check.
- **The hidden close button.** On the web a tab not in front has its close button at opacity 0: it takes no room and catches no click until hovered. My first version counted a press there as a close, which broke the drag of a short tab such as "Files". A test caught it.
- **Activation.** I first brought a tab forward on the press. Dockview does it on the click, so dragging a background tab leaves the group as it was. Seen only by comparing pictures.
- **`layout` is taken.** `NSView.layout()` clashes with a property `layout`: the dock's model is `model`.
- **Geometry in the model** needs `CoreGraphics` for `CGRect`. That is fine for BastionKit (it is on iOS too), and rule 9 forbids only AppKit.
- **Offscreen events.** `NSWindow.sendEvent` would try to make an offscreen window key. `Pointer` does what the window does instead: it hit-tests the frame view and sends the drags and the release to the view that got the press, as `A41ClickTests` in the Mac app already does.
- **Differently in the real card:** keep sizes of the side columns in points, not fractions, so a wider window grows the chats and not the sides (VS Code and Dockview do this); bring back the tab used before on close (most recently used), not the neighbor; and host each panel as a real `NSView` moved between groups, never rebuilt, so a terminal keeps its state. That last one is the biggest part the spike does not touch.

## What the real dock still needs

| Missing | Estimate |
|---|---|
| Real panels as views: each panel an `NSView` (or `NSHostingView`), kept alive when hidden, moved between groups on a drop without being rebuilt | 1 day |
| Keyboard: ⌃Tab through tabs, ⌘W close, ⌘1–9 to a group, move a tab to the next group, Escape out of maximize | 1 day |
| Focus: the group in front marked, first responder into the panel and back, focus kept across a drag | 1 day |
| A tab menu: right click (close, close others, close to the right, split right or down, maximize) and the overflow list of hidden tabs (Dockview's "⌄ n") | 1 day |
| VoiceOver: tab groups and tabs with their close action, sashes as splitters, the drop announced | 1 to 1.5 days |
| Motion: tabs that slide on a reorder, groups that grow on a split or a close, with Reduce Motion | 1.5 days (needs layer-backed views) |
| Drops on the edges of the whole dock (a group as wide or high as the window) | 0.5 day |
| Sides that keep their width on a resize, most recently used tab on close, a saved layout per workspace with a version | 1 day |
| Tab overflow that scrolls to the tab in front | 0.5 day |
| Dragging between windows, and a tab torn off into a new window | 2 to 3 days, with `NSDraggingSession` across windows; I would leave it out of step 2 |

## Proposal for the cards of step 2

In this order, each one with tests and pictures in the kept themes:

1. **The dock model in BastionKit**: `Layout` from this spike, plus sides in points, most recently used on close, edges of the whole dock, a versioned saved format per workspace. Plain values, Sonnet can build it. 1 day.
2. **The dock view**: groups, tab bars in all six shapes, sashes, maximize, the "+", panels hosted as real views (empty tabs with their titles, as step 2 asks). 2 days.
3. **The tab drag**: targets, highlight, the lifted tab, Escape, drops on the edges of the whole dock, the event tests. 1 day.
4. **Saving and reset**: per workspace, a bad file logged and replaced, "Reset the layout" in the "+" menu and the Dev menu, the pictures `-reset` and `-reloaded`. Half a day; it can join card 1.
5. **Keyboard, focus and the tab menu.** 2 days.
6. **VoiceOver for the dock.** 1 to 1.5 days.
7. **Motion**, once panels exist, so it is judged on real content. 1.5 days.

Dragging between windows waits until after step 4. The window, the workspaces list, the command bar, the status bar and Settings of step 2 can go beside cards 2 to 7: they only need the dock's API.

## Lengths that the tokens do not have yet

Each is a named constant in one place, `Metrics` in `Sources/DockUI/Look.swift`, with the web's value; the real card can move them into `StyleTokens`:

- Window: `titleBar` 44, `titleLead` 96, `titleSpacing` 12, `windowTitle` 14, `branchFont` 12.5, `branchGlyph` 13, `branchSpacing` 6, `lightsLead` 20, `lightsSpacing` 20.
- Tabs: `tabFont` 13, `asideFont` 12, `monoTabFont` 12.5, `tabPadding` 10, `tabSpacing` 8, `asideTuck` 2, `accentEdge` 2, `closeButton` 20, `closeGlyph` 13, `closeOverlap` 6, `plusButton` 28, `plusGlyph` 15, `plusLead` 4, `iconStroke` 1.6, `fade` 28.
- Groups: `line` 1, `minGroup` 100, `sashGrab` 6.
- Drag: `dragThreshold` 4, `edgeZone` 0.2, `dropFillAlpha` 0.07, `dropBorderAlpha` 0.22, `dropRadius` 12, `ghostAlpha` 0.92, `draggedTabAlpha` 0.5.
- Placeholder: `contentInset` 20, `contentTitleGap` 8, `contentTitle` 15, `contentText` 13, `contentLeading` 22.
- Default layout (in the model, `Layout`): `leftWidth` 272, `rightWidth` 470, `bottomHeight` 250.

## Not sure

- The three window buttons in the pictures are grey: an offscreen window of an app that is not active draws them so. Making the window or the app claim to be active did not change them, so they stay grey. A window on the screen has its own, in color.
- I did not open the program on the screen (the rule for this run: never take the screen). The window, its menu, the hover states, the cursor over sashes and the "+" menu are built but seen only through tests and pictures.
- A clean build of the package also builds BastionKit, which prints one warning of its own (`Tools/OAuthCatcher.swift:410`, a Sendable capture). DockSpike's own code builds with no warning. I did not touch BastionKit.
- The theme faces (Geist for Cursor, Newsreader for Clay's headlines) are not bundled: the spike uses the system font everywhere.
