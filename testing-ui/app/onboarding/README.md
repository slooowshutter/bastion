# The setup screens of the onboarding (card A930)

The four setup screens of `docs/SWIFT-PORT.md` step 3, part 1, drawn in the web for the owner's pick: welcome, where agents run (this Mac, or the home Mac through the pairing by code and Allow), the agent tools on that Mac (`claude`, `codex`, `gh`), and the first project. They end on one line, "Next: a one-minute tour", the hand-off to part 2 (not drawn here). The Swift card comes after the pick.

## Open it

- `/onboarding` shows one variant, with three pickers at the bottom right: the variant, the theme, and the moment of the flow. Every button also walks: Connect waits for the Allow of the other Mac (faked after four seconds), Log in and Install run for two seconds, a folder picks the project.
- `/onboarding?v=stage&s=waiting&theme=clay` opens one moment. `v` is `sheet`, `checklist` or `stage`. `s` is `welcome`, `where`, `code`, `waiting`, `paired`, `tools`, `ready`, `project` or `chosen`. `&bare` hides the pickers.
- `PORT=4318 node app/onboarding/shot.mjs [variant] [moment]` takes the pictures into `shots/onboarding/`, at 1512 x 945: every moment of every variant in Graphite, and the tools in Cursor and the welcome in Clay for each variant.

## What the three share

The same words and the same live things (`content.ts`, `parts.tsx`), so a variant only changes the frame. The words are the landing page's voice. The pairing says what CONTRACTS-7.md 4.5 and 5.2 say: the other Mac shows a code that works once, this Mac types it, the other Mac asks "MacBook Air (Mac) asks to connect to Home Mac" and the owner clicks Allow there. The tools follow the Dashboard's Tools page and CONTRACTS-8.md 4.4: GitHub and one agent are enough to start, a login is never copied between Macs, it opens in a terminal on that Mac. Every color is a variable of the theme in front, so the screens wear Graphite, Cursor, Clay or any of the 21.

The states drawn: Mac choice; tailnet Macs and the code typed; waiting for Allow (with the sheet the other Mac shows, drawn small); paired; a tool logged in, one found and not logged in, one not found (with its install command); every tool ready; the project list with clone; the folder chosen, with the tour line.

## The variants

1. **Sheet** (`v1-sheet.tsx`). One quiet column in the middle of the empty window, one question at a time, the four steps named at the foot. From Linear: a title, one plain sentence, the one thing to do, and "Skip for now". From Raycast: you do the real thing on the screen (type the code, log in, pick the folder) instead of reading about it.
2. **Get started** (`v2-checklist.tsx`). The setup is the first tab of the dock, in the real window. A checklist on the left ticks what is done and opens the step in front; the real thing is on the right. The tab stays until it is closed, so a skipped step waits there. From VS Code's walkthroughs: the "Get started" tab that stays and ticks. From Conductor: the tools are checked on the Mac itself, each with its state and the one thing to do, and the project is a folder or a clone.
3. **Stage** (`v3-stage.tsx`). A short show in the type of the landing page: a headline in the theme's own face ("Your Macs are the cloud."), one paragraph, the chapter rail at the foot, and the real thing lit from behind on the right. From Arc: the first run is a show, and it is short, with Skip at the top. From the landing page: its words and its rail, so the site and the app tell one story.

## The lead's recommendation: 2, Get started

- It is the dock's own first tab. The plan builds the onboarding as a SwiftUI panel inside a dock tab (step 4 of `docs/SWIFT-PORT.md`), and the tour starts from one tab: here the chat tab joins the Get started tab, and the window grows from there. Nothing new to build around it.
- A skipped step has a home. Skip the tools and the tab still shows "Agent tools" unticked; Help opens the tab again. The other two variants forget a skipped step once they close.
- It is the calmest at work: it looks like the app the owner will use all day, in its own tab style per theme (the Cursor picture has the flush blue-edged tab).
- The show belongs to the tour (part 2), which is where Arc's lesson matters. If the owner wants a first moment with more presence, the Stage's welcome can open the Get started tab, as one screen before it.
