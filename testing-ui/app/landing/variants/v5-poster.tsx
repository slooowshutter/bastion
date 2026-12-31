"use client";

// Poster: type is the picture. Each chapter is a printed sheet: its headline set as wide as the screen, every line fitted to
// the width and trimmed to its capitals, one flat field of the theme's accent that the letters cross (they turn to the
// window's color on it), and the app as the one photograph, lying over the type. The small text is an imprint in a corner.
//
// How it holds together:
//   - Every line is measured in em, then `compose` sets the whole sheet from those measures: the lines, the photograph,
//     the color field, the mark and the imprint. Nothing is placed by CSS flow, so a change of face re-sets the sheet.
//   - The tour's layout reads the photograph's place from `plans`, written by each sheet as it is composed.
//   - A color field is a window on a second copy of the headline, in the window's color: both copies slide together.

import { AnimatePresence, motion, useReducedMotion, useTransform, type MotionValue } from "framer-motion";
import { useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode, type RefObject } from "react";
import { ChapterBlock } from "../blocks";
import { brand, chapters } from "../content";
import { AgentMark, ThemeSwatches, useThemeName } from "../parts";
import { APP, ChapterSection, WordSlot, useTour, useTourLayout, type Chapter, type Framing, type Rect, type TourLayout } from "../tour";

const NAV = 44;
/** The column of numbers down the right edge: the sheet ends where it begins. */
const GUTTER = 38;
const RATIO = APP.h / APP.w;
const HOLE = "{word}";
/** From a baseline to the capitals of the next line, as a part of the larger of the two sizes: more when letters hang under the baseline. */
const LEAD = { hung: 0.2, clean: 0.13 };
/** How far under its baseline a row reaches, in em: a hanging letter or the hole, a comma, or nothing. */
const dropOf = (row: string) => (/[gjpqy]/.test(row) || row.includes(HOLE) ? 0.23 : /[,;]/.test(row) ? 0.1 : 0.015);
/** The mark draws its nine squares from the corner of its box, a little wider than the size it is given. */
const MARK = 1.12;

const display = "font-[family-name:var(--theme-font-display)]";
const ring = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--theme-accent)]";

const clamp = (value: number, low = 0, high = 1) => Math.min(high, Math.max(low, value));
const smooth = (value: number) => {
    const t = clamp(value);
    return t * t * (3 - 2 * t);
};
const two = (value: number) => String(value).padStart(2, "0");

// The sheet --------------------------------------------------------------------------------------------

/** The sheet: the screen without the gutter. */
type Env = { vw: number; vh: number; narrow: boolean };
type Metric = { w: number; h: number };
/** The lines of a headline, in em: their width, the height of their capitals, and the width of the hole. */
type Measured = { lines: Metric[]; slot: number };
type Placed = { x: number; y: number; w: number; h: number; fs: number };
type Field = Rect & { radius?: string; clip?: string; drift: [number, number] };
type Figure = Rect & { seed: string; dark: boolean; leaves?: boolean };
type Corner = { left?: number; right?: number; top?: number; bottom?: number; width: number; wide?: boolean };
type Plan = {
    lines: Placed[];
    /** Where the photograph sits. */
    photo: Rect;
    /** The opening's second place: the window alone, as large as the screen lets it be. */
    big?: Rect;
    field: Field | null;
    mark: Figure | null;
    imprint: Corner;
    /** The opening's second column, under the mark. */
    aside?: Corner;
    /** The row of swatches of the themes chapter. */
    chart?: { x: number; y: number; size: number; width: number };
    /** An affectUI block, on a wide screen. */
    block?: Corner;
};

/** What each sheet composed last: the tour's layout reads the photograph's place here. */
const plans = new Map<string, Plan>();

/** The rows of a headline. On a phone a long row is cut in two, so each row can still be as wide as the screen. */
function rowsOf(chapter: Chapter, narrow: boolean): string[] {
    const rows = chapter.title.split("\n");
    if (!narrow) return rows;
    const cut = (row: string): string[] => {
        const words = row.split(" ");
        if (words.length < 2) return [row];
        const size = (word: string) => (word.includes(HOLE) ? word.length - HOLE.length + 4 : word.length);
        const total = words.reduce((sum, word) => sum + size(word) + 1, -1);
        let best = 1;
        let score = Infinity;
        let run = -1;
        for (let at = 1; at < words.length; at++) {
            run += size(words[at - 1]) + 1;
            // The hole never stands alone on its row.
            const alone = words.slice(at).join(" ") === HOLE || words.slice(0, at).join(" ") === HOLE;
            const off = Math.abs(run - total / 2) + (alone ? 100 : 0);
            if (off < score) {
                score = off;
                best = at;
            }
        }
        return [words.slice(0, best).join(" "), words.slice(best).join(" ")];
    };
    const holed = rows.some((row) => row.includes(HOLE));
    let out = rows.flatMap((row) => (row.includes(HOLE) ? cut(row) : [row]));
    while (out.length < (holed ? 3 : 4)) {
        const longest = out.reduce((best, row, at) => (!row.includes(HOLE) && row.length > 14 && (best < 0 || row.length > out[best].length) ? at : best), -1);
        if (longest < 0) break;
        out = [...out.slice(0, longest), ...cut(out[longest]), ...out.slice(longest + 1)];
    }
    return out;
}

type TypeOptions = { x: number; w: number; top: number; bottom: number; /** How many lines stand at the top: the rest stand on the foot. */ head: number; hole: number; maxFs: number; budget: number; /** How far each line reaches under its baseline, in em. */ drop: number[]; /** Tighter or looser than the usual space between lines. */ lead?: number };

/** Every line as wide as `w`. The line with the hole is the largest; all of them shrink together when they are too tall. */
function typeset(metrics: Metric[], o: TypeOptions): Placed[] {
    let sizes = metrics.map((line) => Math.min(o.w / line.w, o.maxFs));
    if (o.hole >= 0) sizes = sizes.map((size, at) => (at === o.hole ? size : Math.min(size, sizes[o.hole])));
    const gap = (at: number) => (at + 1 < sizes.length && at + 1 !== o.head ? (o.drop[at] > 0.15 ? LEAD.hung : LEAD.clean) * (o.lead ?? 1) * Math.max(sizes[at], sizes[at + 1]) : 0);
    const tall = sizes.reduce((sum, size, at) => sum + size * metrics[at].h + gap(at), 0);
    const k = Math.min(1, o.budget / tall);
    sizes = sizes.map((size) => size * k);
    const placed = sizes.map((fs, at) => ({ x: o.x, y: 0, w: metrics[at].w * fs, h: metrics[at].h * fs, fs }));
    let y = o.top;
    for (let at = 0; at < o.head && at < placed.length; at++) {
        placed[at].y = y;
        y += placed[at].h + gap(at);
    }
    // The last line stands on the foot of the sheet with what hangs under it.
    y = o.bottom - (placed.length > o.head ? (o.drop[placed.length - 1] - 0.015) * placed[placed.length - 1].fs : 0);
    for (let at = placed.length - 1; at >= o.head; at--) {
        y -= placed[at].h;
        placed[at].y = y;
        if (at > o.head) y -= gap(at - 1);
    }
    return placed;
}

/** The lines beside a square as tall as they are together: the place of the mark. */
function lockup(metrics: Metric[], o: TypeOptions, side: "left" | "right"): { lines: Placed[]; square: Rect } {
    let room = 0;
    let lines = typeset(metrics, o);
    let tall = 0;
    for (let turn = 0; turn < 12; turn++) {
        lines = typeset(metrics, { ...o, x: side === "left" ? o.x + room : o.x, w: o.w - room });
        const last = lines[lines.length - 1];
        tall = last.y + last.h - lines[0].y;
        room = tall + lines[0].fs * 0.2;
    }
    return { lines, square: { x: side === "left" ? o.x : o.x + o.w - tall, y: lines[0].y, w: tall, h: tall } };
}

/** The measures every sheet shares, from the size of the screen. */
function sheetOf({ vw, vh }: Env) {
    const inset = Math.round(clamp(vw * 0.037, 36, 76));
    // A serif's capitals rise a little over the height its file gives them: the head keeps room for that.
    const top = NAV + 18;
    const bottom = vh - 24;
    const pw = Math.round(Math.min(vw - inset * 2, Math.max(907, Math.min(vw * 0.66, ((vh - NAV) * 0.62) / RATIO))));
    return { inset, top, bottom, width: vw - inset * 2, right: vw - inset, pw, ph: Math.round(pw * RATIO), iw: Math.round(clamp(vw * 0.2, 280, 340)) };
}

const box = (x: number, y: number, w: number, h: number): Rect => ({ x: Math.round(x), y: Math.round(y), w: Math.round(w), h: Math.round(h) });

/** One sheet, set: the type first, then everything else by reference to it. */
function compose(chapter: Chapter, env: Env, rows: string[], m: Measured): Plan {
    if (env.narrow) return composeNarrow(chapter, env, rows, m);
    const { vw, vh } = env;
    const s = sheetOf(env);
    const all = rows.length;
    const hole = rows.findIndex((row) => row.includes(HOLE));
    const drop = rows.map(dropOf);
    // A tall, narrow face cannot have every line as wide as the sheet and leave room for the rest: the lines then shrink together.
    // `room` is what a sheet keeps for its imprint: more where the imprint stands between two lines.
    const free = s.bottom - s.top;
    const room = { stacked: free - 330, between: free - 400, opening: free - 400 };
    const options: TypeOptions = { x: s.inset, w: s.width, top: s.top, bottom: s.bottom, head: all, hole, maxFs: vh * 0.5, budget: Math.max(220, room.stacked), drop };
    const set = (head: number, more?: Partial<TypeOptions>) => typeset(m.lines, { ...options, head, ...more });
    /** Under the letters that hang below a baseline. */
    const under = (line: Placed, at: number) => line.y + line.h + line.fs * drop[at];
    /** A photograph on the foot of the sheet, its top edge over the last line: it covers at most `over` of that line. */
    const low = (last: Placed, x: number, w = s.pw, over = 0.3) => {
        const y = Math.max(last.y + last.h * (1 - over), s.bottom - w * RATIO);
        return box(x, y, w, s.bottom - y);
    };
    /** A photograph hung from the top, its foot over the first line. */
    const high = (first: Placed, x: number, w = s.pw, over = 0.26) => {
        const end = first.y + first.h * over;
        const y = Math.max(s.top, end - w * RATIO);
        return box(x, y, w, end - y);
    };
    /** A photograph between two lines, lying over both: `share` of what it has too much goes over the upper one. */
    const mid = (a: Placed, b: Placed, x: number, share = 0.5, w = s.pw, max = 0.34) => {
        const from = a.y + a.h;
        const to = b.y;
        const h = w * RATIO;
        const over = h - (to - from);
        if (over <= 0) return box(x, from - over * share, w, h);
        const up = Math.min(over * share, a.h * max);
        const down = Math.min(over * (1 - share), b.h * max);
        return box(x, from - up, w, to - from + up + down);
    };
    const foot = vh - s.bottom;
    /** A wide and tall screen has a place for an affectUI block beside the imprint. */
    const roomy = vw >= 1700 - GUTTER && vh >= 1040;

    switch (chapter.id) {
        case "hero": {
            // The two lines at the head and the foot of the sheet, the window between them, lying over both.
            const lines = set(1, { budget: Math.max(220, room.opening) });
            const [a, b] = lines;
            // The window hangs just under the first baseline, where the letters that hang go behind it, and lies over the second line.
            const photo = box((vw - s.pw) / 2, a.y + a.h + 8, s.pw, Math.min(s.ph, b.y + b.h * 0.4 - (a.y + a.h + 8)));
            const side = photo.x - s.inset - 30;
            const band = b.y - b.h * 0.26;
            // The mark, then the points under it, end before the band of the accent: the mark is smaller where the letters are tall.
            const size = clamp((band - photo.y - 22 - 26 - 140) / MARK, 96, Math.min(400, side / MARK));
            const w = Math.min(vw - 96, (vh - NAV - 36) / RATIO);
            const column = photo.x + photo.w + 30;
            return {
                lines,
                photo,
                big: box((vw - w) / 2, NAV + (vh - NAV - w * RATIO) / 2, w, w * RATIO),
                field: { x: 0, y: band, w: vw, h: vh - band + 60, drift: [0, -14] },
                mark: { x: column, y: photo.y + 22, w: size * MARK, h: size * MARK, seed: brand.mark, dark: false },
                imprint: { left: s.inset, top: photo.y + 8, width: side },
                aside: { left: column, top: photo.y + 22 + size * MARK + 26, width: side },
            };
        }
        case "workspaces": {
            const lines = set(all);
            const d = Math.min(vh * 0.4, 420);
            return {
                lines,
                photo: low(lines[all - 1], s.right - s.pw),
                field: { x: s.right - d * 0.94, y: NAV + 10, w: d, h: d, radius: "50%", drift: [-10, 18] },
                mark: null,
                imprint: { left: s.inset, bottom: foot, width: s.iw },
            };
        }
        case "approve": {
            // The headline on the foot of the sheet. A bar of the accent completes the short line.
            const lines = set(0);
            const [a] = lines;
            const from = a.x + a.w + a.fs * 0.2;
            const d = Math.min(vh * 0.36, 380);
            return {
                lines,
                photo: high(a, s.right - s.pw),
                field: s.right - from > 80 ? { x: from, y: a.y, w: s.right - from, h: a.h, drift: [0, 0] } : { x: s.inset, y: a.y - d - 40, w: d, h: d, radius: "50%", drift: [0, 14] },
                mark: null,
                imprint: { left: s.inset, top: s.top + 6, width: s.iw },
            };
        }
        case "chat": {
            // The agent's face, giant, on a disc of the accent: the photograph comes and lies over half of it.
            const lines = set(all);
            const last = lines[all - 1];
            const photo = low(last, s.inset, s.pw, 0.2);
            const d = Math.min(photo.h * 0.86, 500);
            const disc = { x: photo.x + photo.w - d * 0.58, y: photo.y + (photo.h - d) / 2 };
            const size = d * 0.6;
            return {
                lines,
                photo,
                field: { ...disc, w: d, h: d, radius: "50%", drift: [12, 0] },
                mark: { x: disc.x + (d - size) / 2, y: disc.y + (d - size) / 2, w: size, h: size, seed: chapter.wordMark ?? brand.mark, dark: true, leaves: true },
                imprint: { right: s.inset, bottom: foot, width: Math.min(s.iw, s.right - (disc.x + d) - 28) },
            };
        }
        case "editor": {
            // A tall photograph: code is read down. It stands on a column of the accent that runs the height of the sheet.
            const lines = set(1, { budget: Math.max(220, room.between) });
            const [a, b] = lines;
            const w = Math.round(s.pw * 0.8);
            const from = a.y + a.h * 0.78;
            const to = b.y + b.h * 0.16;
            const photo = box(s.right - w, from, w, to - from);
            return {
                lines,
                photo,
                field: { x: photo.x - w * 0.16, y: NAV, w: w * 0.62, h: vh - NAV, drift: [-16, 0] },
                mark: null,
                imprint: { left: s.inset, top: under(a, 0) + 22, width: s.iw },
            };
        }
        case "review": {
            // The headline on the foot, the photograph hung from the top on a band of the accent.
            const lines = set(0);
            const [a] = lines;
            // The photograph is as wide as the words before the hole, and as tall as the sheet lets it be: a diff is read down.
            const slot = a.x + a.w - m.slot * a.fs;
            const end = a.y + a.h * 0.22;
            const photo = box(s.inset, s.top, Math.min(s.pw, slot - s.inset - 28), end - s.top);
            const band = Math.round((vh - NAV) * 0.36);
            return {
                lines,
                photo,
                field: { x: 0, y: NAV - 40, w: vw, h: band + 40, drift: [0, 14] },
                mark: null,
                imprint: { right: s.inset, top: s.top + 6, width: s.iw },
            };
        }
        case "machines": {
            const lines = set(1, { budget: Math.max(220, room.between) });
            const [a, b] = lines;
            const d = vh * 0.66;
            return {
                lines,
                photo: mid(a, b, s.inset, 0.4),
                field: { x: s.right - d * 0.86, y: vh - d * 0.42, w: d, h: d, radius: "50%", drift: [0, -18] },
                mark: null,
                imprint: { right: s.inset, top: under(a, 0) + 22, width: s.iw },
            };
        }
        case "dock": {
            // A wedge of the accent under the headline: the letters change color along its edge.
            const lines = set(0);
            const [a] = lines;
            const wedge = { w: vw * 0.66, h: vh * 0.6 };
            return {
                lines,
                photo: high(a, s.right - s.pw),
                field: { x: 0, y: vh - wedge.h, w: wedge.w, h: wedge.h + 40, clip: "polygon(0 0, 100% 100%, 0 100%)", drift: [-18, 0] },
                mark: null,
                imprint: { left: s.inset, top: s.top + 6, width: s.iw },
            };
        }
        case "palette": {
            // The hole is on the foot of the sheet: the photograph stays clear of it.
            const lines = set(1, { bottom: s.bottom - 16, budget: Math.max(220, room.between) });
            const [a, b] = lines;
            const from = a.y + a.h * 0.8;
            const to = b.y - b.fs * 0.2;
            const d = Math.min(vh * 0.42, 420);
            return {
                lines,
                photo: box(s.right - s.pw, from, s.pw, Math.min(to - from, s.ph)),
                field: { x: -d * 0.3, y: b.y + b.h / 2 - d / 2, w: d, h: d, radius: "50%", drift: [16, 0] },
                mark: null,
                imprint: { left: s.inset, top: under(a, 0) + 22, width: s.iw },
            };
        }
        case "data": {
            const lines = set(1, { budget: Math.max(220, room.between) });
            const [a, b] = lines;
            const r = Math.min(vh * 0.5, 480);
            return {
                lines,
                photo: mid(a, b, s.right - s.pw, 0.36),
                field: { x: vw - r, y: NAV - 20, w: r + 40, h: r + 20, radius: "0 0 0 100%", drift: [10, -10] },
                mark: null,
                imprint: { left: s.inset, top: under(a, 0) + 22, width: s.iw },
            };
        }
        case "structure": {
            // A wall of three lines beside a column of the accent. The photograph lies over the word they share; the imprint is set wide under the last one.
            const column = Math.round(vw * 0.1);
            const field: Field = { x: s.right - column, y: NAV - 40, w: vw - s.right + column + 40, h: vh - NAV + 80, drift: [0, 0] };
            const wall = set(all, { w: s.width - column - 24, lead: 0.8, budget: free * 0.8 });
            const w = wall[1].w * 0.5 - 6;
            if (w < vw * 0.4) {
                // A narrow face: its shared word is too small to carry the photograph. The lines stand smaller, the photograph under them.
                const lines = set(all, { w: s.width - column - 24, lead: 0.8, budget: free - 420 });
                return { lines, photo: low(lines[all - 1], s.right - column - 24 - s.pw, s.pw, 0.3), field, mark: null, imprint: { left: s.inset, bottom: foot, width: Math.min(s.iw, s.right - column - 24 - s.pw - s.inset - 28) } };
            }
            const second = wall[1];
            const y = Math.max(second.y + second.h * 0.46, s.bottom - s.ph);
            const left = s.inset + w + 28;
            return {
                lines: wall,
                photo: box(s.inset, y, w, s.bottom - y),
                field,
                mark: null,
                imprint: { left, bottom: foot - 16, width: s.right - left, wide: true },
            };
        }
        case "stores": {
            // Short letters: the photograph is larger here. A square of the accent stands over the imprint.
            const lines = set(all);
            const last = lines[all - 1];
            const top = last.y + last.h * 0.8;
            const w = Math.min(s.width - s.iw - 36, (s.bottom - top) / RATIO);
            const photo = box(s.inset, s.bottom - w * RATIO, w, w * RATIO);
            const side = s.right - (photo.x + photo.w) - 36;
            return {
                lines,
                photo,
                field: { x: s.right - side, y: photo.y, w: side, h: side, drift: [0, 16] },
                mark: null,
                imprint: { right: s.inset, bottom: foot, width: side },
            };
        }
        case "dashboard": {
            // The mark, giant, on a tile of the accent as tall as the two lines beside it.
            const { lines, square } = lockup(m.lines, options, "right");
            const last = lines[all - 1];
            const size = (square.w * 0.84) / MARK;
            const photo = low(last, s.inset, Math.min(s.pw, square.x - s.inset - 28), 0.26);
            const column = Math.min(square.w, s.iw + 40);
            return {
                lines,
                photo,
                field: { ...square, radius: "calc(var(--theme-panel-radius) * 2)", drift: [0, 0] },
                mark: { x: square.x + (square.w - size * MARK) / 2, y: square.y + (square.h - size * MARK) / 2, w: size * MARK, h: size * MARK, seed: brand.mark, dark: true },
                imprint: { right: s.inset, bottom: foot, width: column },
                // Between the tile and the imprint, in their column.
                block: roomy ? { right: s.inset, top: square.y + square.h + 30, width: column } : undefined,
            };
        }
        case "fleet": {
            // A column of the accent down the left of the sheet: the lines start on it, the imprint lies on it.
            const lines = set(2, { budget: Math.max(220, room.between) });
            const column = s.inset + s.iw + 36;
            const top = under(lines[1], 1) + 18;
            // With a block, the photograph gives it a column of its own beside the accent.
            const x = column + 28 + 380 + 28;
            const from = lines[1].y + lines[1].h * 0.72;
            return {
                lines,
                photo: roomy ? box(x, from, s.right - x, lines[2].y + lines[2].h * 0.3 - from) : mid(lines[1], lines[2], s.right - s.pw, 0.45),
                field: { x: -40, y: NAV - 40, w: column + 40, h: vh - NAV + 80, drift: [-12, 0] },
                mark: null,
                imprint: { left: s.inset, top, width: s.iw },
                block: roomy ? { left: column + 28, top: top + 14, width: 380 } : undefined,
            };
        }
        case "themes": {
            // One line, and under it every theme as a chart of colors. In a tall, narrow face the line stops short of the width,
            // so the photograph under the chart keeps its size.
            const size = Math.round(clamp(s.width / 34, 28, 44));
            const room = s.bottom - s.ph - 26 - size - 16 - s.top;
            const lines = set(all, { budget: Math.max(90, (room * m.lines[0].h) / (m.lines[0].h + drop[0])) });
            const [a] = lines;
            const chart = { x: s.inset, y: Math.round(under(a, 0) + 16), size, width: s.width };
            const top = chart.y + size + 26;
            const w = Math.min(s.pw, (s.bottom - top) / RATIO);
            const d = Math.min(vh * 0.44, 440);
            return {
                lines,
                photo: box(s.right - w, s.bottom - w * RATIO, w, w * RATIO),
                field: { x: vw - d * 0.62, y: a.y + a.h / 2 - d / 2, w: d, h: d, radius: "50%", drift: [0, 14] },
                mark: null,
                imprint: { left: s.inset, bottom: foot, width: s.iw },
                chart,
            };
        }
        default: {
            // The last sheet: the accent takes the upper half, the mark and the headline stand on it in the window's color.
            const { lines, square } = lockup(m.lines, options, "left");
            const last = lines[all - 1];
            const size = (square.w * 0.94) / MARK;
            const edge = under(last, all - 1) + 26;
            return {
                lines,
                photo: low(last, s.right - s.pw, s.pw, 0.24),
                field: { x: -40, y: NAV - 40, w: vw + 80, h: edge - NAV + 40, drift: [0, 12] },
                mark: { x: square.x + (square.w - size * MARK) / 2, y: square.y + (square.h - size * MARK) / 2, w: size * MARK, h: size * MARK, seed: brand.mark, dark: true },
                imprint: { left: s.inset, bottom: foot, width: s.iw },
            };
        }
    }
}

/** A phone: the headline as wide as the screen, the photograph under it, the imprint under that. */
function composeNarrow(chapter: Chapter, env: Env, rows: string[], m: Measured): Plan {
    const { vw, vh } = env;
    const inset = 14;
    const width = vw - inset * 2;
    const hole = rows.findIndex((row) => row.includes(HOLE));
    const lines = typeset(m.lines, { x: inset, w: width, top: NAV + 14, bottom: vh, head: rows.length, hole, maxFs: vh * 0.17, budget: vh * 0.35, drop: rows.map(dropOf) });
    const first = lines[0];
    const last = lines[lines.length - 1];
    const y = Math.round(last.y + last.h + last.fs * dropOf(rows[rows.length - 1]) + 12);
    const index = chapters.indexOf(chapter);
    // What the imprint needs under the photograph: the opening and the last sheet carry buttons, the themes their swatches.
    const need = index === 0 ? 292 : chapter.id === "themes" ? 286 : index === chapters.length - 1 ? 250 : 176;
    const h = Math.round(clamp(vh - y - need, 180, vh * 0.48));
    const d = vw * 0.62;
    const fields: Field[] = [
        { x: -20, y: last.y - last.h * 0.3, w: vw + 40, h: last.h * 1.6, drift: [0, -6] },
        { x: vw - d * 0.72, y: NAV + 8, w: d, h: d, radius: "50%", drift: [-6, 8] },
        { x: -20, y: NAV - 20, w: vw * 0.34 + 20, h: y - NAV + 20, drift: [-6, 0] },
        { x: vw - d * 0.5, y: first.y + first.h * 0.4, w: d, h: d, radius: "50%", drift: [0, 8] },
    ];
    return {
        lines,
        photo: { x: inset, y, w: width, h },
        field: fields[index % fields.length],
        mark: null,
        imprint: { left: inset, top: y + h + 26, width },
    };
}

// The tour's layout ------------------------------------------------------------------------------------

/** A beat that frames the whole window, on a sheet whose photograph shows a part of it instead: the zoom, and the point of the window that stays put. */
function cropOf(id: string, beat: number, rect: Rect, narrow: boolean): { scale: number; anchor: [number, number] } | null {
    if (narrow) {
        // Each page shows where its content begins: the command bar from its first letter, a Dashboard page from its headings.
        const anchors: Record<string, [number, number]> = { review: [1, 0], machines: [1, 1], palette: [0.4, 0], data: [0.1, 0], structure: [0.44, 0.12], stores: [0, 0], dashboard: [0.16, 0], fleet: [0.16, 0] };
        if (id === "review" && beat < 2) return { scale: 0.8, anchor: [0.42, 0] };
        return { scale: 0.8, anchor: anchors[id] ?? [0.42, 0] };
    }
    switch (id) {
        case "chat":
            return beat === 3 ? { scale: 1, anchor: [0.42, 0.25] } : null;
        case "review":
            return beat >= 2 ? { scale: 1, anchor: [1, 0] } : null;
        case "machines":
            return beat === 1 ? { scale: 1.2, anchor: [1, 1] } : null;
        case "palette":
            return { scale: 1, anchor: [0.5, 0] };
        case "data":
            return beat === 1 ? { scale: 0.84, anchor: [0, 0] } : null;
        case "structure":
            // The page without its list of tables: from its headings to the small list the pointer clicks in.
            return { scale: rect.w / 1050, anchor: [0.714, 0] };
        case "dashboard":
        case "fleet":
            return { scale: Math.max(0.72, rect.w / APP.w), anchor: [0, 0] };
        default:
            return null;
    }
}

const layout: TourLayout = {
    shadow: "0 46px 110px -30px color-mix(in srgb, var(--theme-window) 78%, black), 0 16px 36px -16px color-mix(in srgb, var(--theme-window) 60%, black)",
    edge: "0 0 0 1px var(--theme-line)",
    spotlight: 0.42,
    frame: ({ chapter, beat, beatIndex, part, focused, vw, vh, narrow }): Framing => {
        const plan = plans.get(chapter.id);
        const radius = narrow ? 10 : 12;
        if (!plan) {
            const w = Math.min(vw - 28 - GUTTER, 907);
            return { rect: { x: (vw - GUTTER - w) / 2, y: (vh - w * RATIO) / 2, w, h: w * RATIO }, radius };
        }
        if (chapter.id === "hero" && beatIndex > 0 && plan.big) return { rect: plan.big, radius: 14 };
        const rect = plan.photo;
        if (!focused) {
            const crop = cropOf(chapter.id, beatIndex, rect, narrow);
            if (crop) return { rect, scale: crop.scale, anchor: crop.anchor, cover: true, clip: "rect", radius };
            // The whole window, as wide as the photograph. A photograph less tall than the window shows its head.
            return { rect, scale: rect.w / APP.w, anchor: [0.5, 0], cover: true, clip: "rect", radius };
        }
        // A part of the window, large. A part too tall for the photograph hangs from its top.
        const fit = Math.min(rect.w / part.w, rect.h / part.h);
        const scale = narrow ? clamp(fit, 0.85, 1.25) : part.w > rect.w ? Math.max(0.82, rect.w / part.w) : clamp(fit * 1.15, 1.06, 1.6);
        const tall = part.h * scale > rect.h + 1;
        // A part too wide for a phone shows from its left edge, where its lines begin, not from its middle.
        const wide = narrow && part.w * scale > rect.w + 1;
        const ax = wide ? (10 + scale * (beat.pad ?? 16)) / (rect.w - scale * part.w) : 0.5;
        return { rect, scale, anchor: [ax, tall ? 0 : 0.5], cover: true, clip: "rect", radius };
    },
    free: ({ vw, vh, narrow }) => {
        const w = narrow ? vw * 2.2 : Math.min(vw - GUTTER - 48, (vh - NAV - 104) / RATIO);
        return { rect: { x: (vw - (narrow ? 0 : GUTTER) - w) / 2, y: NAV + 14, w, h: w * RATIO }, anchor: narrow ? [0, 0] : [0.5, 0.5], radius: 12 };
    },
};

// Measuring --------------------------------------------------------------------------------------------

/** The size of the page's own scroll box: the same numbers the tour frames the app with. */
function useEnv(root: RefObject<HTMLElement | null>): Env {
    const [env, setEnv] = useState<Env>({ vw: 0, vh: 0, narrow: false });
    useLayoutEffect(() => {
        const scroller = root.current?.closest<HTMLElement>("[data-tour-scroller]");
        if (!scroller) return;
        const read = () => {
            const narrow = scroller.clientWidth < 820;
            const vw = scroller.clientWidth - (narrow ? 0 : GUTTER);
            const vh = scroller.clientHeight;
            setEnv((before) => (before.vw === vw && before.vh === vh ? before : { vw, vh, narrow }));
        };
        read();
        const observer = new ResizeObserver(read);
        observer.observe(scroller);
        return () => observer.disconnect();
    }, [root]);
    return env;
}

/** The lines of a headline in em, read again whenever one changes size: a face loads, the theme changes, the hole takes its shape. */
function useMeasured(count: number, key: string) {
    const refs = useRef<(HTMLElement | null)[]>([]);
    const [measured, setMeasured] = useState<Measured | null>(null);
    useLayoutEffect(() => {
        const read = () => {
            const lines: Metric[] = [];
            let slot = 0;
            for (let at = 0; at < count; at++) {
                const element = refs.current[at];
                if (!element) return;
                const fs = parseFloat(getComputedStyle(element).fontSize) || 100;
                lines.push({ w: element.offsetWidth / fs, h: element.offsetHeight / fs });
                const hole = element.querySelector<HTMLElement>("[data-word-slot]");
                if (hole) slot = hole.offsetWidth / fs;
            }
            if (lines.some((line) => line.w <= 0 || line.h <= 0)) return;
            setMeasured((before) => {
                const same = before && before.lines.length === lines.length && Math.abs(before.slot - slot) < 0.004 && before.lines.every((line, at) => Math.abs(line.w - lines[at].w) < 0.004 && Math.abs(line.h - lines[at].h) < 0.004);
                return same ? before : { lines, slot };
            });
        };
        read();
        const observer = new ResizeObserver(read);
        for (const element of refs.current.slice(0, count)) if (element) observer.observe(element);
        return () => observer.disconnect();
    }, [count, key]);
    return [measured, refs] as const;
}

// The type ---------------------------------------------------------------------------------------------

const css = `
.poster-line { position: absolute; left: 0; top: 0; display: block; white-space: nowrap; line-height: 1; text-box: trim-both cap alphabetic; font-family: var(--theme-font-display); font-weight: 720; letter-spacing: -0.045em; font-synthesis: none; font-kerning: normal; }
@supports not (text-box: trim-both cap alphabetic) { .poster-line { line-height: 0.78; } }
.poster-mark .landing-mark[data-working] i[data-on] { animation-name: poster-twinkle; animation-duration: 4.5s; animation-delay: calc(var(--turn) * 500ms) !important; }
.poster-mark .landing-mark i:nth-child(1) { --turn: 0; } .poster-mark .landing-mark i:nth-child(2) { --turn: 1; } .poster-mark .landing-mark i:nth-child(3) { --turn: 2; }
.poster-mark .landing-mark i:nth-child(4) { --turn: 3; } .poster-mark .landing-mark i:nth-child(5) { --turn: 4; } .poster-mark .landing-mark i:nth-child(6) { --turn: 5; }
.poster-mark .landing-mark i:nth-child(7) { --turn: 6; } .poster-mark .landing-mark i:nth-child(8) { --turn: 7; } .poster-mark .landing-mark i:nth-child(9) { --turn: 8; }
@keyframes poster-twinkle { 0%, 84%, 100% { opacity: 1; } 92% { opacity: 0.3; } }
@media (prefers-reduced-motion: reduce) { .poster-mark .landing-mark[data-working] i[data-on] { animation: none; } }
.poster-tick:hover .poster-tick-name, .poster-tick:focus-visible .poster-tick-name { opacity: 1; transform: none; }
`;

/** What stands in the hole once the app has left it looks like the piece it stands for: a tab and a key are dark, the Allow button is light. */
const stand: Record<string, CSSProperties> = {
    review: { background: "var(--theme-sheet)", color: "var(--theme-text)", boxShadow: "inset 0 0 0 1px var(--theme-line)" },
    palette: { background: "var(--theme-raised)", color: "var(--theme-text)", boxShadow: "inset 0 0 0 1px var(--theme-line)" },
};

type Motion = { time: MotionValue<number>; pinned: number; /** When the lines start to slide, in screens: a line with the app in its hole stays still until the camera leaves. */ from: number; /** When they leave the sheet. */ out: number; first: boolean; last: boolean; amp: number; far: number };

/** One line of a headline. `copy` is the second print, in the window's color, seen through the color field. */
function Line({ chapter, row, at, place, slot, copy, motion: m, lineRef }: { chapter: Chapter; row: string; at: number; place: Placed | null; slot: number; copy?: boolean; motion: Motion; lineRef?: (element: HTMLElement | null) => void }) {
    const dir = at % 2 ? 1 : -1;
    const x = useTransform(m.time, (t) => {
        // Set true at the head of the chapter, the lines then part slowly, each its own way.
        const drift = clamp((t - m.from) / Math.max(0.01, m.pinned - m.from));
        const enter = m.first ? 0 : 1 - smooth((t + 0.6) / 0.52);
        const exit = m.last ? 0 : smooth((t - m.out) / 0.44);
        return dir * (m.amp * drift + m.far * (exit - enter));
    });
    const parts = row.split(HOLE);
    return (
        <motion.span ref={lineRef} className="poster-line" style={{ left: place?.x ?? 0, top: place?.y ?? 0, fontSize: place?.fs ?? 100, x }}>
            {parts.map((part, index) => (
                <span key={index}>
                    {index > 0 ? copy ? <span style={{ display: "inline-block", verticalAlign: "middle", width: `${slot}em`, height: "0.86em", marginBlock: "-0.2em" }} /> : <WordSlot chapter={chapter} style={{ marginBlock: "-0.2em", ...stand[chapter.id] }} /> : null}
                    {part}
                </span>
            ))}
        </motion.span>
    );
}

// The imprint ------------------------------------------------------------------------------------------

function Points({ points, className }: { points: string[]; className?: string }) {
    return (
        <ul className={`flex flex-col gap-[5px] text-[13px] leading-[1.42] text-[var(--theme-soft)] ${className ?? ""}`}>
            {points.map((point) => (
                <li key={point} className="flex gap-2.5">
                    <span aria-hidden className="mt-[7px] size-[5px] flex-none" style={{ background: "var(--theme-accent)" }} />
                    <span>{point}</span>
                </li>
            ))}
        </ul>
    );
}

const solid = "inline-flex h-10 items-center justify-center px-4 text-[14.5px] font-medium transition-[filter,transform,background-color] duration-150 active:scale-[0.98]";

function Download({ small = false, className }: { small?: boolean; className?: string }) {
    const { jumpTo } = useTour();
    return (
        <a
            href="#finale"
            onClick={(event) => {
                event.preventDefault();
                jumpTo("finale");
            }}
            className={`${solid} ${ring} hover:brightness-110 ${small ? "!h-7 !px-3 !text-[12.5px]" : ""} ${className ?? ""}`}
            style={{ background: "var(--theme-text)", color: "var(--theme-window)", borderRadius: "var(--theme-button-radius)" }}
        >
            {brand.primary}
        </a>
    );
}

/** The small text of a sheet: its number, its body and its points, on a ground of the window's color. */
function Imprint({ chapter, index, corner, narrow, children }: { chapter: Chapter; index: number; corner: Corner; narrow: boolean; children?: ReactNode }) {
    // The opening carries the name where the other sheets carry their number.
    const number =
        index === 0 ? (
            <span className={`${display} block font-bold leading-[0.8] tracking-[-0.04em] ${narrow ? "text-[26px]" : "text-[46px]"}`}>{brand.name}</span>
        ) : (
            <span aria-label={`Chapter ${index + 1} of ${chapters.length}`} className={`${display} block font-light tabular-nums leading-[0.8] tracking-[-0.04em] ${narrow ? "text-[34px]" : "text-[68px]"}`} style={{ color: "var(--theme-accent)" }}>
                {two(index + 1)}
            </span>
        );
    const body = (
        <p className={`${narrow ? "text-[14px]" : "text-[14.5px]"} leading-[1.5] text-[var(--theme-text)]`} style={{ textWrap: "pretty" }}>
            {chapter.body}
        </p>
    );
    if (corner.wide) {
        return (
            <div className="grid grid-cols-[auto_minmax(0,1.25fr)_minmax(0,1fr)] items-start gap-x-6">
                {number}
                {body}
                {chapter.points ? <Points points={chapter.points} /> : null}
            </div>
        );
    }
    if (narrow) {
        return (
            <div className="flex gap-3.5">
                {number}
                <div className="flex min-w-0 flex-col gap-3">
                    {body}
                    {children}
                </div>
            </div>
        );
    }
    return (
        <div className="flex flex-col gap-4">
            {number}
            {body}
            {chapter.points && chapter.id !== "hero" ? <Points points={chapter.points} /> : null}
            {children}
        </div>
    );
}

// One sheet --------------------------------------------------------------------------------------------

function Sheet({ chapter, index, env }: { chapter: Chapter; index: number; env: Env }) {
    const { t, p, free, jumpTo } = useTour();
    const reduce = useReducedMotion() ?? false;
    const themeName = useThemeName();
    const rows = useMemo(() => rowsOf(chapter, env.narrow), [chapter, env.narrow]);
    const [measured, refs] = useMeasured(rows.length, rows.join("|"));
    const plan = useMemo(() => (measured && measured.lines.length === rows.length && env.vw > 0 ? compose(chapter, env, rows, measured) : null), [chapter, env, rows, measured]);
    useLayoutEffect(() => {
        if (plan) plans.set(chapter.id, plan);
    }, [chapter.id, plan]);

    const first = index === 0;
    const last = index === chapters.length - 1;
    const pinned = chapter.screens - 1;
    const time = t(chapter.id);
    const progress = p(chapter.id);
    // The camera rests in the hole of the headline for the first part of the way to the second beat.
    const worded = chapter.beats[0]?.word === true;
    const rest = worded ? (chapter.beats[1]?.at ?? 0.4) * pinned * (chapter.beats[0]?.hold ?? 0.32) : 0;
    const opacity = useTransform(time, (value) => Math.min(first ? 1 : smooth((value + 0.62) / 0.48), last ? 1 : 1 - smooth((value - pinned + 0.04) / 0.4)));
    const visibility = useTransform(opacity, (value): "hidden" | "visible" => (value < 0.01 ? "hidden" : "visible"));
    // The opening's headline leaves early: the window rises to fill the screen, and the two lines part before it.
    const out = first ? 0.18 : pinned - 0.04;
    const lines: Motion = { time, pinned, from: rest, out, first, last, amp: reduce ? 0 : env.narrow ? 6 : Math.min(24, env.vw * 0.016), far: reduce ? 0 : env.vw * 0.07 };
    const words = useTransform(time, (value) => (first ? 1 - smooth((value - out) / 0.4) : 1));

    // The color field drifts with the scroll; the second print inside it drifts back, so it stays on the first.
    const through = useTransform(time, (value) => (reduce ? 0 : clamp(value / Math.max(0.01, pinned))));
    const drift = plan?.field?.drift ?? [0, 0];
    const fx = useTransform(through, (value) => value * drift[0]);
    const fy = useTransform(through, (value) => value * drift[1]);
    const bx = useTransform(fx, (value) => -value);
    const by = useTransform(fy, (value) => -value);
    // A mark that leaves: the giant face of the chat chapter gives its place to the photograph.
    const figure = useTransform(time, (value) => (plan?.mark?.leaves ? 1 - smooth((value - rest) / Math.max(0.01, (chapter.beats[1]?.at ?? 0.4) * pinned - rest)) : 1));
    // The opening's imprint steps back when the window rises to fill the screen.
    const small = useTransform([opacity, progress] as MotionValue<number>[], ([sheet, done]: number[]) => (first ? sheet * (1 - smooth((done - 0.2) / 0.14)) : sheet));
    const smallVisibility = useTransform(small, (value): "hidden" | "visible" => (value < 0.01 ? "hidden" : "visible"));

    const Heading = first ? "h1" : "h2";
    const set = (copy: boolean) =>
        rows.map((row, at) => (
            <span key={at}>
                <Line chapter={chapter} row={row} at={at} place={plan?.lines[at] ?? null} slot={measured?.slot ?? 1} copy={copy} motion={lines} lineRef={copy ? undefined : (element) => void (refs.current[at] = element)} />{" "}
            </span>
        ));
    const field = plan?.field;
    const mark = plan?.mark;
    const corner = plan?.imprint;
    // A corner is measured on the sheet: on the screen, the gutter is to its right.
    const place = (c: Corner): CSSProperties => ({ left: c.left, right: c.right === undefined ? undefined : c.right + (env.narrow ? 0 : GUTTER), top: c.top, bottom: c.bottom, width: c.width });
    const ground: CSSProperties = { background: "var(--theme-window)" };

    return (
        <>
            {/* Under the app: the type, the color field, the mark. */}
            <motion.div data-sheet={chapter.id} className="pointer-events-none fixed left-0 top-0 z-[1] overflow-hidden" style={{ width: env.vw || "100%", height: env.vh || "100%", opacity: plan ? opacity : 0, visibility }}>
                <motion.div className="absolute inset-0" style={{ opacity: words }}>
                    <Heading className="absolute inset-0 m-0 transition-opacity duration-500" style={{ color: "var(--theme-text)", opacity: free ? 0.07 : 1 }}>
                        {set(false)}
                    </Heading>
                </motion.div>
                <div aria-hidden={mark ? undefined : true} className="absolute inset-0 transition-opacity duration-500" style={{ opacity: free ? 0 : 1 }}>
                    {field ? (
                        <motion.div aria-hidden className="absolute overflow-hidden" style={{ left: field.x, top: field.y, width: field.w, height: field.h, borderRadius: field.radius, clipPath: field.clip, background: "var(--theme-accent)", x: fx, y: fy }}>
                            <motion.div className="absolute" style={{ left: -field.x, top: -field.y, width: env.vw, height: env.vh, color: "var(--theme-window)", x: bx, y: by, opacity: words }}>
                                {set(true)}
                            </motion.div>
                        </motion.div>
                    ) : null}
                    <motion.div className="absolute inset-0" style={{ opacity: words }}>
                        {mark ? (
                            <motion.div className="poster-mark absolute" style={{ left: mark.x, top: mark.y, opacity: figure }}>
                                <AgentMark seed={mark.seed} size={mark.seed === brand.mark ? mark.w : mark.w / MARK} tile={false} working color={mark.dark ? "var(--theme-window)" : "var(--theme-accent)"} />
                            </motion.div>
                        ) : null}
                        {plan?.aside && chapter.points ? (
                            <div className="absolute" style={place(plan.aside)}>
                                <Points points={chapter.points} />
                            </div>
                        ) : null}
                    </motion.div>
                </div>
            </motion.div>

            {/* Over the app: the imprint, on its own ground. */}
            {corner ? (
                <motion.aside className="pointer-events-none fixed z-30" style={{ ...place(corner), opacity: free ? 0 : small, visibility: free ? "hidden" : smallVisibility }}>
                    <div className="pointer-events-auto" style={{ ...ground, padding: env.narrow ? "2px 0 0" : "14px 18px 16px", marginInline: env.narrow ? 0 : -18 }}>
                        <Imprint chapter={chapter} index={index} corner={corner} narrow={env.narrow}>
                            {first ? (
                                <div className={`flex gap-2.5 ${env.narrow ? "flex-row flex-wrap" : "flex-col"}`}>
                                    <Download />
                                    <button type="button" onClick={() => jumpTo("workspaces")} className={`${solid} ${ring} text-[var(--theme-text)] hover:bg-[var(--theme-press)]`} style={{ boxShadow: "inset 0 0 0 1px color-mix(in srgb, var(--theme-text) 26%, transparent)", borderRadius: "var(--theme-button-radius)" }}>
                                        {brand.secondary}
                                    </button>
                                </div>
                            ) : null}
                            {chapter.id === "themes" && env.narrow ? (
                                <div className="flex flex-col gap-2">
                                    <ThemeSwatches size={24} />
                                    <span className="text-[13px] text-[var(--theme-soft)]">{themeName}</span>
                                </div>
                            ) : null}
                            {last ? (
                                <>
                                    <div className="flex flex-wrap items-center gap-x-4 gap-y-2">
                                        <Download />
                                        <span className="text-[13px] text-[var(--theme-soft)]">{brand.requirement}</span>
                                    </div>
                                    <footer className="max-w-[40ch] text-[12.5px] leading-[1.45] text-[var(--theme-soft)]">{brand.footer}</footer>
                                </>
                            ) : null}
                        </Imprint>
                    </div>
                </motion.aside>
            ) : null}

            {/* Every theme, as a chart of colors under the line. The name of the one in front closes the row. */}
            {plan?.chart ? (
                <motion.div className="pointer-events-none fixed z-30 flex items-center gap-6" style={{ left: plan.chart.x, top: plan.chart.y, maxWidth: plan.chart.width, opacity: free ? 0 : opacity, visibility: free ? "hidden" : visibility }}>
                    <ThemeSwatches size={plan.chart.size} className="pointer-events-auto" />
                    <span className={`${display} whitespace-nowrap text-[26px] font-semibold tracking-[-0.03em]`} style={{ color: "var(--theme-accent)" }}>
                        {themeName}
                    </span>
                </motion.div>
            ) : null}

            {plan?.block && chapter.block ? (
                <motion.div className="pointer-events-auto fixed z-30" style={{ ...place(plan.block), opacity: free ? 0 : opacity, visibility: free ? "hidden" : visibility }}>
                    <ChapterBlock id={chapter.block} />
                </motion.div>
            ) : null}
        </>
    );
}

// Around the sheets ------------------------------------------------------------------------------------

/** A thin strip at the head of every sheet. */
function Strip({ env }: { env: Env }) {
    const { jumpTo, active, free, setFree, page } = useTour();
    const inset = env.vw ? (env.narrow ? 14 : sheetOf(env).inset) : 14;
    const at = chapters.findIndex((chapter) => chapter.id === active.chapter);
    const section = brand.nav.reduce((found, item, index) => (chapters.findIndex((chapter) => chapter.id === item.chapter) <= at ? index : found), -1);
    const scaleX = useTransform(page, [0, 1], [0, 1]);
    return (
        <header className="fixed inset-x-0 top-0 z-40 flex items-center gap-7 text-[13px]" style={{ height: NAV, paddingLeft: inset, paddingRight: inset + (env.narrow ? 0 : GUTTER), background: "var(--theme-window)" }}>
            <button type="button" onClick={() => jumpTo("hero")} aria-label={`${brand.name}, back to the top`} className={`flex items-center gap-2 ${ring}`}>
                <AgentMark seed={brand.mark} size={22} />
                <span className={`${display} text-[15px] font-bold tracking-[-0.02em]`}>{brand.name}</span>
            </button>
            <nav aria-label="Chapters" className="hidden items-center gap-5 min-[820px]:flex">
                {brand.nav.map((item, index) => (
                    <button key={item.chapter} type="button" onClick={() => jumpTo(item.chapter)} aria-current={index === section ? "true" : undefined} className={`relative h-7 transition-colors duration-150 hover:text-[var(--theme-text)] ${ring} ${index === section ? "text-[var(--theme-text)]" : "text-[var(--theme-soft)]"}`}>
                        {item.label}
                        <span aria-hidden className="absolute inset-x-0 -bottom-[2px] h-[2px] origin-left transition-transform duration-200" style={{ background: "var(--theme-accent)", transform: index === section ? "scaleX(1)" : "scaleX(0)" }} />
                    </button>
                ))}
            </nav>
            <div className="ml-auto flex items-center gap-5">
                <span aria-label={`Chapter ${at + 1} of ${chapters.length}`} className="tabular-nums text-[12px] text-[var(--theme-soft)] min-[820px]:hidden">
                    {two(at + 1)} / {chapters.length}
                </span>
                <button type="button" onClick={() => setFree(!free)} aria-pressed={free} className={`hidden h-7 text-[var(--theme-text)] underline decoration-[color-mix(in_srgb,var(--theme-text)_30%,transparent)] underline-offset-4 transition-colors duration-150 hover:decoration-[var(--theme-accent)] min-[820px]:block ${ring}`}>
                    {free ? brand.giveBack : brand.takeControls}
                </button>
                <Download small />
            </div>
            {/* A phone has no column of numbers: one line under the strip says how far the page is. */}
            <motion.span aria-hidden className="absolute inset-x-0 bottom-0 h-[2px] origin-left min-[820px]:hidden" style={{ scaleX, background: "var(--theme-accent)" }} />
        </header>
    );
}

/** Sixteen small numbers down the right edge: where you are, and a way to any sheet. */
function Ticks() {
    const { jumpTo, active, free } = useTour();
    return (
        <nav aria-label="All chapters" className="fixed bottom-0 right-0 z-40 hidden flex-col justify-center min-[820px]:flex" style={{ top: NAV, width: GUTTER, background: "var(--theme-window)" }}>
            {chapters.map((chapter, index) => {
                const here = chapter.id === active.chapter;
                return (
                    <button key={chapter.id} type="button" onClick={() => jumpTo(chapter.id)} aria-label={`Chapter ${index + 1} of ${chapters.length}: ${chapter.nav}`} aria-current={here ? "step" : undefined} disabled={free} className={`poster-tick group relative flex h-[21px] w-full items-center justify-end gap-1.5 pr-3 text-[10.5px] tabular-nums transition-[color,opacity] duration-300 disabled:opacity-0 ${ring} ${here ? "font-semibold text-[var(--theme-text)]" : "text-[var(--theme-soft)] hover:text-[var(--theme-text)]"}`}>
                        <span aria-hidden className="h-[2px] transition-[width] duration-200" style={{ width: here ? 8 : 0, background: "var(--theme-accent)" }} />
                        {two(index + 1)}
                        <span aria-hidden className="poster-tick-name pointer-events-none absolute right-full top-1/2 mr-0.5 -translate-y-1/2 translate-x-1 whitespace-nowrap px-2 py-1 text-[12px] font-medium opacity-0 transition-[opacity,transform] duration-150" style={{ background: "var(--theme-accent)", color: "var(--theme-window)", borderRadius: "min(var(--theme-button-radius), 6px)" }}>
                            {chapter.nav}
                        </span>
                    </button>
                );
            })}
        </nav>
    );
}

/** What the tour is doing now: a tab on the foot of the photograph, as under a picture in print. */
function Caption() {
    const { active, free, shown, t } = useTour();
    const reduce = useReducedMotion();
    const chapter = chapters.find((item) => item.id === active.chapter);
    const note = free ? undefined : chapter?.beats[active.beat]?.note;
    // On the way to the next sheet the photograph shows something else already: the caption lets go.
    const pinned = (chapter?.screens ?? 2) - 1;
    const there = useTransform(t(active.chapter), (value) => 1 - smooth((value - pinned - 0.04) / 0.16));
    const x = useTransform(shown, (rect) => Math.round(rect.x + 16));
    const y = useTransform(shown, (rect) => Math.round(rect.y + rect.h - 15));
    const maxWidth = useTransform(shown, (rect) => Math.max(120, rect.w - 32));
    const large = useTransform(shown, (rect) => clamp((Math.min(rect.w, rect.h) - 170) / 60));
    const opacity = useTransform([large, there] as MotionValue<number>[], ([a, b]: number[]) => Math.min(a, b));
    return (
        <motion.div aria-live="polite" className="pointer-events-none fixed left-0 top-0 z-30" style={{ x, y, maxWidth, opacity }}>
            <AnimatePresence mode="wait" initial={false}>
                {note ? (
                    <motion.p
                        key={`${active.chapter}-${active.beat}`}
                        initial={reduce ? { opacity: 0 } : { opacity: 0, y: 6 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={reduce ? { opacity: 0 } : { opacity: 0, y: -4 }}
                        transition={{ duration: 0.16 }}
                        className="flex h-[30px] items-center px-3 text-[13px] font-semibold"
                        style={{ background: "var(--theme-accent)", color: "var(--theme-window)", borderRadius: "min(var(--theme-button-radius), 8px)", boxShadow: "0 10px 24px -10px color-mix(in srgb, var(--theme-window) 70%, black)" }}
                    >
                        <span className="truncate">{note}</span>
                    </motion.p>
                ) : null}
            </AnimatePresence>
        </motion.div>
    );
}

/** The visitor drives the app: one line under it, and the way back. */
function Controls() {
    const { free, setFree } = useTour();
    const reduce = useReducedMotion();
    return (
        <div className="pointer-events-none fixed inset-x-0 bottom-5 z-40 flex justify-center px-4">
            <AnimatePresence>
                {free ? (
                    <motion.div initial={reduce ? { opacity: 0 } : { opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.18 }} className="pointer-events-auto flex min-h-11 items-center gap-4 py-1.5 pl-4 pr-1.5 text-[13.5px]" style={{ background: "var(--theme-raised)", boxShadow: "inset 0 0 0 1px var(--theme-line), 0 18px 40px -18px black", borderRadius: "var(--theme-button-radius)" }}>
                        <span>{brand.freeHint}</span>
                        <button type="button" onClick={() => setFree(false)} className={`h-8 px-3.5 text-[13px] font-semibold ${ring}`} style={{ background: "var(--theme-accent)", color: "var(--theme-window)", borderRadius: "var(--theme-button-radius)" }}>
                            {brand.giveBack}
                        </button>
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

export default function Poster() {
    useTourLayout(layout);
    const root = useRef<HTMLDivElement>(null);
    const env = useEnv(root);
    // A sheet composed for another size of screen must not frame the app after a resize.
    useEffect(() => () => plans.clear(), []);
    return (
        <div ref={root} className="relative font-[family-name:var(--theme-font-body)]" style={{ background: "var(--theme-window)", color: "var(--theme-text)" }}>
            <style>{css}</style>
            <Strip env={env} />
            <Ticks />
            <main>
                {chapters.map((chapter) => (
                    <ChapterSection key={chapter.id} chapter={chapter} />
                ))}
            </main>
            {chapters.map((chapter, index) => (
                <Sheet key={chapter.id} chapter={chapter} index={index} env={env} />
            ))}
            <Caption />
            <Controls />
        </div>
    );
}
