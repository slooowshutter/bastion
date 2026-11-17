# The Dashboard: how a page is built

The Dashboard is a tab of the v11 dock (the button in the title bar, or "+" then Dashboard) and a page alone at `/dashboard?page=<id>`. It is the owner's view over every workspace, agent and Mac. It is built from affectUI's blocks, wearing the theme the app wears.

Marc's rule: everything is finished to production quality, as if it ships today. No sketch, no placeholder, no lorem ipsum.

## Where things are

- `components/ui/*.tsx`: affectUI items, copied **unchanged** from `~/conductor/workspaces/affect-ui/castries/src/components/ui/` by `node scripts/aui-sync.mjs <item> ...` (it follows their `@/components/ui/...` imports). Never edit a copied file: a later sync would undo it. Their docs are in `~/conductor/workspaces/affect-ui/castries/docs/<item>.md`, their demos (real props and data shapes) in `src/gallery/demos.tsx` and `src/gallery/pro/*.tsx`.
- `app/dashboard/aui-theme.tsx`: `<AuiTheme>`, the wrapper that makes affectUI items wear the app's theme (colors, lines, radius, face, accent). Every affectUI item on a page sits inside one.
- `app/dashboard/data.ts`: the fake content of the Dashboard, derived from `app/shared/data.ts` (workspaces, hosts, chats, models) and `app/variants/v11-settings.ts` (Claude accounts, machines, sub-agents, the allow list). One world: the same workspace names, Macs and numbers as the rest of the app.
- `app/dashboard/index.tsx`: the contract with the dock. `dashboardPages`, `setDashboardPage`, `useDashboardPage`. Do not change its exports.
- `app/dashboard/shell.tsx`: the frame of the tab: the page list, the page in front, the standalone window.
- `app/dashboard/pages/<id>.tsx` (or a folder `pages/<id>/`): one page each. `export function Page(): ReactNode`.

## The look

- The page sits on the sheet of its tab: `var(--theme-sheet)`. Raised things `var(--theme-raised)`, lines `var(--theme-line)` (rare), text `var(--theme-text)`, secondary `var(--theme-soft)`, the one accent `var(--theme-accent)`. Radii come from the theme too: `var(--theme-panel-radius)` for a card, `var(--theme-button-radius)` for a control. Never a hex for a neutral: every neutral is a theme variable or a `color-mix` of two.
- Status colors mean one thing everywhere, as in the dock: needs you `#F2A65A`, passed or healthy `#7BC58F`, failed `#E5857B`.
- The agent's face is affectUI's `Avatar` with `kind="agent"`: a 3 by 3 pixel mark made from the agent's id, that twinkles while it works (`working`). Use it wherever an agent shows. The main agent is called Chief.
- Type: the interface face is inherited. 13 px body, 12 to 12.5 px secondary, 14 to 15 px titles, one big number where a page has one. Code, commands and paths use `font-[family-name:var(--code-font)]`.
- The rules of `testing-ui/BRIEF.md` hold: pretty and calm, not techy; few visible controls; hierarchy from type, space and tone; no ALL CAPS labels; no em dash or en dash in any string; no emojis; no meta strings joined with middle dots; no eyebrow label above every block.
- It must look right in every theme. Check at least Graphite, Midnight, Clay and Affect (the theme picker writes `localStorage["pitwall-themes.variant"]`; the shot script takes `--theme`).

## Behaviour

- Everything works, with fake data: tabs switch, filters filter, Approve approves and the row leaves, a toggle toggles, a menu opens with the keyboard. An affectUI item brings most of this: feed it state and handle its callbacks so the page reacts (a count goes down, a toast says what happened).
- The page fills its box: the root is `h-full`, inner areas scroll, nothing scrolls the window. It holds from 700 px wide (a dock tab) to 1700 px (alone).
- Motion only as an answer to an action or to show live work, and it respects reduced motion.
- Accessibility floor: every button is `<button type="button">`, an icon button has `aria-label`, focus is visible, body text reaches 7:1 on its surface and secondary text 4.5:1.
- Give the root of each page `data-dashboard-page="<id>"`, and each main block a `data-demo="<short-name>"` (for example `data-demo="needs-you-list"`): the landing page's tour points its camera and its cursor at them.

## Commands

The dev server runs on port 4318. Do not start or stop a server, do not run `npm install`, do not touch git. Run one command at a time, never two screenshot runs at once: the Mac is busy.

```
cd /Users/marclamy/conductor/workspaces/ide/da-nang-v1/testing-ui
npx tsc --noEmit 2>&1 | grep -E "app/dashboard|components/ui"     # must print nothing for your files
node scripts/dashboard-shot.mjs <page> [--theme clay] [--sizes 1512x945,900x900]
```

Shots land in `shots/dashboard/`. Open every one with the Read tool and look at it as a design director: alignment, hierarchy, cramped places, cut text, contrast, a block that still wears affectUI's own grey instead of the theme. Fix, shoot again. Three rounds at least.

## For the next builders

- **A page.** Write `app/dashboard/pages/<id>.tsx` with `export function Page()` and replace its entry in `pages/registry.tsx` (today `Building`). Start from `<PageFrame id="<id>">` of `kit.tsx`: it fills the tab, scrolls inside it, sets `data-dashboard-page`, keeps the shared column (1,180 px at most) and is a container, so a page lays itself out with `@[1040px]:grid-cols-2`. No page title: the page list says where you are. `pages/overview.tsx` and `pages/agents.tsx` are the models.
- **A block.** `node scripts/aui-sync.mjs <item>` copies it (the Clean style is `<item>-clean`, the one the Dashboard uses) and writes `aui-theme.generated.css` again, so the block wears the theme at once. The shell already wraps every page in `<AuiTheme>`. Anywhere else (the landing page): `<AuiTheme><MissionControl ... /></AuiTheme>`, from `app/dashboard/aui-theme`. Inside it your own chrome can use `--at-window`, `--at-sheet`, `--at-raised`, `--at-text`, `--at-soft`, `--at-accent`, `--at-line`, `--at-tint`, `--at-press`, `--at-green`, `--at-amber`, `--at-red`.
- **A color that is wrong** (a blue drawn in the SVG itself, a light text on a pale accent): add a rule to the hand section at the end of `aui-theme.css`, written `.aui-theme.aui-theme .ui-<abbr>__<part>`. Never edit `components/ui/*` or the generated sheet. A block's styles are hoisted by React 19, so only a rule with more classes wins over them.
- **Width.** Many items cap their own width (lanes and tree 760 px, tool map 680, monitor 372, breakdown 360). `className="!max-w-none"` lifts the cap, and `![--ui-<abbr>-<name>:248px]` sets one of an item's own variables.
- **The world.** `data.ts` is the day as it stands at "now": `agents`, `leadIds`, `events`, `runs`, `tools`, `toolsOf`, `spend`, `activity`, `today`, `fmt`, `seeded`, and the app's own data again (`workspaces`, `hosts`, `claudeAccounts`, `machines`, `allowList`). `useDashboard()` of `state.ts` is that world live: `agents`, `leads`, `needsYou`, `runs`, and the answers `allow`, `deny`, `retry`, `dismiss`, `pause`, `resume`, `stop`, `open`. Read agents from it and answer through it, so the count of the page list and every other page follow. `selectAgent(id)` then `setDashboardPage("agents")` shows an agent in depth.
- **Time.** Give `useClock()` to a block as `now`. A block that takes no `now` (Agent Monitor) counts from `Date.now()`: give it `toReal(time)`.
- **Traps.** Agent Tree calls `onSelect` for the clicked card and then for every card above it: keep the first call, as `pages/agents.tsx` does. After you delete a route, remove its folder in `.next/types/app/`, or `tsc` keeps an error on it. `node scripts/dashboard-shot.mjs <page> --scroll 900` shows what is below the fold.
