# Bastion: contract of part 32, project icons

**What it builds.** What the owner asked on 5 Dec 2026 (`notes/2026-12-05-owner-notes-phone-steps.md`, ps-2): each project shows its own image, a favicon, an app icon, an SVG logo or an upload, in place of the glyph in a random color, on the Mac and on the iPhone. The spec is `docs/TODO.md` section 50 (17 Nov), 50.1 (the favicon first, the grid sorted favicon, SVG, PNG, 22 Nov) and 50.2 (the Icon page of the project settings, 23 Nov). Its five open questions are taken with their proposals (section 9).

**The rule of the part.** The engine reads files and keeps the pick. It decodes no image: it reads only the size in the header of a file. A Mac app draws the image that travels, because macOS draws SVG, ICO and ICNS and the engine has no image library (TODO 50, question 5). The engine never makes a request to the internet, and never runs code of the project.

## 1. Words

| Word | Meaning |
|---|---|
| Found icon | An image file of the project that the engine lists (section 3) |
| Pick | What the owner chose: by itself (empty), `letter`, `upload`, or the path of a found icon |
| By itself | No pick: a Mac draws the first found icon that may be picked by itself and that draws (section 5) |
| Image | The small square PNG that travels with the project in `Project.icon.image`, drawn by a Mac |
| Letter tile | The face of a project with no image: its first letter on a tint of a color from its name (section 6) |
| Stock file | A file that a template puts in every new project (create-next-app's `favicon.ico`, v0's `icon.svg`, `placeholder-logo.*`). It is listed, and never picked by itself |

## 2. The protocol block

Protocol 2 only: a connection of protocol 1 gets an empty `Project.icon`, and its commands are refused as every command of protocol 2. `Command` arms 340 to 349, `CommandResult` arms 210 to 219 and `Project` field 20 are part 32's (above every number held on 5 Dec 2026 by any workspace: part 31, Rooms, holds Command 320 to 329, CommandResult 200 to 204, HostEvent 50 to 54, HostSnapshot 31 and 32; part 30, Chief, holds Project field 13). The schema is in `proto/bastion/v1/bastion.proto`, section "project icons"; it is the text that counts.

| Arm | Answers | What it does |
|---|---|---|
| `Command.list_project_icons = 340` | `project_icons = 210` | Looks for the found icons now (section 3). Each call reads the files again: it is also "Look again" |
| `Command.read_project_icon_file = 341` | `project_icon_file = 211` | The bytes of one image file of the project (section 4) |
| `Command.set_project_icon = 342` | `project` (7) | Sets the pick and its image (section 5). The project is published as `project_upserted` before the answer |
| `Project.icon = 20` | | `ProjectIcon`: the pick, what the image was made from, the image, when a Mac last looked, and the path that `bastion.json` names |

Any device may send the three, as `update_project`: the icon is the owner's arrangement.

## 3. Where the engine looks (`list_project_icons`)

**The files.** A project of kind `GIT`: `git ls-files -z --cached --others --exclude-standard` in the main folder, with the environment of the project. So `node_modules` and build output are never read, and a logo the owner just added counts before it is committed. A project of kind `FOLDER`: a walk of the main folder that never follows a link and skips `.git`, every hidden folder and the folders of `REBUILD_FOLDERS`, up to `PROJECT_ICON_WALK_MAX` files.

**The names.** Only the extensions `svg`, `png`, `ico`, `icns`, `jpg`, `jpeg`, `webp`, without case. `p` is the path in lower case, `stem` the file name without its extension. The first row that matches gives the kind:

| Kind | A path matches when |
|---|---|
| `APP_ICON` | It is inside a folder whose name ends with `.appiconset`; or its file name starts with `ic_launcher` inside a folder whose name starts with `mipmap-`; or it is `build/icon.png` or under a folder `src-tauri/icons`; or its extension is `icns` |
| `FAVICON` | `stem` starts with `favicon` or `apple-touch-icon`; or `stem` is `icon` or `apple-icon`, alone or followed by a size (`icon-192`, `icon128`, `icon@2x`, `icon-512x512`) |
| `LOGO` | `stem` starts with `logo`, or ends with `-logo` or `_logo` |

Everything else is not listed. The `<link rel="icon">` of a page and the `icons` of a manifest are not read in part 32: on the owner's 89 repositories (5 Dec) they name no file that the names above miss.

**Each file.** It is opened below the main folder without following a link. A file above `PROJECT_ICON_FILE_MAX_BYTES`, or whose bytes are not the image its extension says, is skipped, and the log says which file and why. The engine reads the size in pixels from the header:

| Format | Size from |
|---|---|
| PNG | `IHDR` |
| ICO | The largest entry of the directory (0 is 256) |
| ICNS | The largest type it holds that the engine knows; else 0 by 0 |
| JPEG | The first `SOF0`, `SOF1` or `SOF2` |
| WebP | `VP8 `, `VP8L` or `VP8X` |
| SVG | `width` and `height` of the `svg` element when both are plain numbers (or `px`); else the last two numbers of its `viewBox`; else 0 by 0 |

**App icons in groups.** Of the `APP_ICON`s of one folder, only the largest is listed. The folders `mipmap-*` of one `res` folder count as one folder. So an `AppIcon.appiconset` of 18 sizes gives one image.

**Stock files.** A file whose name starts with `placeholder`, or whose SHA-256 is in the list `STOCK_ICONS` of `engine/work/src/project_icons.rs`, is a stock file: `stock` true, `by_itself` false. The list starts with create-next-app's `favicon.ico` (`2b8ad2d3…`) and v0's `icon.svg` (`263f117c…`). On the owner's machine, 24 of the 49 repositories that have an image have only create-next-app's `favicon.ico`: without this rule they would all wear the same black triangle.

**May be picked by itself.** `by_itself` is false for a stock file and for a `LOGO` that is not square or close: its long side is more than `PROJECT_ICON_SQUARE_RATIO` times its short side. A logo with a size of 0 by 0 counts as close to square.

**The order.** By kind (`FAVICON`, `APP_ICON`, `LOGO`), then square or close first, then the larger first (an SVG counts as larger than every other format: it is drawn at any size; else width times height), then the shorter path, then the path in byte order. At most `PROJECT_ICONS_MAX` are listed; `cut` says that more were found.

**Errors.** `NOT_FOUND` for no such project. A main folder that is gone, or a failed `git ls-files`, is `FAILED_PRECONDITION` with the cause.

## 4. One file (`read_project_icon_file`)

The path must be relative, with `/` between its parts, at most `PROJECT_ICON_PATH_MAX` bytes, no empty part, no `.` or `..` part, no `\` and no control character, and one of the extensions of section 3. Else `INVALID_ARGUMENT`. The file is opened below the main folder without following a link (`helpers::open_below`): a link on the way is `INVALID_ARGUMENT`. Missing: `NOT_FOUND`. Above `PROJECT_ICON_FILE_MAX_BYTES`: `INVALID_ARGUMENT`. The answer holds the bytes as they are on disk.

## 5. The pick (`set_project_icon`)

`SetProjectIcon` has the project, `pick`, `source`, `image` and `looked`.

| `pick` | `source` | `image` | `looked` | What the engine keeps |
|---|---|---|---|---|
| `letter` | empty | empty | false | The letter tile. No image |
| `upload` | `upload` | required | false | An image that the owner gave. It is never written into the project |
| a path (section 4's rule) | the same path | required | false | That file. Also written into `bastion.json` (below) |
| empty | empty | empty | false | Reset: back to by itself. `looked_ms` is 0, so a Mac looks again |
| empty | a path, or empty | required with a path, empty with none | true | What a Mac found by itself. Applied only when the kept pick is still empty: else `FAILED_PRECONDITION` (the owner picked meanwhile). `looked_ms` is now |

Every other mix is `INVALID_ARGUMENT`.

**The image.** A PNG (its first 8 bytes), square in its `IHDR`, with a side from `PROJECT_ICON_MIN_SIDE` to `PROJECT_ICON_SIDE`, at most `PROJECT_ICON_MAX_BYTES`. Else `INVALID_ARGUMENT`. The images of all projects of the host stay at most `PROJECTS_ICONS_TOTAL_MAX_BYTES` together, because each one travels in every host snapshot (one frame of `MAX_MESSAGE_FRAME`): a new image that passes it is `LIMIT_EXCEEDED`, and the project keeps what it had.

**The project file.** A pick of a path writes `"icon": "<path>"` into `bastion.json` when that file exists and can be read; it is never made for an icon, and never written while it cannot be read (CONTRACTS-2.md section 4). The owner commits it, as a change of the settings. The engine reads the key at each read of the file into `ProjectIcon.file_pick` (empty when there is none, or when it breaks the path rule of section 4). With no pick of its own, a host takes the file's path first (section 5.1). Another pick (`letter`, `upload`, reset) leaves the file as it is.

**Removing a project** removes its icon.

### 5.1 The Mac looks by itself

A connected Mac app looks for a project when its pick is empty and either `looked_ms` is 0, or `file_pick` is set and differs from `source`. It runs once per project and connection at a time, and a failed command waits until the next connection. To look:

1. `list_project_icons`.
2. The candidates in order: `file_pick` first when it is set, then each found icon with `by_itself`.
3. For each one: `read_project_icon_file`, then draw it (section 7). The first that draws wins.
4. `set_project_icon` with `pick` empty, `looked` true, and the winner's path and image, or no path and no image when none drew.

Two Macs that look at the same time send the same result. A refusal because the owner picked meanwhile is not shown.

## 6. The letter tile

The first character of the name that is a letter or a digit, in upper case; `#` when there is none. Its color is one of the nine colors of a Notion page icon, `ProjectFace.colors`, chosen by FNV-1a (64 bits) over the UTF-8 of the name in lower case. So a project wears the same tile on every Mac and on the phone. The tile is a rounded square (`ProjectFace.cornerRatio` of its side) filled with the color at `ProjectFace.tintAlpha`, and the letter in the color, semibold, at `ProjectFace.letterRatio` of the side. Flat: no shadow, no gradient, no border.

An image is drawn in the same rounded square, fitted inside it, never cut, on no background of its own.

`ProjectFace.of(project)` in BastionKit decides: the image when `icon.image` is not empty and `icon.pick` is not `letter`, else the letter tile; nil for no project (the Mac keeps its page glyph for a workspace whose project it does not know).

## 7. Drawing the image (Mac)

`ProjectIconRender.png(from:)` in the Mac app takes the bytes of a file or an upload and gives the image, or nil:

- SVG: drawn by `NSImage`. Everything else: `CGImageSource`, from its largest frame (an ICO or ICNS holds several).
- Fitted inside a square of `PROJECT_ICON_SIDE` pixels, centered, never cut, on a clear background.
- An image whose pixels are all clear draws nothing: nil. (On the owner's machine, v0's `icon.svg` styles itself with CSS that macOS does not read, and draws nothing.)
- When the PNG is above `PROJECT_ICON_MAX_BYTES`, it is drawn again at 64, then 48 pixels; nil when none fits.

Tried on the owner's machine on 5 Dec: macOS drew 30 of 32 SVGs, 53 of 54 ICOs, 115 of 115 PNGs and both ICNS. At 96 pixels the image of the 49 winners weighs 2.3 KB in the middle, 6.3 KB at the ninth tenth, 14.5 KB at most.

## 8. Where it shows

| Where | Card |
|---|---|
| Mac Sidebar: each project header and each workspace row, the archived rows, the menu of New workspace | A3202 |
| Mac Home: the Overview's projects | A3202 |
| Mac Settings → Projects: the Icon block of the project shown (section 8.1) | A3203 |
| iPhone Drawer: each workspace row | A3204 |
| iPhone Dashboard: each project's row | A3204 |

The other places of TODO 50 (the top bar of a workspace, Needs you, the stages, the command bar, search, notices) are not in part 32: they show no project icon today.

### 8.1 The Icon block of Settings → Projects

Under the picker "Project", before the rows of the settings, for the project the page shows:

| Part | Content |
|---|---|
| Now | The face at 48 points, and beside it the face at Sidebar size on the light and on the dark window. One quiet line: "Picked by itself · `public/favicon.svg`", "Your upload", "The letter", "`assets/logo.svg`", or "Looking…" while no Mac looked yet |
| Buttons | "Choose a file…" (PNG, SVG, JPEG, ICO, ICNS, WebP), "Use the letter", "Look again", "Reset" (only when a pick is set). An image dropped on the block, or pasted while the block has the focus, is an upload |
| Found in the project | The grid of `list_project_icons`, in four groups, each under a small heading and only when it has an image: "Favicons" (kind `FAVICON`), then "SVG", "PNG", "Other" (by format, the others). Inside a group, the engine's order. Each cell: the image at 40 points (or its letter tile while it loads, or a mark when it does not draw), its path cut in the middle, and in grey its format, its size in pixels when known, and "Template" for a stock file. The image shown now has the accent ring; the engine's choice by itself has the mark "By itself" |
| A click on a cell | Draws the file and sends `set_project_icon` with its path: the icon changes everywhere at once, with no Save. A file that does not draw shows "macOS cannot draw this file" under the grid, and nothing is sent |
| Errors | The host's message, under the block, as the page shows the error of a row |

The block reads the grid when the page shows the project, and on "Look again". A pick, an upload and a reset are bound to the project where they began (the page may show another one when the answer comes).

## 9. The five questions of TODO 50, taken with their proposals

1. **Images from the internet** (GitHub avatar, live favicon): no. The files cover half of the repositories, and a request tells a server which projects the owner has.
2. **The icon on each workspace row**, under its own project header too: yes. The Mac Sidebar and the iPhone Drawer show it on each row.
3. **A pick of a file kept in the repository**: yes, as `"icon"` in `bastion.json`, only when that file exists (section 5). An upload stays in the engine.
4. **Look again by itself when files change**: no. At the add (the first look of a Mac), and on "Look again".
5. **Who draws an SVG or an ICO**: the Mac app (section 7). Checked: macOS draws 30 of the owner's 32 SVGs.

## 10. Limits

In `engine/core/src/limits.rs` and `apple/BastionKit/Sources/BastionKit/Limits.swift`.

| Name | Value | What |
|---|---|---|
| `PROJECT_ICON_SIDE` | 96 pixels | The side of the image that travels: 30 points at 3× on the iPhone |
| `PROJECT_ICON_MIN_SIDE` | 16 pixels | The smallest side of an image the engine keeps |
| `PROJECT_ICON_MAX_BYTES` | 16,384 bytes | One image |
| `PROJECTS_ICONS_TOTAL_MAX_BYTES` | 524,288 bytes | The images of all projects of one host |
| `PROJECT_ICON_FILE_MAX_BYTES` | 786,432 bytes | A found file, and one `read_project_icon_file`: well below `MAX_MESSAGE_FRAME` |
| `PROJECT_ICONS_MAX` | 60 | Found icons in one list |
| `PROJECT_ICON_PATH_MAX` | 1,024 bytes | A path of a pick or of a read |
| `PROJECT_ICON_WALK_MAX` | 20,000 files | The walk of a project of kind `FOLDER` |
| `PROJECT_ICON_SQUARE_RATIO` | 1.25 | A long side at most this times the short side is "close to square" |

## 11. The store

Migration `0035_project_icons.sql` (0033 is part 30's, 0034 part 31's): the table `project_icon`, one row per project that has one, removed with its project.

| Column | |
|---|---|
| `project_id` | TEXT, the key, `REFERENCES project (project_id) ON DELETE CASCADE` |
| `pick` | TEXT, empty, `letter`, `upload` or a path |
| `source` | TEXT, empty, `upload` or a path |
| `image` | BLOB, empty for none |
| `looked_ms` | INTEGER, 0 for never |

`Store::project_icon(id)` gives a `pb::ProjectIcon` (all empty when there is no row; `file_pick` is the engine's, from the file). `Store::set_project_icon(id, &icon)` writes the row. `Store::project_icons_bytes_except(id)` sums the images of the other projects.

## 12. Tests

| Prefix | Card | Where |
|---|---|---|
| `s3201_` | S3201 | `engine/store/tests/s3201_project_icon_store.rs`; `apple/BastionKit/Tests/BastionKitTests/S3201ProjectFaceTests.swift`; `apple/MacApp/Tests/BastionMacUITests/S3201ProjectIconRenderTests.swift` |
| `e3201_` | E3201 | `engine/work/tests/e3201_project_icons.rs` |
| `a3202_` | A3202 | `apple/MacApp/Tests/BastionMacUITests/A3202ProjectIconTests.swift` |
| `a3203_` | A3203 | `apple/MacApp/Tests/BastionMacUITests/A3203ProjectIconPageTests.swift` |
| `a3204_` | A3204 | `apple/PhoneApp/Tests/BastionPhoneUITests/A3204ProjectBadgeTests.swift` |

Card A2205's tests that compared a row's icon with `ProjectIcon.of(projectID:)` compare it with the project's face now (this contract replaces CONTRACTS-22.md 5.2's glyph). Nothing else of A2205 changes.

## 13. Not built in part 32

- The `<link rel="icon">` of a page and the `icons` of a manifest (section 3).
- "Get from GitHub" (question 1).
- The icon in the top bar of a workspace, Needs you, the stages, the command bar, search and notices; the list of projects in the left column of the Settings window (TODO 50 point 5).
- An iPhone that is paired to a host no Mac app ever connected to shows letter tiles: only a Mac draws an image.
