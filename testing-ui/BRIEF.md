# Brief: ten beautiful designs of Bastion

You design and build ONE of ten designs. Your prompt names your file and your art direction. This file holds what all ten share.

(The README says agents must not use this folder. You are the exception: the owner asked for this work.)

## Why this exists

Marc is building **Bastion**, a Mac app to run many AI coding agents in parallel (like the app Conductor), with a real code editor. He works in it all day: he talks with agents, reads their answers, allows or denies commands, and glances at diffs, files, checks and terminals.

He rejected the last design. Look at it first: `shots/v00-chat.png` (code: `app/variants/v00-dark-modern.tsx`). His words:

- "They feel way too techy. They lack taste. They lack prettiness."
- "So many colors, buttons everywhere. You don't know what to look at."
- Conductor, which he loves, is "clean, beautiful, calm, pretty".
- "Make something aesthetically pleasing, like a very, very good designer. Don't worry about the colors, you can use all the colors."

So: **pretty comes first.** A person with taste should open your design and want to live in it.

## What "not techy" means here

- It is a place where a person talks with agents and reads. It is not a cockpit. **The chat is the hero.** Chat prose at 15 to 16.5 px, line height 1.6 to 1.75, lines under about 72 characters.
- **Few visible controls.** Secondary actions appear on hover or live in a menu. No rows of toolbar icons. No status bar, unless yours is beautiful and almost empty.
- **Hierarchy comes from type, space and surface tone**, not from boxes and hairlines. When you draw a line, it must earn its place.
- **Shapes are considered.** Radii nest (outer radius = inner radius + padding). Shadows carry the tint of your palette, never a grey `rgba(0,0,0,.1)` under everything.
- **Color is designed.** Four to six named colors, each with one job. Decide what the one memorable thing is and keep everything around it quiet.
- **Code, diff and terminal still matter.** Typeset them like something precious: a good monospaced face at 12.5 to 13 px, comfortable line height, soft surfaces. They must not take over the screen.
- **Avoid the tells of a generated page:** labels in ALL CAPS, a monospaced face for small labels, meta strings joined with middle dots, an eyebrow label above every block, arrows appended to buttons, identical cards with one radius and one grey shadow.
- No emojis. Never an em dash or an en dash in a string you write: use a comma, a period or a colon.

## Read first, fully

In `app/shared/` (do not edit these):

- `data.ts`: all the fake content. Use only this content. Do not invent other copy, except short interface labels.
- `ide-state.tsx`: `useIde()`, the shared state and its actions. Use it for everything interactive.
- `parts.tsx`: `CodeView` (the editor body, with cmd-click), `CodeLine` (one colored line, for the diff), `RichText` (chat text: inline code, bold, bullets, file links that open the editor), `MatchText`, `useSearchInputFocus`, `useChatScroll`, `useDismiss`, `baseName`, `dirName`, `compact`.
- `kit.tsx`: `useStored` (a size kept across reloads), `Sash` (the drag handle between panels), `usePanels` (which panels are open, with Cmd-B, Cmd-Alt-B, Cmd-J).
- `icons.tsx`: `FileIcon`, `FolderIcon` (colorful vscode-icons; `calm` makes them grey), `Codicon`. All optional: `lucide-react` is installed and is usually the prettier choice (stroke width 1.5 to 1.75).
- `highlight.ts`: the `Syntax` names (Shiki themes). Pick the one that sits best in your palette.

Then read `app/variants/v00-dark-modern.tsx` **only to see how each feature is wired**. Do not reuse its look, its structure or its density.

If you have the Skill tool, load `frontend-design:frontend-design` before you design, and follow its process: a short plan (palette, type, layout, principles), a check of that plan against this brief, then the build, then critique from screenshots.

## Your file

- `app/variants/<your file>`, already there as a stub. `"use client"`, one default export with the name the stub has, no props. Replace the whole content.
- **Edit no other file.** Not `shared/`, not `index.ts`, not another design. If the shared code lacks something, keep it local in your file and say so in your report.
- One palette object at the top of the file. Tailwind v4 classes, and inline `style` for palette colors. TypeScript strict, no `any`. Four spaces. Helper components inside your file.
- Fonts, as Tailwind classes: `font-system` (SF Pro), `font-rounded` (SF Pro Rounded), `font-new-york` (Apple's serif), `font-sf-mono`, `font-inter`, `font-geist`, `font-geist-mono`, `font-jetbrains`, `font-plex-mono`, `font-newsreader`, `font-source-serif`, `font-instrument-serif`, `font-fraunces`, `font-dm-sans`, `font-manrope`, `font-jakarta`, `font-bricolage`, `font-figtree`, `font-instrument-sans`, `font-nunito`. One or two families plus one monospaced face.
- Global CSS classes: `ide-pulse` (slow blink), `ide-caret` (terminal cursor), `ide-flash` (used by CodeView). Set `--sb-thumb` (scrollbar) and `--selection` (text selection) on your root to fit your palette.
- Motion: `framer-motion` is installed. Use motion only as an answer to an action (a menu opens, a panel folds), 120 to 200 ms, and respect reduced motion. Nothing animates in on load.

## What every design must have, all working

1. **Workspaces**, grouped by status (`statusGroups`), each with the state of its agent (working, needs you, unread, error, idle), its +/- counts, and its machine when it is not Home Mac. A click selects it (`selectWorkspace`); the title and branch shown elsewhere follow.
2. **Chat tabs** of the workspace (`chats`, `selectChat`), and a new chat (`newChat`). The chat: messages of the owner, agent text with `RichText`, the "thought" line, tool groups that open (`toggleTools`, `openTools`), the **approval card** (Allow, Always allow, Deny with `answerApproval`, then the result), time and duration, a working sign when `chat.state === "working"`, and a kind empty state for a new chat.
3. **Composer**: a textarea on `draft` / `setDraft`, Enter sends (`send`), the **model picker** (models grouped by agent: Claude Code, OpenCode) whose button carries `data-shot="model"`, the **effort picker**, attach, dictate, and "Runs on <machine>".
4. **Editor**, shown when `center === "code"` and `activeFile` is set: tabs of the open files with a close button (`openFiles`, `closeFile`), the path, a back button (`goBack`, `canGoBack`), `CodeView`, a hint that cmd-click opens a definition, and an obvious way back to the chat.
5. **Tools**: **Changes** (the list, and the diff of `selectedChange`; a click on a diff line calls `openFile(path, newLine)`; color the diff text with `CodeLine`), **Files** (the tree with `expanded` / `toggleFolder`; the control that shows it carries `data-shot="files"`), **Checks** (its control carries `data-shot="checks"`), **Search** (an input with `useSearchInputFocus`, on `query` / `setQuery`, with `resultCount` and `results` grouped by file and `MatchText`; Cmd-Shift-F must bring it into view: the shared state then sets `sideTab` to `"search"`).
6. **Terminals**: a tab for each (`terminals`, `terminalId`, `setTerminalId`) with the name of its machine, the lines styled by kind, the prompt with `terminalCwd`, and the blinking caret.
7. **Docked panels.** Panels sit side by side. They may be separate rounded cards with gaps between them, but nothing covers the chat. Panels resize with `Sash` + `useStored` (start every key with your id, like `v03.tools`), and fold with `usePanels` plus a quiet, visible control.
8. **A Mac window.** Traffic lights at the top left (12 px circles: `#ff5f57`, `#febc2e`, `#28c840`). Root: `h-[100dvh] min-w-[1180px] overflow-hidden`. It must look right at 1512 x 945 and at 1728 x 1117. Nothing overflows or overlaps.

On load, show: the workspaces, the chat "Tie-break rule" with its approval card, the composer, and the tools on Changes. If your direction truly needs the tools or the terminal folded at first, fold them, and make the way to open them obvious.

Accessibility floor: every button is `<button type="button">`, an icon button has an `aria-label`, focus is visible (`focus-visible`) in your palette, body text reaches 7:1 on its surface and secondary text 4.5:1, and every row that can be clicked has a hover state and, where it applies, a selected state.

## Check your own work (required, three rounds or more)

The dev server already runs on port 4318. Do not start or stop it. Do not run `npm install`. Do not touch git.

```
cd /Users/marclamy/conductor/workspaces/ide/caracas-v1/testing-ui
npx tsc --noEmit            # other designers write their files right now: ignore errors that are not in your file
node shot.mjs <your id>     # writes shots/<id>-chat, -code, -search, -files, -checks, -model, -wide (.png) and prints page errors
```

Open every PNG with the Read tool and look at it as a design director would: alignment on a 4 px grid, optical balance, type hierarchy, cramped places, cut-off text, contrast, lonely last lines, baselines that do not line up, anything that looks techy or generic. Fix, shoot again. Compare with `shots/v00-chat.png`: yours must be clearly prettier and calmer.

Also prove the interactions with a short Playwright script in `/tmp` (import `chromium` from `/Users/marclamy/conductor/workspaces/ide/caracas-v1/design/explorer/node_modules/playwright/index.mjs`, launch with `{ channel: "chrome" }`, open `http://localhost:4318/preview/<your id>`): click Allow on the approval card, type a message and press Enter, open the effort picker, open a tool group, switch the terminal tab, and drag a panel edge. Look at a screenshot of each.

## Your report (under 120 words)

Two sentences on how it looks. The palette and the typefaces. Which states you checked in screenshots. Anything you did not finish.
