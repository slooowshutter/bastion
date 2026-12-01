# Brief: 20 IDE designs (Bastion)

## What this is

Marc is building his own IDE, working name **Bastion**, because Conductor (an app that runs many AI coding agents in parallel) shuts down after Meta bought it. He wants a mix of:

- **Conductor:** workspaces listed on the left, grouped by status (In progress, In review, Done) with +/- line counts. Each workspace is one git branch and has **several chat tabs** (agent conversations). A GUI chat in the middle (never a terminal UI for agents: he hates TUIs), with a model picker and effort picker under the text box. Files, changes (diff), checks, and **terminals on the right**.
- **VS Code / Cursor:** a real code editor. **Cmd-click a name or an import path to open its definition.** **Cmd-shift-F searches every file.** Tabs of open files, breadcrumbs, go back.
- His setup: the code and agents run on a **Home Mac**; he works from **This Mac** (a laptop) or his phone. Each terminal tab and the workspace show which machine it runs on (green dot = Home Mac, blue = This Mac, amber = Work Mac). Organizations (Personal, Work) each have their own Claude account.

We show him 20 designs on one page with a floating picker. All 20 use the **same fake data and the same shared state**. Only the visual design and layout change.

## The app

- Next.js 15 + React 19 + Tailwind v4 + lucide-react, in `/Users/marclamy/Documents/Code/ide/design/explorer`.
- Dev server already runs at `http://localhost:4317/test/ide?v=v01`. Do not start or stop it. Add `&bare` to hide the picker.
- **Read these first, fully:**
  - `app/test/ide/shared/data.ts`: all content (workspaces, chats, models, files, changes, checks, terminals, hosts, organizations).
  - `app/test/ide/shared/ide-state.tsx`: `useIde()`, the shared state and actions. Use it for everything interactive.
  - `app/test/ide/shared/parts.tsx`: `CodeView` (themable editor body with cmd-click and hover card), `RichText` (chat text with `code`, **bold**, bullets, and file links that open the editor), `MatchText` (search hit), `useSearchInputFocus` (focus the search box on cmd-shift-F), `useChatScroll` (stick to newest message), `useDismiss` (close popovers), `baseName`, `dirName`, `compact`.
  - `app/test/ide/shared/code.ts`: `languageOf`, `definitionOf`.
  - `app/test/ide/variants/v01-bastion.tsx`: **the reference design, at the quality bar.** Read it to see how every feature is wired. Do not copy its look.
- Fonts available as Tailwind classes: `font-inter`, `font-geist`, `font-geist-mono`, `font-jetbrains`, `font-plex-sans`, `font-plex-mono`, `font-plex-condensed`, `font-space-grotesk`, `font-instrument-serif`, `font-fira-code`, `font-manrope`, `font-dm-sans`, `font-newsreader`, `font-titillium`, `font-system` (SF Pro on a Mac), `font-sf-mono`.
- Global CSS classes: `ide-pulse` (blinking status dot), `ide-caret` (terminal cursor), `ide-flash` (used by CodeView).

## What every design must have (all reachable, all working)

1. **Workspaces** grouped by status, each with agent state (working, needs you, unread, error, idle), +/- counts, and its machine if not Home Mac. Click selects (title and branch in the header change).
2. **Chat tabs** of the current workspace (`chats`), switch between them, `newChat` button. The chat: user messages, agent text via `RichText`, "thinking" line, tool-call groups that expand with `toggleTools`, the **approval card** with Allow / Always allow / Deny wired to `answerApproval`, message time and duration. `chat.state === "working"` shows a working indicator.
3. **Composer**: textarea bound to `draft`/`setDraft`, Enter sends (`send`), **model picker** (models grouped by agent: Claude Code, OpenCode) and **effort picker**, attach, dictate, "Runs on Home Mac".
4. **Editor**: open file tabs (`openFiles`, `closeFile`), breadcrumbs, back button (`goBack`, `canGoBack`), `CodeView` with your own `CodeTheme`. Cmd-click must work (it does if you use `CodeView`). Show a hint that cmd-click opens definitions. File links in chat text open the editor (RichText does this through `openFile`, which also sets `center` to "code").
5. **File tree** (`fileTree`, `expanded`, `toggleFolder`, git marks M), **Changes** (list + diff of `selectedChange`, clicking a diff line opens the file at that line), **Checks**.
6. **Project search** (cmd-shift-F): `openSearch` is triggered globally by the shortcut already. Your search input uses `useSearchInputFocus()`, binds `query`/`setQuery`, shows `resultCount` and `results` grouped by file with `MatchText`, and a click calls `openFile(path, line)`. If your search UI is only visible when `searchOpen` (an overlay) or when `sideTab === "search"`, make sure the shortcut shows it. `closeSearch` and Escape close an overlay.
7. **Terminals**: tabs from `terminals` with machine name and dot, `terminalId`/`setTerminalId`, output lines styled by kind, the prompt with `terminalCwd` and branch, a blinking caret.
8. **Center switching**: when chat and code share one area, use `center`/`setCenter` (`openFile` sets "code", `selectChat` sets "chat"). When your design shows both at once, ignore `center`.

## Quality bar (Marc's rule: "full quality, never a sketch")

- Every screen must look like a shipped product from a top design team (Linear, Raycast, Arc, Zed, Apple). Real hierarchy, consistent spacing (4 px grid), considered type scale, real hover and active states, tabular numbers for counts.
- Each design must be **clearly different** from the others in layout or visual language, following its concept below. Not a recolor of v01.
- Fill the window: root is `h-[100dvh]` with internal scrolling panes. Target 1512 x 945 (MacBook 14") first, also check 1728 x 1117 (16"). Nothing may overflow or overlap at those sizes. Set a sensible `min-w-[...]` on the root.
- Draw macOS traffic lights where the window chrome would be (red #ff5f57, yellow #febc2e, green #28c840).
- **No emojis.** Icons from lucide-react only. No AI-looking glows, gradients for decoration, or fake 3D unless the concept is about glass. No placeholder "lorem" text. Use only content from `data.ts`.
- Text: never use em dashes or en dashes in any string you write. Use a comma, period, colon, or a hyphen.
- Colors: define one palette object at the top of your file and use it everywhere. Code colors through a `CodeTheme`.
- Accessibility basics: buttons are `<button type="button">`, icon buttons have `aria-label`, text contrast is readable.

## Code rules

- One file per design: `app/test/ide/variants/vNN-slug.tsx`, `"use client"`, `export default function Name()` with no props. The file already exists as a stub; replace its content. Keep the existing default export name.
- **Do not edit any file outside your own variant files.** Not `shared/`, not `index.ts`, not other variants. If you think the shared state lacks something, keep local UI state inside your file with `useState`.
- Four spaces per indent. TypeScript strict, no `any`. Helper components inside your file are fine.
- Run `npx tsc --noEmit` from the explorer folder. It must pass for your files (other agents edit other files at the same time; ignore errors that are only in their files).

## Check your own work (required)

Screenshot each design and look at it with the Read tool:

```
cd /Users/marclamy/Documents/Code/ide/design/explorer
node shot.mjs v02            # writes shots/v02.png at 1512x945 @2x, prints page errors
```

For interactive states, write a short Playwright script in `/tmp` (use `chromium.launch({ channel: "chrome" })` and `import { chromium } from "/Users/marclamy/Documents/Code/ide/design/explorer/node_modules/playwright/index.mjs"`). Check at least: the code view after clicking a file link in chat, cmd-shift-F search open with results, the model picker open, and 1728 x 1117. Fix what looks wrong, then shoot again. Iterate until each design is at the bar. Save extra screenshots as `shots/vNN-<state>.png`.

## Your final message

Under 150 words: which files you wrote, what each design does differently, which states you checked in screenshots, and anything you could not finish.
