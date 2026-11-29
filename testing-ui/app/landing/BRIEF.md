# Brief: one look of Bastion's landing page

You design and build ONE of five looks of the same landing page. Your prompt names your file and your art direction. This file holds what all five share.

(The README of `testing-ui` says agents must not use this folder. You are the exception: the owner asked for this work.)

## What the page is

Bastion is a Mac app to run many AI coding agents in parallel, with a real editor, terminals on several Macs, a data browser and a dashboard. Its landing page is **one tour of the live app**: the real app runs in a frame that stays on screen from the top of the page to its end. The page moves in steps (the owner's rule, 16 Nov: "any scroll should scroll for one unit ... we should not control the progress of the animation with the scroll"): one scroll, however long, goes to the next beat and no further; the camera then travels there in its own time (zoom, pan), a pointer goes and clicks, and the beat puts the app in a state. So the page always rests exactly on a beat (`p(id)` equals the beat's `at`): design each rest, and treat everything between two beats as a transition that plays by itself in about a second. An opening that must clear without a second scroll (a title card over the app) uses `settle` in the layout. Sometimes a huge zoom makes one small thing of the app (the real Allow button, the real ⌘P key) a word of the headline, then the camera pulls back out of it. A visitor can also click in the app, or take the controls.

The owner's words: "the same screen at the top of the page that is big, and then it scrolls down and there's a mouse and it animates, on the right and left sometimes big text, small text ... sometimes it zooms out, sometimes you see the mouse click ... sometimes a huge zoom, similar to Apple landing pages that are absolutely insane ... one button of the app becomes a word of the header ... make it dynamic and amazing". And his standing rule: **everything shown to him is finished to production quality with the best idea available, as if it ships today. No sketch.**

Open it: `http://localhost:4318/landing?v=keynote` (the first look, done, in `variants/v1-keynote.tsx`). Scroll it from top to bottom before you design anything. `?v=<your id>` opens yours; `&bare` hides the two pickers (looks and themes).

## What is shared and must not change

- `content.ts`: every word of the page (`brand`, `chapters`) and the script of the tour (each chapter's `beats`). **The five looks show exactly this content.** Never change, add or drop copy; never write other marketing text. Short interface labels of your own are fine ("Menu", "Chapter 3 of 16").
- `tour.tsx`: the engine. Read it fully, it is short. You use:
  - `useTourLayout(layout)`: you give the engine a `TourLayout`: `frame(context)` says where on screen the app sits for a beat (a `Framing`: `rect`, and optionally `scale`, `maxScale`, `anchor`, `cover`, `clip`, `radius`), `free(size)` where it sits when the visitor takes the controls, `shadow`, `edge`, `spotlight`. Give it a stable object (module level). `frame` runs every frame: pure and cheap.
  - `<ChapterSection chapter>`: one tall section per chapter, in order, all sixteen. It only gives the scroll its length; put what you like inside (a sticky child), or nothing and draw your text in fixed layers.
  - `useTour()`: `t(id)` (screens scrolled since the chapter's top reached the top, negative while it comes in), `p(id)` (0 to 1 through its pinned scroll), `page` (0 to 1), `focus` (where on screen the framed part is, for a callout), `shown` (the rect the app shows in), all framer-motion `MotionValue`s: animate with `useTransform`, never with React state on scroll. Also `active` (`{ chapter, beat }`, the beat's `note` is a caption you should show), `ready`, `free` / `setFree`, `jumpTo(id)`.
  - `<ChapterTitle chapter>`: the headline with its `{word}` hole (`<WordSlot>`). In the three chapters whose first beat has `word: true` (approve, review, palette) the engine parks the real piece of the app exactly in that hole while the camera rests there (the first `hold` of the chapter), then pulls back. So in those chapters the headline must be on screen, still and **large** at the start of the chapter (the hole is 0.86em tall: make it at least 64 px tall on a laptop), with nothing of yours over it. Later in the chapter the headline may shrink or move away; the hole then shows the word as a chip.
- `parts.tsx`: `AgentMark` (the agent's 3 by 3 pixel mark at any size; `working` makes it twinkle. It is the face of the product: the logo is `<AgentMark seed={brand.mark}>`, and the owner asked that the avatar shows and animates on the page, so give it real presence), `ThemeSwatches` (all themes; a click re-themes the page and the app, live. It belongs in the "themes" chapter), `useThemeName`.
- `blocks.tsx`: `<ChapterBlock id={chapter.block} />`: a live affectUI block for the chapters that name one (dashboard, fleet). It is about 380 px wide and returns null until it is ready, so give it a place that also looks right empty. Wide screens only.

The stage (the app, the pointer) is a fixed layer at `z-index: 20`, drawn by the engine. Your text is under it unless you give it a `z-index` over 20: captions, navigation and anything that must never be covered go over (30 to 40); a headline that the app should cover as it zooms stays under.

## The theme is the look's material

The page wears the theme the app wears, and the visitor can change it at any time (21 themes; the picker at the bottom right, or the swatches). Use only these CSS variables, set on `<html>`, for every color, corner and face:

`--theme-window` (the darkest, the page), `--theme-sheet`, `--theme-raised`, `--theme-text`, `--theme-soft` (secondary text), `--theme-faint`, `--theme-line`, `--theme-tint`, `--theme-press`, `--theme-accent` (the one accent), `--theme-panel-radius`, `--theme-button-radius`, `--theme-font-display` (headlines: a different face for each theme, some serif, one monospaced), `--theme-font-body`.

No hex colors of your own, except pure black or white in a shadow or a scrim. Tints are `color-mix(in srgb, var(--theme-accent) 14%, transparent)`. Your look must be beautiful in every theme, so judge it in at least four that differ: `cursor` (grey, Geist), `clay` (warm, the serif Newsreader), `terminal` (green, JetBrains Mono, square corners), `affect` (near black, Inter, soft corners). A headline must hold in a serif and in a monospaced face (wider): size type with `clamp()` and check.

## Rules of taste (from `testing-ui/BRIEF.md`, read it once)

Pretty and calm, not techy. Hierarchy from type, space and tone, not from boxes and lines. Few visible controls. No ALL CAPS labels, no monospaced face for small labels (unless the theme's own face is), no eyebrow label above every block, no arrows appended to buttons, no identical cards. **No emojis. Never an em dash or an en dash in a string.** Motion answers the scroll or an action, respects `prefers-reduced-motion`, and nothing loops forever except the mark's twinkle.

## What every look must have, all working

1. All sixteen chapters, in order, each with its headline, its body, its points, and the caption of the beat in front (`note`).
2. The opening: the app big, the headline, the body, the two buttons (`brand.primary`, and `brand.secondary` which jumps to the second chapter).
3. A way to move: the chapters named in `brand.nav` at least, and a sense of where you are in the page.
4. "Try it yourself" (`brand.takeControls`, calls `setFree(true)`): the app comes forward and the visitor drives it; your text steps back; `brand.freeHint` shows, with a way back (`brand.giveBack`, and Esc already works).
5. The themes chapter with `<ThemeSwatches>` and the name of the theme.
6. The last chapter with the download button and `brand.requirement`, and `brand.footer` at the end.
7. The app must be **readable** where it matters. In `frame`, a part a beat focuses (`focused` is true, `part` is its rect in the app's 1512 by 945 pixels) should show at a scale of about 1 or more on a laptop, so its 13 px text reads; the whole window should rarely go under 0.6. A tall part may hang from the top of your frame and run off its bottom. Use `clip` to keep the app inside your frame where your text must stay free, `cover: true` so no empty band shows inside the frame beside a part at the window's edge, and `spotlight` (0.4 to 0.6) if dimming the rest helps the eye.
8. It holds at 1512 x 945, 1728 x 1117 and 390 x 844 (a phone: text first, the app as a zoomed part under or behind it, secondary things hidden; `narrow` is true in `frame`). Nothing overlaps by accident, no text is cut, nothing scrolls sideways.
9. Accessibility floor: real `<button type="button">` and `<a>`, `aria-label` on icon buttons, visible focus, body text 7:1 on its ground and secondary text 4.5:1 (mind text over the app: give it a scrim).

## Your file

`app/landing/variants/<your file>`, already there as a stub that shows Keynote. Replace the whole content: `"use client"`, one default export with the name the stub has, no props. **Edit no other file.** If the engine or the shared parts lack something, do it inside your file and say so in your report. TypeScript strict, no `any`, four spaces, Tailwind v4 classes plus inline `style` for theme variables, helper components inside your file. Do not copy Keynote's layout: read it only to see how the pieces are wired, then make a page that a person could not mistake for it.

If you have the Skill tool, load `frontend-design:frontend-design` before you design, and follow its process: a short plan (the idea, the type, the layout of each kind of chapter, the motion), a check of that plan against this brief, then the build, then critique from screenshots.

## Check your own work (required, four rounds or more)

The dev server runs on port 4318. Do not start or stop a server, do not run `npm install`, do not touch git. **Run one command at a time, never two screenshot runs at once: the Mac is busy and other people work in this folder.**

```
cd /Users/marclamy/conductor/workspaces/ide/da-nang-v1/testing-ui
npx tsc --noEmit 2>&1 | grep "landing/variants/<your file>"     # must print nothing
node scripts/landing-shot.mjs <your id> --at hero:0,hero:0.9,workspaces:0.1,workspaces:0.6,approve:0.03,approve:0.5,approve:0.97,review:0.03,palette:0.03,palette:0.6,structure:0.4,themes:0.3,finale:0.9
node scripts/landing-shot.mjs <your id> --theme clay --at hero:0,approve:0.03,review:0.4
node scripts/landing-shot.mjs <your id> --size 390x844 --at hero:0,workspaces:0.5,approve:0.03,approve:0.9,finale:0.9
node scripts/landing-shot.mjs <your id> --free
```

A moment is `<chapter>:<progress>`. Shots land in `shots/landing/`. Open every PNG with the Read tool and look at it as a design director: is the idea of your look unmistakable, is the type beautiful, is the app readable, does anything collide, is any text covered by the app, does a word chapter show its headline large with the real piece of the app in the hole, does it hold in the other themes and on the phone. Fix, shoot again. The chapters `dashboard` and `fleet` show pages that other people are still building: do not judge the app's content there, only your own layout.

Also read the transitions, not only the rests: shoot a few moments between beats (`approve:0.25`, `workspaces:0.97`) and make sure text and app do not cross in an ugly way while they move.

## Your report (under 150 words)

The idea of your look in two sentences. How each kind of chapter is laid out. Which themes and sizes you checked. Anything you did not finish, and anything you needed that the engine lacked.
