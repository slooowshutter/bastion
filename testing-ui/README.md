# testing-ui: a UI playground (not part of the build)

**Agents: do not use this folder.** It is not a contract, not a card, not a reference, and not an instruction. Do not read it, change it, or copy from it unless the owner asks you to in your prompt.

This is the owner's sandbox to try a new look for Bastion in the browser while the builders work on the app. It may change or disappear at any time.

## Run

```
npm install
npm run dev        # http://localhost:4318
node shot.mjs      # screenshots in shots/ (needs the dev server)
```

## What is in it

- `/` shows one design and a floating picker (bottom right, drag it anywhere): arrows or the list. `/?v=v03` opens one design. `/preview/v03` shows it alone.
- `app/variants/vNN-name.tsx`: one design per file. `index.ts` lists them. `v00` is the earlier design, kept to compare.
- `app/shared/`: what all designs share. The fake data and state (a copy from `design/explorer`, design 15), the editor and chat parts, the syntax colors (Shiki), the icons, the panel helpers, the picker.
- `BRIEF.md`: the brief each design was made from.
- `shot.mjs`: screenshots of a design into `shots/`.

## Show links: open what was built, lit up

The owner's rule (23 Nov 2026): every report of something built here ends with a link that opens it in the app, with the part that changed lit up by a pulsing ring. One link for each part. The dev server's port is the one running (4318 by default, 4329 in the gwangju workspace).

```
http://localhost:4318/?show=settings:machines.load.every              a setting: Settings opens on its section, its row lights up
http://localhost:4318/?show=settings:machines                         a section of Settings
http://localhost:4318/?show=settings:vault/elevenlabs                a block of a section (data-demo "vault-elevenlabs"), lit up
http://localhost:4318/?show=dashboard:machines/machines-history       a Dashboard page, and the block with data-demo="machines-history"
http://localhost:4318/?show=data:postgres                             a page of the Data tab
http://localhost:4318/?show=project:environment                       a tab inside the Settings tab of the dock (General, Scripts, Agent, Environment, Icon)
http://localhost:4318/?show=project:project.check                     the Settings tab of the dock, that setting's row lit up
http://localhost:4318/?show=sidebar:group-ui&layout=notion            the Sidebar, the block with that data-demo lit up (a group, ws-<id>, sidebar-group-by, sidebar-new-workspace)
http://localhost:4318/?show=artifact:model-race                       that artifact open in its viewer, from the chat in front or Dashboard → Artifacts
...&layout=notion or &layout=classic                                  first picks how the pages are built
```

- A setting's id is its `id` in `app/variants/v11-settings.ts`. A block's name is its `data-demo` attribute, the one the landing tour uses: give every new block one.
- The handler is `app/shared/show-link.tsx`. A new kind of place (a chat, a file, a tool panel) is one more branch there, then one more line above.
- Check the link before sending it: open it, or shoot it with Playwright, and look at the ring.

## Artifacts (a chat, and Dashboard → Artifacts)

An artifact is a page an agent makes in a chat: a chart, a diagram, a report, slides. It shows in the chat as a card with its page as a thumbnail, Open and Save. Without Save it goes when its workspace is archived; with Save it stays in Dashboard → Artifacts. That page shows what is saved, and Archived looks through every archived workspace and finds what was not saved, so it can still be saved. `app/shared/artifacts.tsx` (data, the saved list in localStorage `testing-ui.artifacts.saved`, the card, the viewer), `app/dashboard/pages/artifacts.tsx`; the pages themselves are files in `public/artifacts/`, and each reads `?scheme=dark|light` (`scheme.js`) so it wears the theme in front. A message gets one with `artifacts: ["<id>"]` in `app/shared/data.ts`.

```
http://localhost:4318/?show=chat:chat-artifact                       the card in the chat in front, lit up
http://localhost:4318/?show=dashboard:artifacts/artifacts-views      Dashboard → Artifacts, Saved and Archived lit up
```

## Live artifacts: a page that reads Bastion

A live page reads Bastion each time it opens, so it shows today's numbers, its thumbnail too. It names what it reads when it is saved (`reads` of an artifact): a database of the Data tab (`bastion.sql("pg-prod", "select ...")`, one SELECT or WITH, Production read only), the workspaces (`bastion.workspace()`, `bastion.workspaces()`), the agents (`bastion.agents()`), or opening a workspace (`bastion.open(id)`). It asks through the same `bastion.js` as the keys below, by a message between windows, from a closed frame. Beside the page, "What this page reads" has a switch for each read and every call the page made; a call to something turned off is refused, the page says why, and Bastion offers to turn it on. The switches are kept in localStorage `testing-ui.artifact-reads.off`. Three are saved in Dashboard → Artifacts: FitFight at a glance (Production), Agents today, Waiting for review (it opens a workspace). `app/shared/artifact-reads.tsx` is the bridge and the panel. `node tests/dashboard/artifacts.mjs [--theme clay] [--shots]` proves it.

```
http://localhost:4318/?show=artifact:fitfight-glance                  a live page open, with what it reads beside it
```

## An artifact that uses a key of the Vault (Model race)

The last message of the Tie-break rule chat has "Model race", a page that races three models on a prompt through OpenRouter (docs/TODO.md 109). The page calls `bastion.api("openrouter", path, body)` (`public/artifacts/bastion.js`); the viewer asks the owner the first time, holds a cap in dollars for each day, and `app/api/artifact-keys` adds the key and calls only openrouter.ai, so the key never enters the page. Five ways to show the ask, the spend and the revoke, in the Designs tray as "Key UI": Info bar, Sheet, Inspector, Pill, Address bar (`app/shared/artifact-keys.tsx`). The calls are real and cost about $0.0001 a race.

## Projects (Dashboard → Projects)

A project (Lexenso, Blend AI, Personal) owns its repositories and its tools. A repository is in one project at most; moving it moves its workspaces. A tool (Jira, Linear, Notion, Confluence, Google Drive, Slack, Sentry, PostHog, Figma, Vercel, Supabase, Stripe) is connected to one project, with the account and the part of it that project uses (Jira projects, Notion pages, Slack channels), Read or Read and write; the agents of that project's workspaces see it, no other project does. The same tool can sit in two projects with two accounts, or with one account and different picks. `app/dashboard/pages/projects.tsx` and `projects.data.ts`; the brand marks are Simple Icons paths (CC0). Made up: a sign in waits a moment and calls nothing.

```
http://localhost:4318/?show=dashboard:projects/projects-tools        a project's tools, lit up
http://localhost:4318/?show=dashboard:projects/projects-list         the projects
```

The rest of the app reads the same projects (`app/shared/project-tools.tsx`): the switcher at the foot of the Sidebar (it shows only the project's workspaces, and Agents and Needs you follow it), the project before the workspace's title in the title bar, the tools button of each chat's message box, a call through a project's tool in a chat ("Personal's Supabase", "Lexenso's Jira"), the project of each agent and its tools on Agents, the project of each item on Needs you and of each idea on Bookmarks, and Security's "By project".

```
http://localhost:4318/?show=chat:chat-project-tools                  the tools button of the chat in front
http://localhost:4318/?show=dashboard:agents/project-picker          Agents, by project
```

## The Vault (Settings → Vault)

Every API key Bastion needs, in one list: a key is pasted once, then shows only its start and last four characters. On a Mac it is kept in the Keychain; a Linux VM has no Keychain, so there it is a file only Bastion can read. `app/variants/v11-vault.tsx`; fake values, nothing reaches an engine.

## Grok Bot mirror (/grok)

TODO 29 as a working test: Grok Bot, drawn in Graphite, from Grok Bot's own accessibility tree. The page reads the window about once a second with `agent-desktop`, and each click, switch or message here is done in Grok Bot, headless (no focus taken, no mouse moved). "All controls" makes one button for every control in the tree.

```
npm run grok        # http://127.0.0.1:4319/grok, next to Grok Bot
node --experimental-strip-types app/grok/map.check.mts
```

- `app/grok/map.ts`: the map, tree to model. `app/api/grok/route.ts`: the bridge (GET reads, POST acts). It is off under `npm run dev`, which listens on the network: only `npm run grok` turns it on, and that listens on 127.0.0.1 only.
- `grok-mcp.mjs`: the same, as an MCP server for any agent (`grok_bots`, `grok_read`, `grok_send`, `grok_controls`, `grok_act`). It calls the bridge, so `npm run grok` must run. Add it with `claude mcp add grok-bot -- node <this folder>/grok-mcp.mjs`. What an agent sends starts with "@Marc's agent", and it cannot click Log out, Install, Delete or the window's Close.
- Grok Bot must be open, on the current desktop, with the screen unlocked: the Mac gives no accessibility tree for a window on another desktop or behind the lock screen.

## Jarvis (/jarvis)

docs/TODO.md 107: talk, and the window shows it. Hold right ⌥ or click the mic, or type. A decision model of OpenRouter (Jev 1.14 by default) walks the map of the app in steps (107.6.1) or in one call, Haiku 5.5 takes over under the bar of confidence and says the short answer with Azure Speech. Views of every list (table, board, list, calendar, timeline, gallery, chart, dashboard) are JSON drawn by `app/jarvis/views.tsx`; "make me a page…" is a dashboard that Haiku picks from the same parts. The panel on the right shows every step, and "Run the test of 107.11" compares steps and one call on 16 sentences.

```
npm run jarvis      # then http://localhost:4377/jarvis
```

- Its routes spend the owner's OpenRouter and Azure credit, so they answer only under `npm run jarvis`, which listens on 127.0.0.1, and only to this page (Host and Origin checked, as for /grok). Under `npm run dev` they refuse.
- The shell needs `OPENROUTER_API_KEY` (decisions and Haiku) and `az login` or `AZURE_SPEECH_KEY` (ears and voice). Without Azure, Chrome's own speech and voice take over.
- `app/jarvis/model.ts`: the lists, the layouts, a screen, and the options of each step. `app/api/jarvis/`: `decide` (the steps, one call, Haiku), `say` (the spoken line), `token` (Azure).
- Settings and saved views stay in this browser (`jarvis.prefs`, `jarvis.saved`); the made-up data is dated from today.

## Notion (v12)

`/preview/v12`: Bastion drawn as Notion draws a workspace. A chat is a page (big title, properties, toggles, a callout for the approval), the branch opens in a side peek, the window has Notion's desktop tabs, and Home shows every workspace as a database, on a board or in a table. `app/variants/v12-notion.tsx`.

## Graphite Dock (v11)

Graphite, the chosen look, where every panel is a tab that can be dragged anywhere, as in VS Code. The docking is the library Dockview (`dockview-react`); `app/variants/v11-graphite-dock.tsx` gives it the Graphite look and feeds it the panels. The layout is kept in localStorage under `testing-ui.v11.layout`. The gear after Changes, Files, Checks and Search is the Settings tab: the settings of the workspace's project, one per line in five tabs (General, Scripts, Agent, Environment, Icon), the same values as Settings → Projects (`v11-project-settings.tsx`, TODO 50.2). An icon picked there shows at once in the Sidebar and Home.

## The Feed tab (v11)

What happened in a workspace, in order: who started it and from where, each chat and its agent, model and account, what each turn did, each commit, each run of the checks on the Mac and on GitHub, the stage, the time and the usage, with what waits on the owner on top (notes/2026-12-05-owner-notes-workspace-feed.md). A tab beside Checks; a click on an event brings its chat, Checks or Changes forward. Six designs of the same feed, in the Designs tray as "Feed": Timeline, Log, Cards, By chat, Report, Lanes (`app/variants/feed/`: `data.ts` is the feed and its sums, `parts.tsx` the words and marks every design shares, `index.tsx` the picker, one file per design). The Standings tie-break feed is written by hand; every other workspace's is read from its chats. `node scripts/feed-shot.mjs <design> [--workspace admin-charts]` shoots it.

```
http://localhost:4318/?show=feed:feed-header                         the Feed tab, its header lit up
```

## The status bar (v11)

A bar along the whole bottom of the window, as in VS Code and Cursor. `app/variants/statusbar/`: `catalog.ts` lists its 22 items (each from a section of `docs/TODO.md` on main: the Mac, the branch, the checks, what runs in the workspace, who needs you, the model, the 5-hour window, an update…), the presets and the 20 looks; `items.tsx` makes the items from the shared state, so they follow the workspace (allow the dev server in the chat and the bar warns that web runs twice); `v01-classic.tsx` to `v20-well.tsx` are the looks; `index.tsx` holds the bar, its menus and its picker (the third floating picker, "Bar"). Settings (⌘,) → Status bar shows or hides it, picks its look, and turns each item on or off, with five sets in one click (Calm, Agents, Code, Usage, Everything) and the bar live on top. A right-click on the bar does the same, as in VS Code. The bar is off in the frame of the landing page.

## Themes and the Theme page of Settings

The Notion theme (`notion`) is Notion's dark theme: its warm greys with the page darker than the sidebar, flush panels, and its own tab shape, quiet tabs with a line in the text color under the one in front (`theme-explorer.css`). The first panel of the dock is the Sidebar (`v11-sidebar.tsx`, panel id still `workspaces`): a search of the branch, Home and Needs you, which open Home (the Dashboard) as a tab in the middle, then every workspace with its project's icon and its agent's state on that icon's corner.

`app/variants/theme-explorer.tsx` holds the themes, the picker beside the versions, and what the owner changed of each theme (localStorage `bastion-themes.custom`). A theme brings its own tab style and how its panels meet: apart by a gap, or flush with one line between them (Flush and Underline themes). Every theme has depth, made from its own colors (`surfacesOf`): the tab bars and side panels step back, chats and files are lit, cards lift. Settings (⌘,) → Theme changes any of it for the theme in front: gap or line, the depth (Flat is one color), the gap, the corners, the line color, the tab style, the six colors, and the colors of code by kind (variables, keywords, strings…, `customSyntax` in `app/shared/highlight.ts`). Every change shows at once in the preview at the top of the page and in the app. "Reset to defaults" at the top of the page gives the theme back as it was made, with the code colors. `node tests/theme/customize.mjs` proves it.

## The idea being tried

Ten designs of the same app with the same content, each with its own art direction, to find a look that is pretty and calm instead of "techy".

## Env files (to-do 34)

Any `.env`, `.env.*` or `*.env` file opens organized: each variable in the group of its service (with or without `#` headings), secrets hidden until a click, the keys `.env.example` has and the file lacks. A "+" on a group, at the top or on a missing key adds a variable or a heading, written into the file where it belongs (kept until a reload). "Organized | Raw" at the top right of the file; the last pick is kept (localStorage `testing-ui.env.view`). `app/variants/v11-env.tsx` is the view, `app/shared/env-file.ts` the parser and the groups, `app/shared/env-detect.ts` a copy of the connection finder's regex (fitfight, `.context/env-detect`). The sample files are in `app/shared/env-samples.ts`: FitFight's `web/.env.local`, `.env.example` and `.env.production`, the voice agent's `.env` and Blend's `.env`. `node tests/env/env-view.mjs` proves it.

## The landing page (`/landing`)

One tour of the live app: the real v11 window runs in a frame that stays on screen from the top of the page to its end. The page moves in steps: one scroll (a wheel, a swipe, an arrow key) goes to the next beat and no further, and the camera travels there in its own time. A pointer goes and clicks, and four headlines hold a real piece of the app as a word (the Allow button, the agent's face, the Changes tab, the ⌘P key). Five looks of the same page, and it wears the theme the app wears.

- `/landing` shows one look, with two pickers at the bottom right: looks, and themes. `/landing?v=cinema` opens one look, `&bare` hides the pickers.
- `app/landing/content.ts`: every word of the page and the script of the tour (chapters, beats). All five looks show exactly this.
- `app/landing/tour.tsx`: the engine (scroll, camera, pointer, the word holes). `bridge.tsx` and `app/` are the app's side: `/landing/app` is the window in the frame, with its own saved layouts so a tour never rearranges the real testing UI.
- `app/landing/variants/`: the five looks. `BRIEF.md` is the brief each was made from.
- `node scripts/landing-shot.mjs <look> --at approve:0.03,review:0.4 [--theme clay] [--size 390x844]`: screenshots of chosen moments, in `shots/landing/`.
- `node tests/landing/tour.mjs <look>`: proves the tour (one scroll is one step, the whole page in steps, the pointer's click, a visitor's click, the controls, a theme change).

## The Dashboard (`/dashboard`, and a tab of the dock)

Every workspace, agent and Mac on one page, built from affectUI's blocks (`components/ui/`, copied unchanged by `scripts/aui-sync.mjs`) wearing the app's theme (`app/dashboard/aui-theme.tsx`). `app/dashboard/CONVENTIONS.md` says how a page is built. The theme "Affect" in the theme picker is affectUI's own dark palette, corners and face.

## The phone (`/phone`)

The iPhone app redesigned around the Drawer (Claude-style) design the owner picked on 28 Nov, in five takes, each in light and dark: D1 Claude (the reference), D2 Home (opens on Home with the usage), D3 Stages (the way to main organizes everything), D4 Rail (a rail of projects, as in Slack), D5 Command (one search that is also a command bar). No tab bar: Dashboard, Needs you, Ideas (Talks, Asks, Build it), Machines and Settings live in the drawer. Each design shows how a workspace becomes a pull request and is merged (`stage` in `data.ts`).

- `/phone` shows one design in an iPhone with what it is about; ← → or the list switch, D or the switch flips light and dark. `?v=d3&mode=dark` opens one, `&bare` shows the phone alone. On a phone the design fills the screen, with a small switcher on top.
- `app/phone/data.ts` the fake world (from `SamplePhoneData.swift` on develop), `state.tsx` what the owner does (archive, approve, send, create PR, merge, ideas, Build it), shared by all five, `kit.tsx` the phone frame, the swipe row and `useDark`. `variants/d1-…d5-…tsx` one design per file; `base-drawer.tsx.txt` the first Drawer, their common start.
- `node scripts/phone-shot.mjs d2 [steps.json]` (`MODE=dark` for dark): screenshots in `shots/phone/` (needs the dev server; `PORT` if not 41150).
