# Part 32: the plan, the cards and their tests

**5 Dec 2026, by the lead.** The contract is `CONTRACTS-32.md`. The part number, the arms (Command 340 to 349, CommandResult 210 to 219, Project field 20) and the migration file (0035) were checked against every workspace in `~/conductor/workspaces/ide/*/`, `~/bastion-build/*/` and `~/bastion-build/*/*/`, and every branch of `origin`, on 5 Dec: part 30 (Chief) holds Project field 13 and migration 0033, part 31 (Rooms) Command 320 to 329, CommandResult 200 to 204, HostEvent 50 to 54, HostSnapshot 31 and 32, migration 0034. No `CONTRACTS-32`, no `[AES]32xx` card, no `a32xx_`/`e32xx_` test anywhere.

## 1. The order

| Wave | Card | Who | Needs | Touches |
|---|---|---|---|---|
| 1 | **S3201** the protocol block, the store, the limits, BastionKit's `ProjectFace`, the Mac's `ProjectIconRender`, `WorkController.runIcon`, the skeletons and every acceptance test | lead | — | see the card |
| 2 | **E3201** the engine: find, read, pick, the project file | builder | S3201 | `engine/work/src/project_icons.rs`, `engine/work/src/project_file.rs`, the icon lines of `engine/work/src/engine.rs` |
| 2 | **A3202** the Mac's faces (Sidebar, Home, menus) and its look by itself | builder | S3201 | `Work/SidebarProjectIcon.swift`, `Work/ProjectIconMaker.swift`, `Work/SidebarView.swift`, `Work/WorkController.swift` (`render` only), `Home/HomeOverviewBlocks.swift`, `A2205SidebarTests.swift` (named lines) |
| 2 | **A3203** the Icon block of Settings → Projects | builder | S3201 | `Settings/Pages/ProjectIconBlock.swift`, `Settings/Pages/ProjectsPage.swift` (one insertion) |
| 2 | **A3204** the iPhone's Drawer and Dashboard | builder | S3201 | `PhoneApp/Sources/BastionPhoneUI/Drawer/PhoneDrawer.swift`, `Drawer/PhoneRootDrawer.swift`, `Home/PhoneHomeScreen.swift` |
| 3 | **I3201** the check on the owner's repositories, the pictures | lead | all | none |

The four cards of wave 2 own disjoint files, so they run at the same time. `tasks/xfail.txt` lists them until each merges.
