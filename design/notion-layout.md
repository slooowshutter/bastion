# The Notion layout

How Bastion builds a page when the layout is **Notion**: **Notion's style, our own pages.** We take Notion's visual language (its greys, its type, its tags and callouts, its quiet chrome) and keep our own page structures. We do not rebuild Notion: no page header with a giant icon, no list of properties, no database tables, no side peek that opens an item as a page. This page is the reference for every page of testing-ui and, later, for the Swift app.

The look of the app has three settings, each on its own:

| Setting | What it changes | Where it lives |
|---|---|---|
| **Colors** (the theme) | The six colors: window, panels, raised, text, quiet text, accent | `testing-ui/app/variants/theme-explorer.tsx`, Settings → Theme |
| **Shape** | Tabs, corners, the gap or the line between panels, depth | Settings → Theme → Panels |
| **Layout** | How a page is built: Classic (cards) or Notion (this page) | `testing-ui/app/notion-layout/store.ts`, Settings → Appearance → Layout |

The **Notion** theme is a preset of all three: Notion's greys and blue, the Notion tab shape, and the Notion layout. Any of the three can then change alone (the Notion layout in Graphite's colors, for example).

## The rules

1. **Our page, Notion's style.** A page starts with what matters now, in one line, not with a title block. The tab already says what the page is.
2. **State is a tag.** A small colored pill: Local, Remote, Production; Connected, Needs a password, Failed. The color carries the state; the words say it.
3. **What needs you is a callout card.** One tinted card per thing to answer, with its one or two buttons. Orange waits for you, red failed.
4. **Lists are clean rows.** Rows with hairlines between them, in groups that fold under a small triangle. No grid of column lines, no column header with icons.
5. **Details open in place.** A row or a card opens under itself, with its facts and the one thing to do. Nothing slides over the page, nothing opens as a page of its own.
6. **Few boxes, almost no shadows.** Hierarchy comes from type and space. Cards are a faint wash with a hairline edge; only menus lift.
7. **Quiet chrome.** Icons are grey; secondary actions are ghost buttons or sit in a menu. One accent color, for the main button.
8. **The same words.** A tag, a status, a button says the same thing on every page.

## The values

All colors come from the theme (`--theme-*`). The numbers below are Notion's, measured on its desktop app.

### Type

| Use | Size | Weight | Color |
|---|---|---|---|
| The line at the top of a page | 15 to 18 px | 600 for its key words | text, the rest quiet |
| Heading of a part | 18 px, its count beside it at 15 px | 600 | text, the count faint |
| Body, callouts | 14.5 px, line height 1.55 | 400; a callout's first line 500 | text |
| Rows, facts, buttons | 14 px | 400; a row's name 500 | text, quiet for secondary words |
| Tags and statuses | 13 px | 400 | white at 88% on the tag's fill |
| Code, addresses, files | 12.5 px, the code font | 400 | text or quiet |

### Space

- Page: centered, up to 1,120 px; side padding 4% of the tab, between 20 and 56 px; 16 to 28 px above the first line.
- Parts of a page: 32 to 36 px apart, a heading 12 px above its content.
- Rows: at least 44 px high, hairlines between them, a fold triangle on the left. A narrow tab keeps the essential columns; the others join the row when there is room, and are always in the row once it is open.
- Cards: 8 px radius, a faint wash and a hairline edge, 52 px high when closed; callouts 14 px padding, 12 px between the icon and the words.

### Parts

All in `testing-ui/app/notion-layout/notion.tsx`.

| Part | What it is |
|---|---|
| `Page` | The scrolling page on its centered column |
| `Heading` | The heading of a part, with its count |
| `Tag`, `Status` | A select option; a status pill with a dot (a spinner while it works) |
| `Callout` | A card with an icon, its words and its actions, tinted by its tone |
| `Button` | Primary (the accent), secondary (a hairline), ghost |
| `Caret`, `Fold` | The fold triangle; a block that opens in place |
| `Segmented` | Two or three quiet choices, the one in front lifted |
| `Facts` | A quiet label, then the value, in two columns |
| `Spinner` | The small turning arc |

Tag tones are Notion's dark ones: default, gray, blue, green, orange, yellow, red. Their meaning is fixed: green answers or is done, blue works, orange waits for you, red failed or is Production, yellow is paused.

## Pages built so far

- **Data** (`notion-layout/data.tsx`): one line says how many connections were found and where, with the grouping (by kind, by file), the search and New connection; a callout card names what needs you; every connection is a clean row (name, where, status, then what it holds and its file when there is room) in groups that fold. A row opens in place with its facts and the one thing to do: Start, the password, the error with Try again and Send to agent.
- **Home** (`notion-layout/home.tsx`, its Overview), after TODO.md sections 30, 35, 41 and 44: the time and what happened since you looked, as tags; **Needs you** as one short list where decide, test and do items are answered in their row (Allow, Open the page, Done, the proposed choice); then two columns: the **workspaces** touched last, each with its stage (Building, Waits on you, Stuck, In review, Merged) and how many things it runs, with the accounts' **limits** under them; and **Running**: every server, browser and container on your Macs, by project and workspace, with a second copy of a server flagged (Keep yours) and what was left behind by archived workspaces (Stop all). The Dashboard's other pages keep their own drawing for now.
- **Bookmarks** (`dashboard/pages/bookmarks.tsx`), after TODO.md section 63: the posts saved on X, one under the other in a reading column, as on X. Under some, Chief's idea for a project in one line, with Try it.

## In the Mac app

Part 22 (`CONTRACTS-22.md`, 28 Nov 2026): the Notion theme and the Layout setting, the parts above in SwiftUI (`apple/MacApp/Sources/BastionMacUI/Notion/`), the Sidebar (`Work/Sidebar*.swift`), Home as a place right of the Sidebar, and Home's Overview (`Home/HomeOverview*.swift`). The Dashboard's other pages keep their Classic drawing, as here.

## Next

The chat blocks (toggles for tool calls, a callout for an approval, Notion's red inline code), Settings, and the Dashboard's other pages, each built from the same parts. A Classic look of the parts comes with the first page that needs both.
