# The tour of the onboarding (card A950)

Part 2 of the onboarding (`docs/SWIFT-PORT.md` step 3), drawn in the web for the owner before Swift builds it. The setup ends on "Next: a one-minute tour" in the Get started tab; this is that tour. The window starts with one tab, the chat. Each step adds one panel into the dock, where the default layout puts it, and the tour's pointer does one real thing in it. It ends on the full default layout, which stays as the person's own, with "Start your first agent".

It runs on the real dock (`variants/v11-graphite-dock.tsx`), not a drawing of it: the panels, tabs, approval card, diff, terminal, editor and command bar are the dock's own. The sample workspace is the landing page's, "Standings tie-break" in fitfight.

## Open it

- `/onboarding/tour` plays from the start, as "Start the tour" opens it: the Get started tab closes into the chat, then six steps, about 50 seconds.
- `?s=1..6` opens one step. The window first takes, at once, the state the steps before it leave, then the step plays.
- `&theme=clay` wears one theme without saving it. With no theme saved, the tour opens in Graphite.
- `&paused`: each step plays its own thing, then waits for Next. `&bare` hides the pickers.
- `&shot` stops at the step's picture moment; `&shot=handoff` stops while the Get started tab is still open. Only `shot.mjs` needs these.
- The pickers at the bottom right: the theme (all 21, Graphite first), the step, and Playing or Paused.
- Keys: → next step, ← the step before (it plays again), Esc skips to the end; on the last step Esc does nothing. The keys are the dock's while one of its own windows is open that the tour did not open (the command bar, Settings, a menu) or while the person types in a field: Esc then only closes what is open, and the arrows move the caret. In the command bar the tour opens itself (step 5) they stay the tour's.
- `PORT=4350 node app/onboarding/tour/shot.mjs [step] [theme]` takes the pictures into `shots/onboarding/`, at 1512 x 945. The dev server must run on that port.

## The steps

| # | Chapter (as the landing names it) | Title, and its one sentence | Panel added, and where | The real thing done in it |
|---|---|---|---|---|
| | | Hand-off | The Get started tab, every step ticked, gets the chat tab beside it, then closes into it | Nothing: the person just chose Start the tour |
| 1 | Approvals | **Nothing runs until you say Allow.** When an agent wants to run a command, it asks first. One click, and it runs on Home Mac. | The chat, alone | The agent's turn streams word by word, the approval card rises, the pointer clicks Allow; the card waits "Starting it on Home Mac" until the reply lands |
| 2 | Review | **Read all Changes before you merge.** The diff of the branch sits beside the chat: every file the agent touched, with its lines added and removed. | Changes, at the right of the chat, 470 px | The pointer clicks score-fight.ts and its diff opens under the list |
| 3 | Machines | **Your Macs are the cloud.** The tests run on Home Mac, the Mac that stays awake. Every terminal says which Mac it is on. | The terminal "tests", under Changes, 250 px | The pointer clicks into it, `npm test -- lib/scoring` is typed, the results arrive line by line; the card waits "Running on Home Mac" |
| 4 | Editor | **A real editor, one click from the chat.** Click a line of the diff and the file opens there, as a tab beside the chat. | score-fight.ts, as a tab of the chat's group | The pointer clicks line 16 of the diff (the fix); the file opens at that line, which glows |
| 5 | Command bar | **Everything is one ⌘P away.** A few letters find a file. Type > to run a command or change any setting. | route.ts, as a tab of the chat's group | ⌘P shows as keys, the command bar opens, "standings" is typed, the pointer chooses route.ts |
| 6 | Layout | **This window is yours now.** Every panel is a tab: drag it anywhere, or double-click it to give it the whole window. “Reset the layout” brings this one back. | Workspaces at the left, 272 px; Files, Checks and Search beside Changes; the two other chats beside the first; zsh beside tests | The chat comes back in front. The end card takes the message box's place: "Start your first agent" (it starts in fitfight, on Home Mac) and "Play the tour again" |

The end is exactly the dock's default layout (`buildDefault`), with the two files the tour opened as tabs. "Start your first agent" closes the tour and puts the cursor in the message box; in the app it opens the person's own project. "Play the tour again" starts from the chat (the Get started tab is closed by then).

## The frame

- **The card**: the chapter, the step's title and sentence, where the tour is (a dot for each step and "2 of 6"), "Skip the tour", and Next. While the step's thing runs, Next is quiet; while it waits on something, the wait takes its place with a spinner; when the step is done, Next is lit and a shade fills it for the 3.6 seconds before the tour goes on by itself.
- **Where it goes**: it covers no word of the panel shown nor of the chat's last turn, at 1512 x 945 and at 1280 x 800. In the steps of the chat, Changes and the terminal, the chat makes room above its message box (its last turn moves up) and the card sits in that room, at the right, next to the panels that arrive. In the steps of the editor and the command bar, it sits at the foot of the column at the right, on the dimmed terminal. At the end it takes the message box's own place and width. It follows what it sits beside through a ResizeObserver on the groups, the message box and itself, with a look again when the window's content changes or scrolls.
- **The chat's top edge** falls in a gap between two blocks (messages, paragraphs, list items, tool lines), never across a line: the room under the last turn grows by the few pixels that takes.
- **A first run's window**: the sample's "Create PR", data count and "Restart to update" are left out, with CSS scoped to the tour's page.
- **The light**: the rest of the window steps back a little (the window color at 46%) around the step's panel, or the thing in it: the asking turn, Changes, the terminal, the editor, the command bar. No light at the end: the whole window is theirs.
- **The pointer** is the Mac's arrow. It travels on a slight arc, presses (a dip and a ripple in the theme's accent), and rings the Allow button while it rests on it.
- **Travel**: a panel slides in from its side while the panels already there move and resize to their new places, in 520 ms with the dock's ease (0.2, 0, 0, 1). A tab that joins a group fades in where it lands.
- **Reduce motion**: panels appear with no travel, the pointer jumps, the words of the turn come at once, nothing slides or ripples.
- **A skip or a jump** dips the window for a moment while it takes the state of the step. Going on from a finished step does not: the window stays as it is.

## How it is built

- `page.tsx` reads the address and mounts the dock once; `stage.tsx` directs; `frame.tsx` draws the pointer, the card, the keys, the light and the hand-off; `content.ts` holds every word; `isolate.ts` gives the tour its own layouts and settings (only the theme is shared), so a replay never rearranges the owner's testing UI; the page sets it before the dock first reads its storage, and undoes it when it unmounts.
- `clock.ts` gives the page the sample's clock. The shared fake replies read `new Date()` (in `shared/ide-state.tsx`, read-only for this card), so on this page alone (set on mount, undone on unmount, as the storage) `Date` is a proxy of the real one, moved by a fixed amount to start at 2:21 PM today: `new Date()` with no argument and `Date.now()` move on from there, durations stay true, and a date made from a value is untouched. The reply after Allow says "Opus 5.5 at 2:21 PM", next to the sample's 2:15 and 2:21 PM.
- It drives the dock through the handle the landing page uses (`window.__dock`) and the shared state (`useIde`): `addPanel` with the default layout's positions and sizes, `answerApproval` by the real Allow button, `openFile` by the real diff line, the real command bar by `openPalette` and its own input.
- What a panel cannot do by itself for a show is staged on the real panel, with no change to its code: the turn that streams (the Custom Highlight API hides the words not yet said, so the DOM stays React's), the agent at work, the diff that opens on a click, the command typed in the terminal and its lines arriving. Each one is a rule of `sceneCss` in `stage.tsx`.
- Every color is a variable of the theme in front. The only fixed ones are the pointer's black and white and the black of the shadows.

## What the Swift card needs from each panel card

`docs/SWIFT-PORT.md`: "each panel card of step 4 adds its own step", built on the tour engine of step 3. Each panel card should bring, with its panel:

- **The dock**: add a panel at a place of the default layout (beside, under, left of, or as a tab of a group) with a travel (the others move and resize, the new one slides in from its side, 520 ms, the dock's ease), and none with Reduce motion. The frame of any panel and of a thing in it, in window points, for the pointer, the light and the card.
- **Chat (with the approval)**: play a recorded turn of the sample workspace as it streams (the agent at work, its words, then the approval card rising), and expose Allow as a target the tour's pointer can press. The answer and the reply that follows are the panel's own.
- **Changes**: open with the list only, then open the diff of the file the pointer clicks. A diff line as a target that opens the editor at its line.
- **Terminal**: play a recorded command in a sample terminal with no shell behind it: the prompt, the command typed a letter at a time, its lines arriving at their times, the host in the tab ("Home Mac").
- **Editor**: open a file at a line with the glow the web's editor has (`ide-flash`).
- **Command bar**: open by the tour, take typed text, and choose a row as a click does.
- **Workspaces, Files, Checks, Search**: appear in their places at the end; nothing to do in them in this tour. A later card may give each its own step.
- **The tour itself**: the card, the light, the pointer and the keys are the engine's, the same for every step. Words come from one table, in the landing page's chapters. The sample workspace ships with the app and is never the person's data. It plays again from the Help menu and the Dev menu.

## What I took from whom

- **Arc**: the first run is a show, short, and the end is a reveal, not a summary. Here the last step builds the whole window, holds it, then hands it over.
- **Linear**: the keys of a shortcut shown large as you meet it ("Let's try it out" with ⌘K). Here ⌘P appears as two keycaps before the command bar opens. Also its one quiet card per screen and its plain copy.
- **Raycast**: you learn by doing the real thing. Here the tour's pointer does real clicks on the real panels, and if the person clicks Allow (or Always allow, or Deny) first, the tour takes their answer as it is.
- **VS Code walkthroughs**: the Get started tab with steps that tick, reopened from the Help menu. The tour starts by closing that tab into the chat, so the setup and the tour are one path.
- **Figma**: the coach mark beside its target, with "3 of 6" and Next, and the rest of the canvas stepping back. Here the card sits beside the step's panel and the light falls on it.
- **Warp**: the onboarding happens on the real surface (its callouts sit on the real input), and its layout picture builds up as each panel is switched on. Here the real window builds up, one panel per step.

## The pictures

In `shots/onboarding/`, at 1512 x 945:

- `tour-0-get-started.png`: the hand-off, the chat tab beside the Get started tab
- `tour-1-chat.png`, `tour-2-changes.png`, `tour-3-terminal.png`, `tour-4-editor.png`, `tour-5-palette.png`, `tour-6-layout.png`: each step at its moment, in Graphite
- `tour-cursor-1-chat.png`, `tour-cursor-6-layout.png`, `tour-clay-1-chat.png`, `tour-clay-6-layout.png`: the first and last steps in Cursor and Clay

## Not done here

- "Start the tour" in `/onboarding` does not open this page: `testing-ui/` files that exist are read-only for this card.
- In a theme whose tabs are wide (Clay), the chat's group at the end holds its five tabs with almost no room to spare; the dock may then show its own overflow menu on that bar. That is the dock's behavior, not the tour's.
