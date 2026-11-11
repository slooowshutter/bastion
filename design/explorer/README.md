# Pitwall IDE: 20 designs

One clickable page with 20 layouts of the same IDE. Same fake data, same state; only the design changes.

- Run: `npm run dev`, then open http://localhost:4317/test/ide
- Pick a design with the floating picker (bottom right): arrows, or click it for the list. Drag it anywhere.
- Direct link to one design: `/test/ide?v=v07`. Add `&bare` to hide the picker.
- Try in every design: click a file link in the chat, hold cmd and hover or click a name in the code, press cmd-shift-F.

Files:

- `app/test/ide/shared/data.ts`: all fake content.
- `app/test/ide/shared/ide-state.tsx`: shared state (`useIde`).
- `app/test/ide/shared/parts.tsx`: editor body with cmd-click, chat text, search hit.
- `app/test/ide/variants/vNN-*.tsx`: one file per design. `index.ts` lists them.
- `shot.mjs` and `sheet.py`: screenshots and the contact sheet in `shots/`.
