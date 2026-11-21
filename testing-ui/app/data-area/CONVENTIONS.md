# The Data area: how a page is built

Eighteen pages, built at the same time by eighteen designers, must read as one product. These rules make that so.

## What you own

- `app/data-area/pages/<your page>/`: everything of your page. Split it as you like (`variant-a.tsx` ... `variant-e.tsx`, a `parts.tsx` for what the five share, a `logic.ts`).
- `tests/data/<your page>.mjs`: the Playwright script that proves the page works.
- Nothing else. Do not edit `data.ts`, `kit.tsx`, `shell.tsx`, `registry.ts`, the v11 files, `app/shared/`, or another page. Other designers are writing their pages right now.
- If the shared data lacks something, derive it in your folder from `data.ts`, deterministically (`seeded`, `hash`), and name it in your report so it can move into `data.ts`. If the kit lacks a part, build it in your folder and say so.

## The contract

`index.tsx` exports:

```tsx
export const meta: PageMeta = {
    id: "<your page>",
    title: "...",            // keep the title the stub has
    connection: "...",       // the connection id from data.ts it opens on
    variants: [              // exactly five, ids "a" to "e"
        { id: "a", name: "Two or three words", note: "One sentence that says its idea." },
        ...
    ],
    states: ["review", "join", ...], // every state a screenshot can ask for
};
export function Page({ variant, state }: PageProps) { ... }
```

- `variant` is "a" to "e". `state` comes from `?state=` in the URL (null otherwise): open the page directly in that state (a menu open, a sheet shown, a key selected), so a screenshot can show it. Without a state, the page opens in its most telling state.
- The page fills its box: the root is `h-full` and nothing scrolls the window. Inner areas scroll.
- The five variants show the same content and the same data. Only the visual treatment changes: layout (tree or breadcrumb, side panel or sheet), density (calm reading view or dense working grid), what shows and what waits for hover or a menu, how state is shown. If two variants differ only in spacing, replace one.

## The look: Graphite (v11)

- Import the palette and the parts from `../../kit`: `g`, `tagColor`, `hues`, `ramp`, `mono`, `Button`, `IconButton`, `Segmented`, `Switch`, `Field`, `Menu`, `MenuButton`, `MenuItem`, `Sheet`, `Grid`, `CellValue`, `Null`, `TagMark`, `Source`, `ProductionFrame`, `SendToAgent`, `AgentTagChip`, `CompletionMenu`, `completionKeys`, `rankItems`, `looseMatch`, `LineChart`, `Bars`, `BarList`, `Sparkline`, `SplitBar`, `Meter`, `Badge`, `Facts`, `CodeBlock`, `Section`, `Empty`, `Working`, `fmt`, `useNow`, `useCountdown`, `say`, `useDataNav`. Read `kit.tsx` once, fully.
- Interface type is SF Pro (inherited). Code, keys, SQL and values use `mono` (the editor font the owner chose). Sizes: 13 px body, 12 to 12.5 px secondary, 14 to 15 px titles, rarely bigger. Weights 400, 500, 600.
- Surfaces: the page sits on `g.sheet`. Raised things use `g.raised`, menus `g.menu`. Lines are `g.line` and are rare: hierarchy comes from type, space and tone.
- Radii nest: 14 px panel, 12 px card, 10 px block, 8 px control, 6 px badge.
- Tags mean one thing everywhere: Local green, Remote orange, Production red (`TagMark`, `tagColor`). A Production connection puts the whole page in `ProductionFrame`.
- Edits waiting for cmd-S: yellow (changed cell), green (new row), red and struck through (deleted). Use `g.changed`, `g.added`, `g.deleted`.
- Categories (sports, groups, key types, chart series): `hues`, in order. Dates and numbers: `ramp`.
- The rules of `testing-ui/BRIEF.md` hold: pretty and calm, not techy; few visible controls, the rest on hover or in a menu; no ALL CAPS labels; no em dash or en dash in any string; no emojis; no meta strings joined with middle dots (the one exception is the spec's own `.env.local · DATABASE_URL`, which `Source` draws); no eyebrow label above every block; no arrow appended to a button.
- The same words for the same things: "Send to agent", "Review N changes", "Load more", "Read 40,000 of 1,204,000 keys", "Show versions", "Get info", "Copy link", "Find similar", "Ask in words". Times in the owner's zone (Paris) with UTC on hover (`fmt.local`, `fmt.utc`). Sizes with `fmt.bytes`, counts with `fmt.int` or `fmt.compact`.
- Motion only as an answer to an action, 120 to 200 ms, `ease` from the kit, and it respects reduced motion. Nothing animates in on load.

## Data

- All content comes from `app/data-area/data.ts`. Read its section for your page fully. Never write lorem ipsum, never "and so on".
- Big sets are functions (`pgRows`, `listObjects`, `scanKeys`, `webhookDocument`, `mapPoints`): call them, page by page, as the real engine would.
- "Now" is `NOW` in data.ts (Sunday 15 November 2026, 18:42 in Paris). Lifetimes count down from the moment the page opens (`useCountdown`).
- Images and files to show: `previewAssets` (real files in `public/data-area/`).

## Behaviour

- It really works: typing filters, keys move through menus (up, down, Tab, Return, Escape), buttons do what they say (with fake data), sheets open and close, Load more loads more.
- Big lists draw only what is in view (`Grid` does). A map of 20,000 points draws on a canvas.
- "Send to agent" uses `SendToAgent` with an `AgentTag` (see `agentTags` in data.ts for the wording). Pass `production` when the connection is Production: the warning comes by itself.
- Accessibility floor: every button is `<button type="button">`, an icon button has `aria-label`, focus is visible, body text reaches 7:1 on its surface and secondary text 4.5:1 (`g.mute` on `g.sheet` passes; `g.faint` is only for decoration and NULL), every clickable row has a hover state and, where it applies, a selected state.

## The window

- Alone at `http://localhost:55000/data/<your page>` (`?variant=b&state=review`, `&bare` hides the picker). It must look right at 1512 x 945 and at 1728 x 1117.
- In the v11 dock it is a tab, about 750 px wide at 1512 x 945. Check it holds at `--sizes 900x900` too: nothing cut, nothing overlapping.

## Commands

The dev server runs on port 55000. Do not start or stop it, do not run `npm install`, do not touch git. Other pages are being written at the same time: if the error overlay names a file that is not yours, wait a minute and shoot again; never touch that file.

```
cd /Users/marclamy/conductor/workspaces/ide/da-nang-v1/testing-ui
npx tsc --noEmit 2>&1 | grep "data-area/pages/<your page>"         # must print nothing
node scripts/data-shot.mjs <your page>                                # all five variants, both sizes
node scripts/data-shot.mjs <your page> --states review,join          # the states
node scripts/data-shot.mjs <your page> --variants a --sizes 900x900  # the dock width
node tests/data/<your page>.mjs                                       # your Playwright proof
```

Shots land in `shots/data/<your page>/`. Open every one with the Read tool and look at it as a design director: alignment, type hierarchy, cramped places, cut text, contrast, anything techy or generic. Fix, shoot again. Three rounds at least.

The Playwright script imports `chromium` from `/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs`, launches with `{ channel: "chrome" }`, opens your page, does what proves it works (for your page: see the task), flips all five variants (`?variant=a` to `e`), checks for page errors, and exits with code 1 on any failure. Keep it short.
