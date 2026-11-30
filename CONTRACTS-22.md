# Bastion: contract of part 22, the look of testing-ui on the Mac

**What it builds.** What the owner asked on 27 Nov (notes `notes/2026-11-27-owner-notes-home-sidebar.md`, hs-1 to hs-3): the Sidebar, Home and the Notion layout of testing-ui (PR #137 on main, #156 on develop) in the Mac app, and every look option of testing-ui as a setting of the Mac app: all the themes, the colors, the layout, and all twenty looks of the status bar ("the bottom bar").

**The reference is testing-ui, file by file.** Every section names the web file it ports. The lead runs it at http://localhost:4361 (a clone has no `node_modules`; do not install). The pictures the lead took on 27 Nov, in the Notion theme and layout, are in `design/reference/part22/`: `web-workspace.png` (the Sidebar), `web-home.png` (Home, Overview), `web-settings-*.png` (Theme, Appearance, Status bar). The Mac app of the same day, for comparison: `mac-workspace.png`, `mac-dashboard.png`.

**Cards.**

| Wave | Card | What | Writer |
|---|---|---|---|
| 1 | E2201 | The lines each workspace adds and removes (section 3) | Opus sub-agent |
| 1 | A2201 | The Notion parts in SwiftUI (section 4) | Opus sub-agent |
| 1 | A2202 | The Notion theme, its tabs, and the Layout row (section 2.1, 2.2) | Opus sub-agent |
| 1 | A2203 | The status bar's looks, the first ten (section 2.3) | Opus sub-agent |
| 1 | A2205 | The Sidebar (section 5) | Opus sub-agent |
| 2 | A2204 | The status bar's looks, the last ten (section 2.3) | Opus sub-agent |
| 2 | A2206 | Home: the place right of the Sidebar (section 6) | Opus sub-agent |
| 2 | A2207 | Home's Overview in the Notion layout (section 7) | Opus sub-agent |
| 2 | A2208 | Code colors (section 2.4) | Opus sub-agent |

No two cards of one wave change the same file. Wave 2 starts from the merge of wave 1.

**The lead wrote** (a card does not change them): the two protocol blocks (section 3.1) and the generated Swift; `AppearanceSettings.layout`, `PageLayout` and `AppearanceSettings.layoutDidChange` in `Settings/Pages/AppearancePage.swift` (section 2.1; card A2202 adds the row on the page); `Home/HomeActions.swift` (section 6.1).

**Words.** Every text a person reads says Bastion, never Bastion. The code keeps the name Bastion.

**Where the settings live.** As every look setting of the app today: in the app's defaults (`SettingsDefaults.app()`), not on the host. The owner's rule of 27 Nov ("all data on the 14") would move them to the host; that is an architecture change that waits for his go, and this part does not start it. No card stores anything new on the 16's engine.

**Metrics.** A card puts its sizes in a `Metrics` enum of its own file (as `SettingsMetrics`), with the web's values. `Theme.swift` is not changed in this part.

## 1. Limits

None new. A2205 and A2207 show what the app already holds; nothing new is polled.

## 2. Every look option in Settings

### 2.1 Layout (lead, then A2202)

1. **The value** (lead): `AppearanceSettings.layout: PageLayout` (`classic`, `notion`), saved under `settings.appearance.layout`, Classic at first, in "Restore the defaults". A change posts `AppearanceSettings.layoutDidChange`. Everything that draws differently in the Notion layout reads `AppearanceSettings.current.layout` and redraws on that notification.
2. **The row** (A2202): Settings → Appearance, first row, the web's `appearance.layout` (`testing-ui/app/variants/v11-settings.ts` 209-219): "Layout", the description "How pages are built. Notion draws them in Notion's style: clean rows, tags, callouts and toggles, with few boxes.", a segmented control Classic | Notion, as `web-settings-appearance.png`. The search of Settings finds it ("layout", "notion", "classic").
3. **What the Notion layout changes in this part:** the Sidebar (section 5) and Home's Overview (section 7). Every other page keeps its drawing, as on the web (`design/notion-layout.md`, "Pages built so far").
4. **The Classic layout keeps today's list of workspaces** (card A11's, organizations and projects). On the web the new Sidebar shows in both layouts; on the Mac the old list stays in Classic because it is the tested one and holds what the new Sidebar moves elsewhere. The owner picks the Notion layout with any theme.

### 2.2 The Notion theme and its tabs (A2202)

1. **The theme** `notion`, as `testing-ui/app/variants/theme-explorer.tsx` 67: "Notion", "Notion's warm greys, flush panels and quiet tabs with a line in the text color under the one in front.", colors `#252525 #191919 #262626 #d4d4d4 #9b9b9b #2383e2`, shape `notion`, face `system`. `Themes.all` takes the web's order (…, terminal, notion, affect).
2. **The shape** `TabShape.notion` with `ShapeSpec` "Notion", "Quiet tabs with a line in the text color under the one in front": panel radius 0, tab radius 6, tab margin block 6, inline 1, button radius 6, split line, gap 8, bar 40, no fill in front. Its edge is a new `TabEdge` case: a 2-point line in the theme's text color under the tab in front, in the quiet text color in a group that is not in front, and a soft pill (the `press` wash) under the pointer (`theme-explorer.css` 16-32). The Theme page's Tabs choice lists it; the window in small (`ThemePreview`) and the theme's swatch draw it.
3. **The preset.** Picking the Notion theme (the grid, the command bar, `--theme notion`) also sets the layout to Notion, as the web's `setTheme` (`theme-explorer.tsx` 110). Picking any other theme keeps the layout.
4. **The golden values.** `node scripts/gen-style-golden.mjs <typescript.js> > apple/BastionKit/Tests/BastionKitTests/A901StyleGolden.swift` again, so `A901`'s check covers the Notion theme. That regenerated file is the only test file of before that a card of this part changes.

The six colors and every other Panels row (split, depth, gap, corners, lines, tab bar height, line under tabs) are on the Mac already (card A906); A2202 checks that each works with the Notion theme.

### 2.3 The status bar's twenty looks (A2203, A2204)

1. **The looks** are the web's (`testing-ui/app/variants/statusbar/catalog.ts` 78-99, one file each in that folder): classic, quiet, hairline, islands, powerline, meters, rings, tmux, chips, instrument (A2203); timing, glass, pulse, breadcrumb, sentence, icons, mood, menubar, unfold, well (A2204). Each with the web's name and note, in the web's order, in `StatusBarLooks.all` (card A2203; `StatusBarCatalog.styles` keeps Classic, the default).
2. **One set of items, twenty looks.** Every look draws the same items the owner turned on, in the same order and on the same side; a click on an item opens its menu above it and a right click opens the bar's menu, in every look. Only how the bar and its items are drawn changes: height, background, separators, item shapes, words or icons, hover. A look that the web animates (pulse, unfold) follows the Motion setting: with less motion it stands still.
3. **A2203 makes the bar draw by look** (today `StatusBarView` always draws Classic and never reads `settings.style`): one value per look, each in its own file under `StatusBar/Looks/`, that `StatusBarView` and `StatusBarItemView` ask how to draw. Classic stays exactly as it is now (its tests pass unchanged). A2203 leaves a list of looks in one file, `StatusBar/Looks/StatusBarLooks.swift`, that A2204 adds its ten to.
4. **The page.** Settings → Status bar → Style lists all twenty, each with its note, and the bar in small at the top of the page shows the look picked (`web-settings-statusbar.png`). The window's bar changes at once.
5. **The height.** A look taller or shorter than Classic changes the height of the bar in the window; the panels above make room.

### 2.4 Code colors (A2208)

The web's group "Code colors" of the Theme page (`v11-settings.ts` 308-309, `testing-ui/app/shared/code-colors.ts`, `highlight.ts`): the choice of the 16 presets, then one color row per role of code that the web lets the owner change. The editor and the diff take the colors at once. They go with every theme, as on the web (`Customs.code`). "Restore the defaults" puts the first preset back.

### 2.5 Not in this part

- **Light or dark.** The web draws the three cards and changes nothing: every theme is dark. Not on the Mac either.
- **Interface font.** Inter and Geist are not bundled in the app (`docs/SWIFT-PORT.md` section 5). Waits for the fonts.

## 3. The lines of each workspace (E2201)

### 3.1 The protocol (written by the lead)

`GitState.lines_added` (11) and `lines_removed` (12), and the same two in `WorkspaceProgress` (9, 10), all `optional uint32`. Not sent on protocol 1 (`rewrite_git_state` in `engine/net/src/version.rs` clears them, as `uncommitted`).

### 3.2 The engine

1. **What is counted:** `git diff --numstat <merge base>` in the worktree, where the merge base is `git merge-base HEAD origin/<base branch>` (the local `<base branch>` when the project has no origin): the lines added and removed by the branch's commits and by the changes not committed, as Conductor's list shows them. A binary file counts no line. Untracked files count no line.
2. **When:** in `git_state` (`engine/work/src/git_stream.rs`), beside `uncommitted`, at each look of the loop that already runs for every workspace (CONTRACTS-17.md 8). One more git call per look; no new loop, no new interval.
3. **A count that fails** (no merge base, a git error) leaves both fields unset, logs the cause once per change as `uncommitted` does (`failed_look`), and the state still comes.
4. **Progress:** `WorkspaceProgress.lines_added` and `lines_removed` copy the workspace's last git state (`GitWatch::latest`), so an app has them for every workspace.
5. The diff output can be huge: read it through `tools::run_via_file` or a capped run, and sum line by line; never hold more than the tool's cap.
6. Tests `e2201_`: a branch with commits and uncommitted changes gives the sum; a clean branch at its base gives 0 and 0 (set, not unset); a binary file counts nothing; no merge base leaves them unset; protocol 1 gets them cleared; the progress carries them.

## 4. The Notion parts (A2201)

`testing-ui/app/notion-layout/notion.tsx` and `design/notion-layout.md` ("The values", "Parts") in SwiftUI, in new files under `apple/MacApp/Sources/BastionMacUI/Notion/`: `NotionPage` (the centered column, up to 1,120 wide, 4% side padding between 20 and 56), `NotionHeading` (with its count), `NotionTag`, `NotionStatus` (a dot, a spinner while it works), `NotionCallout` (icon, words, actions, tinted by tone), `NotionButton` (primary, secondary, ghost), `NotionCaret` and `NotionFold` (opens in place), `NotionSegmented`, `NotionFacts`, `NotionSpinner`, and `NotionTone` (default, gray, blue, green, orange, yellow, red, purple) with Notion's dark tag colors and their fixed meaning (green done, blue works, orange waits for you, red failed, yellow paused, purple a task to do).

1. Every color comes from the theme in front (`StyleTokens`) except the tones' fills, which are Notion's own, as on the web.
2. Type sizes, weights, spacing and radii are the web's (the tables of `design/notion-layout.md`), in a `NotionMetrics` enum.
3. Motion (fold, spinner) follows `Motion` and the Motion setting.
4. Every part has an accessibility label and is reached with the keyboard where it can be clicked.
5. A sheet of every part in every tone, in the Notion theme and in Graphite, as pictures from a test.

## 5. The Sidebar (A2205)

The web's `testing-ui/app/variants/v11-sidebar.tsx`, as `web-workspace.png`, shown in the dock's workspaces tab while the layout is Notion. In Classic the tab shows today's list (2.1 rule 4). The tab's title is "Sidebar" in the Notion layout and "Workspaces" in Classic.

### 5.1 From the top

1. **The host chips** (Home Mac, This Mac), as today, only while there is more than one host. The list shows the workspaces of the host picked, as today: no workspace of another host is mixed in, so no row carries a Mac's letter (the web's letter "W" is left out).
2. **Search row** "Search in the branch" with ⇧⌘F at its right: opens the Search tab (`DockWindowController.showSearch()`) and leaves Home.
3. **Home row** (a house): asks the window for Home (`HomeActions.showHome`), lit while Home is on (`HomeEvents.didChange`).
4. **Needs you row** (a tray): asks for Home on Needs you (`HomeActions.showNeedsYou`); its count is the count of the page "Needs you" (CONTRACTS-17.md 10.4), in an apricot pill, hidden at 0.
5. **New workspace row** (a plus), a Mac addition: a menu of the organization's projects, each with its icon, then "Add a project…". Picking a project makes a workspace as the old list's "+" does. ⌘N is unchanged.
6. **The groups by status**, each a small heading with its count and a fold triangle: "In progress", "In review", "Done" (folded at first), then "Archived" (folded), each hidden when empty. The group of a workspace comes from its stage (`WorkState.progress`): no stage yet, idea, building and ready for PR are In progress; in review and ready to merge are In review; merged and closed are Done. The fold of each group is kept in the app's defaults.
7. **A row:** the project's icon (5.2) with the agent's state on its lower right corner (the old list's mark, the same states), the workspace's name on one line, cut with "…", and at the right "+added −removed" in the green and red of the diff, from `WorkspaceProgress.lines_added`/`lines_removed`, in the web's short form ("+5.6k", "−4.2k"); nothing while they are unset. A failed setup keeps its "Try again" and "Discard"; a workspace that retries keeps its mark. The row's menu is the old list's (project settings among its items).
8. **The selected row** has the wash of the web; while Home is on it is drawn lighter, as the web's.
9. **The hover:** one background that slides from row to row (not one per row), the name shrinks to 97% toward its end and the icon grows to 104%, as the web's 67-73 and 207-262. With less motion (the Motion setting or the system's), the background jumps and nothing grows.
10. **The footer:** the organization's initial and name, as today, and at its right "N% used", the 5-hour window of the account in front (the number the status bar's usage item shows), hidden while unknown.

Picking a workspace, from this Sidebar or from the old list, leaves Home (`HomeActions.leaveHome`) before it shows the workspace.

### 5.2 Project icons

No project has an icon yet (the engine finds none: `docs/TODO.md` 50.1 is not built). A project's icon is a glyph and a Notion color, chosen from its ID so it never changes between runs: the glyphs of the web's `projectIcon` set (`v11-sidebar.tsx` 9-46, in SF Symbols that look the same), the colors of the Notion tones. Picking one by hand (`docs/TODO.md` 50.2, the Icon tab) is not in this part: it needs the engine to keep the pick on the host.

### 5.3 Tests and pictures

Tests `a2205_`: the groups from each stage; the counts; the lines' short form and their absence; the fold kept; Home and Needs you rows send their actions through the responder chain (a test responder catches them); a pick sends `leaveHome` then selects; the Classic layout still shows the old list (every `a11_`, `a914_` and `a1711_` test passes unchanged); the switch of layout redraws the tab at once. Pictures from the fixture in the Notion theme and in Graphite with the Notion layout, compared by the builder with `web-workspace.png`.

## 6. Home (A2206)

The web's `v11-home-mode.ts` and its use in `v11-graphite-dock.tsx` (1568-1586, 1675-1733), as `web-home.png`.

### 6.1 The actions (written by the lead)

`Home/HomeActions.swift`: the `@objc` protocol `HomeActions` (`showHome(_:)`, `showNeedsYou(_:)`, `leaveHome(_:)`) and `HomeEvents.didChange` (object: the window, `userInfo["on"]: Bool`). A view asks with `tryToPerform(#selector(HomeActions.showHome(_:)), with: self)`; `DockWindowController` conforms and answers.

### 6.2 The place

1. **Home is a place, not a tab.** While it is on, everything right of the Sidebar's group is the Dashboard (its row of pages and the page in front), over the dock; the tabs, tools and terminals wait behind it as they were. With no Sidebar in the dock, Home fills the whole stage. Home is a `DockRootOverlay` so the window does not take it for a sheet.
2. **It is the Dashboard's model,** the one the Dashboard tab shows, drawn a second time; the page picked in Home is the page of the tab too. A page that asks the hosts when it comes forward asks when Home shows it (`cameForward`), as when its tab comes forward.
3. **On:** the Sidebar's Home row (Overview) and Needs you row (Needs you); a house button at the right of the title bar, in both layouts; the command bar's "Home" and "Home: Needs you"; ⇧⌘H. **Off:** a workspace picked (`leaveHome`), the search row, the house button again, the command bar's "Home" again. Home is never saved: the app always opens on the workspace.
4. **The title bar while Home is on:** "Home" with the house glyph in place of the workspace's name and branch; the PR button, the commit button, the line counts and the host chip hide; the house button is lit.
5. **The Dashboard tab stays,** for the owner who wants it as a tab; "Dashboard" in the "+" menu and the command bar still opens it.
6. **The page row in the Notion layout** is the web's (`web-home.png`): quiet words, the page in front underlined in the text color, counts in tag pills; the "N running · N need you" pill at the right as today. In Classic, today's row.
7. Tests `a2206_`: each way on and off; the overlay's frame beside the Sidebar on the left, on the right, and with no Sidebar; the title bar's items; the page shared with the tab; `cameForward` on show; nothing saved; the window's sheets still open over Home.

## 7. Home's Overview in the Notion layout (A2207)

The web's `testing-ui/app/notion-layout/home.tsx`, as `web-home.png`, built from the parts of section 4. It is the Overview page while the layout is Notion; in Classic, today's Overview (card A955) is unchanged.

1. **Top line:** the day and the time (`DashboardModel.title`); "Since you looked" with three tags, done, need you, failed, from the events the Classic Overview counts (`DashboardModel.events`); at the right "N agents at work" when any runs.
2. **Needs you**, with its count and one tag per kind (decide, test, do): one short list, at most 4 rows then "N more", and "Open Needs you" at the right of the heading. Decide: the approvals and failures of `DashboardState.asks`; test: the test items of `WorkspaceProgress.tests` (`NeedsYouTestsModel`); do: what the Needs you page lists as to do (failed setups, Macs to update). **A row is answered in place through the same models and the same rules as the page "Needs you"** (cards A959 and A1712): the item in front pinned while it is answered, an approval's buttons live only 0.8 s after it shows (the delay restarts when its words or place change), "Sending…" until the host answers, the whole command shown and compared, never its first line only, keyed by host, chat and request. A row that cannot show its whole command opens the page instead of offering Allow.
3. **Workspaces**, with the count and "All N" (opens the Sidebar's list): the workspaces touched last, most recent first, at most 6: the project's icon (5.2), the name, how long ago, the stage as a tag (Building, Waits on you, Stuck, In review, Merged: the words of `NeedsYouStageWords`), `progress.next` as the line beside it, and "N running" from the workspace's ports (`NeedsYouWorkSource.ports`). A click opens the workspace (and leaves Home).
4. **Limits:** each account's 5-hour and week windows as two meters with their percentages, the account's name, organization and plan, from `UsageSummary`, loaded when the page shows. No dollars: the app keeps no cost of a turn (card A955).
5. **Running:** the servers of each workspace, by project, from the ports the hosts report (`ListeningPort`: the port, the command, the host): a card per workspace with one row per port; the heading says how many on how many Macs. Browsers, containers, memory, who started a server, "Keep yours", "Left behind" and "Stop all" are left out: no host reports them yet (`docs/TODO.md` 41).
6. **Two columns** from 1,000 wide (Needs you, then Workspaces and Limits side by side, on the left; Running on the right), one column under it, as the web.
7. Tests `a2207_`: each block from a sample; the empty states ("Nothing needs you", no workspace, nothing runs); the answer rules of rule 2 (the same tests as A959's, on this page); the Classic layout keeps the old Overview. Pictures from the fixture in the Notion theme, compared by the builder with `web-home.png`.

## 8. Not in this part

The iPhone (it has its own design), picking a project's icon (50.1, 50.2), the other Dashboard pages in the Notion layout (the web keeps them Classic too), Security and Bookmarks pages, Light or dark, Interface font, merging the workspaces of several hosts in one list, moving the look settings to the host.
