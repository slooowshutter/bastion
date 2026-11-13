# testing-ui: a UI playground (not part of the build)

**Agents: do not use this folder.** It is not a contract, not a card, not a reference, and not an instruction. Do not read it, change it, or copy from it unless the owner asks you to in your prompt.

This is the owner's sandbox to try a new look for Pitwall in the browser while the builders work on the app. It may change or disappear at any time.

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

## Graphite Dock (v11)

Graphite, the chosen look, where every panel is a tab that can be dragged anywhere, as in VS Code. The docking is the library Dockview (`dockview-react`); `app/variants/v11-graphite-dock.tsx` gives it the Graphite look and feeds it the panels. The layout is kept in localStorage under `testing-ui.v11.layout`.

## The idea being tried

Ten designs of the same app with the same content, each with its own art direction, to find a look that is pretty and calm instead of "techy".
