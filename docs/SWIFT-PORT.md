# Moving the testing UI into the Mac app

Date: 17 Nov 2026. Asked by the owner in note 83 (`notes/2026-11-17-owner-notes-ndjamena.md`). Status on 18 Nov: cards A901 to A925 and E901 merged. The dock window is the app's only window and wears one set of values, the web's: design 15 ("Focus"), its window, its tests and its values are gone (A920, A921). Every panel is the real view in the web's look, Search included (E901 in the engine, `CONTRACTS-9.md`; A923 the tab); the command bar opens with ⌘P (A922); two chats or more sit side by side, each live in its group, each tab with its chat's state (A924, A925). Every daily path is proven on a real engine (A917). The whole MacApp suite runs to its end since A920 (before, it stopped at about 85 seconds with status 0). Next, each waiting on the owner (section 6): the status bar (its look), the other pages of Settings, the onboarding (step 3).

The testing UI (`testing-ui/`, a Next.js app) is where the look of Bastion is found. The Mac app (`apple/MacApp`, AppKit) still wears design 15, "Focus": a rail, drawers and a peek window. This plan moves the chosen look, Graphite Dock (v11), and everything around it into the Mac app, and then retires Focus.

## 1. What moves

| Piece | In the web (`testing-ui/`, on main since PR #61) | In the Mac app today | Engine data today |
|---|---|---|---|
| Themes and their settings | `variants/theme-explorer.tsx`: 21 themes, each one changeable (gap or line, depth, corners, six colors, code colors) | `Theme.swift`: one fixed look, values written as constants | Not needed |
| Small parts | `components/ui/*-clean.tsx`, `shared/kit.tsx`, `shared/parts.tsx` | Inside each view | Not needed |
| The dock: every panel is a tab, put anywhere | `variants/v11-graphite-dock.tsx`, on Dockview | None. Fixed drawers | Not needed |
| Command bar (⌘P, ⌘⇧P) | `variants/v11-palette.tsx` | None | Partly (the file index) |
| Status bar | `variants/statusbar/`: 22 items, 20 looks | None | Most items |
| Settings window | Theme page, Status bar page | Sheets for project and organization | Yes |
| Workspaces list | Panel `workspaces` | `WorkspaceListView` | Yes |
| Chat, composer, approval | Panel `chat` | `Chat/` | Yes |
| Terminal | Panel `terminal` | `Terminal/`, `Tabs/` (SwiftTerm) | Yes |
| Changes and diff | Panel `changes` | `ChangesDrawerView` | Yes |
| Editor | Panel `file` | `Code/` | Yes |
| `.env` view | `variants/v11-env.tsx`, `shared/env-file.ts` | None | The file only |
| Files | Panel `files` | `FilesDrawerView` | Yes |
| Search | Panel `search` | The Search tab (A923) | `search_files` (E901, `CONTRACTS-9.md`). How it added its command (18 Nov, part 8's lead: take `Command` 98+ and `CommandResult` 65+, add at the end of the oneofs, a row in the version table of CONTRACTS-7.md 2.4 and `version.rs`, `is_stored`/`beside` in `engine.rs`, regenerate `bastion.pb.swift`, pull main right before the PR) |
| Checks | Panel `checks` | `ChecksDrawerView` | Yes |
| Dashboard | `dashboard/pages/`: overview, needs you, agents, usage, machines, tools, habits, memory, building | `UsageSheet` only | Usage yes. Habits (TODO 15), memory (TODO 32) and others not built |
| Data area | `data-area/pages/`: 18 pages (SQL, Redis, queues, buckets, vectors, documents, warehouse) | None | Not built (TODO 12) |
| Landing tour | `landing/`: 16 chapters, a script of beats in `content.ts` | None | Not needed |

## 2. The order

The owner's order, with one step before it. Each step needs the one before.

### Step 0. Freeze the reference, in the web

1. Done: PR #61 (`da-nang-v1/app-design-web-setup`) merged into main on 17 Nov.
2. In the web, the owner picks: the themes that ship (3 to 5, as TODO 31.7 proposes), the look of the status bar and its default items, the default layout of the dock, and one look for each panel that has several.
3. A script takes one picture of every panel, at 1512 x 945, in each kept theme, into `design/reference/v11/`, with a `SHEET.md` of the values and the source line of each, as `design/reference/SHEET.md` did for Focus.

Done when: every panel has one picked look and one reference picture. **All variations happen here, never in Swift.** A variation in React takes minutes. The same in AppKit takes a card.

### Step 1. The design system, and the Dev build

- **The values, in BastionKit.** One `Style` per theme: the six colors and the surfaces made from them (`surfacesOf` in the web), the faces and sizes of type, corners, spacing, shadows, motion times, and the code colors. Plain values, with no AppKit (rule 9 of `AGENTS.md`), so the iPhone app uses the same ones. Each app turns them into `NSColor`, `UIColor` or SwiftUI `Color`.
- **A switch at run time.** One current style. A change redraws what is on screen, with no reload. The owner's changes to a theme are changes of the same values, kept in the app's settings. This replaces the constants of `Theme.swift`.
- **About 15 parts**, ported from `components/ui/` and `shared/kit.tsx`: button, icon button, tab, row (hover and selected), chip, menu, segmented control, switch, text field, tooltip, key cap, badge, card, empty state, spinner, approval card, usage meter.
- **The gallery**, a window of the Dev build: every part, in every state, in every kept theme, light and dark, side by side. This is where a look is compared in Swift.
- **Two checks.** A snapshot of the gallery in each theme. A test that fails when a view writes a color or a size of its own (TODO 31.4).
- **The Dev build.** A Debug build has a Dev menu: sample data (the fixture mode exists already), the gallery, the theme arrows of the web picker, "Play the onboarding again", "Reset the layout", "Take a screenshot", and the flags. A Release build leaves all of it out (`#if DEBUG`). The flags are one Swift list: a feature that is not finished ships off, and the Dev menu turns it on.

### Step 2. The base app: the window and the dock

- The window, the workspaces list, the dock, the command bar, the status bar and the Settings window with its Theme and Status bar pages. Each panel is an empty tab with its title.
- **The dock is the biggest single piece.** No library may be added (rule 4), and AppKit has no dock. It is our own code: a tree of splits, a tab bar on each group, drag a tab onto the middle of a group to join it or onto an edge to split, resize, maximize, close, and a saved layout.
- **A spike first,** before the card: one day, a dock with fake panels, to measure the work and find the hard parts (drag images, drop zones, focus).
- Done when: the dock does in the Mac app what the web's dock tests prove (the pictures `shots/v11-drag-right`, `-drag-bottom`, `-drag-tabs`, `-split-chats`, `-maximized`, `-reset`, `-reloaded`).

### Step 3. The onboarding engine, with one step

The onboarding has two parts.

1. **Setup, on real things.** Four short screens: welcome; where agents run (this Mac, or the home Mac through the pairing that exists); the agent tools found on that Mac and whether each is logged in (`claude`, `codex`, `gh`; a small first version of TODO 21); the first project (open a folder or clone).
2. **The tour, on a sample workspace.** The owner's idea: the window starts with **one tab**, the chat. Each step adds one panel into the dock, where it belongs, and does one real thing in it: the pointer clicks Allow on the approval card, a diff opens, a terminal runs, ⌘P opens. About one minute. It ends on the full default layout, which stays as the person's own. Then "Start your first agent" opens their real project.

- Same chapters as the landing page (`landing/content.ts`), so the site and the app tell one story.
- Any step can be skipped. The tour plays again from the Help menu and the Dev menu. With "Reduce motion" on, panels appear with no travel.
- What the best do, and what we take: VS Code's walkthroughs (a "Get started" tab that stays and ticks what you did), Raycast (you learn by doing the thing, not by reading), Arc (the first run is a show, and it is short).
- Built now with its first step only (the chat). **Each panel card of step 4 adds its own step.** So the tour grows with the panels and is always finished.

### Step 4. The panels, one card each

Order: what the owner uses all day first, then what has engine data.

| # | Panel | Work |
|---|---|---|
| 1 | Chat, composer, approval | Move into the dock, new look |
| 2 | Terminal | Move into the dock, new look |
| 3 | Changes and diff | Drawer becomes a panel |
| 4 | Editor, with the `.env` view | The `.env` reader moves to BastionKit with its tests |
| 5 | Files | Drawer becomes a panel |
| 6 | Checks | Drawer becomes a panel |
| 7 | Search | New |
| 8 | Dashboard, page by page | Usage first. Each other page when its engine part exists |
| 9 | Data area, page by page | When the engine's connections exist (TODO 12) |

Every panel card:

- ports the one picked look of step 0. No variations;
- is done when its picture at 1512 x 945 sits next to the reference picture in each kept theme, its tests pass, it works on sample data and on a live engine, and its step of the tour is in;
- a page with no engine data yet ships off, behind its flag. The Dev menu shows it on sample data. No screen with fake data reaches a Release build.

**The hot paths stay AppKit:** the chat list, the terminal, the editor and the dock, which exist and are fast. **The new rich panels are SwiftUI,** inside a dock tab: dashboard, data area, settings, onboarding and the gallery. Charts use Swift Charts, a part of macOS 14, so no new library.

### Step 5. Retire Focus

Delete the rail, the drawers, the peek window and the constants of `Theme.swift`, once each of their jobs lives in a panel.

## 3. Comparing tabs and layouts

The owner asked if every tab must be designed first, to compare their layouts. Proposed: no separate pass.

- **The look of a tab** is compared in the web (step 0), where it is cheap, and then in the gallery.
- **The layout** is compared in the dock itself: the Dev build opens every panel on sample data, and "Reset the layout" goes back to the default.
- **The onboarding shows each tab** because each panel card adds its step. Nothing is designed twice.

## 4. Dev features, roles and permissions

- **Now: flags, not roles.** The app has one person in it. A flag says what is built and on. The Debug build turns any flag on from the Dev menu. No table, no server.
- **Roles come with a second person** (teams, or a sale in part 8). Then the usual shape: three tables, `roles`, `permissions` and `role_permissions`, because one permission belongs to several roles. Two tables only work if each role keeps a list of its permissions.
- The roles of agents (Chief, chat agent, TODO 7) are another thing. They say what an agent may do, not what a person sees. They stay apart.

## 5. Risks

| Risk | What we do |
|---|---|
| The dock takes much longer than planned | The spike of step 2 measures it before the card is written |
| `AGENTS.md` rule 3: no existing test is changed or deleted. Many tests of `apple/MacApp/Tests` check the Focus views (for example `A25aFilesDrawerTests`, `A25bPeekTests`, `A27ChangesDrawerTests`) | A lead card retires the tests of a view that step 4 or 5 deletes, with the owner's OK. Each behavior they prove is proved again by a test of the panel |
| The web keeps changing while Swift catches up | The reference picture of a panel is its contract. A later change in the web is a new card |
| The themes use web fonts (Geist, Inter, Newsreader, JetBrains Mono and others) | Bundled in the app. Each is under the SIL Open Font License, to add to `LICENSES.md`. A theme whose font is not bundled is not kept |
| Dashboard and data area pages wait on engine parts | They ship behind a flag, page by page |

## 6. For the owner

1. **The order.** Yours, with step 0 before it: merge, pick, take the reference pictures. Proposed: yes.
2. **Variations.** In the web only, and Swift builds the one you pick. Proposed: yes. If you want variations in Swift too, each one costs a card.
3. **Dev features.** A Debug build with a Dev menu and one list of flags. No roles until a second person uses the app. Proposed: yes.
4. **Onboarding.** Setup on real things, then the tour from one tab to the full layout, on a sample workspace. Proposed: yes.
5. **Designing every tab first.** Not needed: each panel card adds its own step to the tour. Proposed: yes.
6. **The old tests of Focus.** Settled on 17 Nov (note 85): all of the old design goes. A lead card retires its tests as their views go, each behavior proved again.
7. **Which themes ship.** Your 3 to 5 favorites of the 21. Needs your pick, in step 0.
8. **AppKit and SwiftUI.** AppKit for the chat, the terminal, the editor and the dock; SwiftUI for the new rich panels. Proposed: yes.
