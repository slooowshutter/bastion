"use client";

// Editorial: a magazine spread about a piece of software, set the way a print designer would set it.
//
// The page is a sheet with margins. A column of words stands beside a tall window on the app, and the window trades sides
// when the subject changes (at the chapters the masthead names), so a new subject feels like a page that turns.
// The cover and the last page show the app whole, under one line of type as wide as the sheet.
// Type does the work: every headline is fitted to its measure in whatever face the theme brings (a hidden proof sheet is
// measured for that), the lede is set at a real measure, and the agent's pixel mark is the drop cap of every lede.

import { AnimatePresence, animate, motion, useMotionValue, useMotionValueEvent, useReducedMotion, useTransform, type MotionValue } from "framer-motion";
import { createContext, memo, useCallback, useContext, useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties } from "react";
import { ChapterBlock } from "../blocks";
import { brand, chapters } from "../content";
import { AgentMark, ThemeSwatches, useThemeName } from "../parts";
import type { Shot } from "../shot";
import { APP, ChapterSection, ChapterTitle, useTour, useTourLayout, type Chapter, type Rect, type TourLayout } from "../tour";

const ratio = APP.h / APP.w;
const clamp = (value: number, low = 0, high = 1) => Math.min(high, Math.max(low, value));
const ease = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);
const two = (n: number) => String(n).padStart(2, "0");
const hide = (value: number) => (value < 0.01 ? "hidden" : "visible");
const last = chapters.length - 1;

// The sheet ---------------------------------------------------------------------------------------

/** Where the window on the app sits. "center": the cover and the last page, where the app is whole and wide. */
type Side = "left" | "right" | "center";

/** The window changes side where the subject does: at the chapters the masthead names. */
const sides: Record<string, Side> = (() => {
    const turns = new Set(brand.nav.map((item) => item.chapter));
    const found: Record<string, Side> = {};
    let side: Side = "left";
    chapters.forEach((chapter, index) => {
        if (index === 0 || index === last) return void (found[chapter.id] = "center");
        if (turns.has(chapter.id)) side = side === "right" ? "left" : "right";
        found[chapter.id] = side;
    });
    return found;
})();

const sections = brand.nav.map((item) => ({ ...item, index: chapters.findIndex((chapter) => chapter.id === item.chapter) }));

/** The measures of the sheet at one size of the screen. The camera and the type both read them, so they agree. */
type Sheet = {
    vw: number;
    vh: number;
    narrow: boolean;
    /** 1 on a 1512 by 945 laptop. Type and space scale with it, so a short screen still holds a whole column. */
    unit: number;
    /** The masthead's height. */
    bar: number;
    margin: number;
    /** The width of the column of words. */
    column: number;
    gutter: number;
    /** Where the column and the window start, under the masthead. */
    top: number;
    /** The foot of the sheet: the caption under the window, the folio under the words. */
    band: number;
};

function sheetOf(vw: number, vh: number): Sheet {
    if (vw < 820) return { vw, vh, narrow: true, unit: 1, bar: 48, margin: 16, column: vw - 32, gutter: 0, top: 58, band: 46 };
    return {
        vw,
        vh,
        narrow: false,
        unit: clamp(Math.min(vw, vh * 1.6) / 1512, 0.7, 1.2),
        bar: 56,
        margin: Math.round(clamp(vw * 0.032, 24, 56)),
        column: Math.round(clamp(vw * 0.29, 320, 500)),
        gutter: Math.round(clamp(vw * 0.03, 28, 56)),
        top: 80,
        band: 58,
    };
}

/** The tall opening the app shows through, beside the column of words. */
function openingOf(sheet: Sheet, side: Side): Rect {
    const { vw, vh, margin, column, gutter, top, band } = sheet;
    return { x: side === "left" ? margin : margin + column + gutter, y: top, w: vw - margin * 2 - column - gutter, h: vh - top - band };
}

/** What the page measures of itself and the camera must know. `frame` reads nothing else from outside. */
const live = {
    /** The corner of the opening, from the theme's own panel corner. */
    radius: 14,
    /** Where the words of a chapter end, from the top of the screen: the app starts under them on the cover, the last page and a phone. */
    foot: {} as Record<string, number>,
    /** The groups of tabs of the app as they stand in its first arrangement, in the app's own pixels: a crop ends on their edges. */
    panels: [] as Rect[],
};

/** A camera said outright: the app at this zoom with its top left corner at (tx, ty) on screen, seen through `clip`. */
const place = (part: Rect, scale: number, tx: number, ty: number, clip: Rect, radius: number) => ({ rect: { x: tx + scale * part.x, y: ty + scale * part.y, w: 1, h: 1 }, scale, anchor: [0, 0] as [number, number], clip, radius });

/**
 * When a beat frames the whole window, the opening is narrower than it: which part shows, for each beat. 0 is its left, 1 its right.
 * A number over 1 is the left edge of the crop itself, in the app's pixels: where the content of a page starts.
 */
const pan: Record<string, number[]> = {
    review: [1, 1, 1, 1, 1],
    machines: [1, 1, 0.5],
    palette: [0.5, 0.5, 0.5],
    data: [0.5, 0],
    dashboard: [188, 188, 188, 188],
    fleet: [188, 188, 188, 188],
    themes: [0.5, 0.5],
};

/** The beats where one tab has grown to the whole window: the groups of tabs are gone, and a crop has no edge of theirs to end on. */
const grown: Record<string, boolean[]> = Object.fromEntries(
    chapters.map((chapter) => [
        chapter.id,
        chapter.beats.map((_, index) => {
            const state: Shot = Object.assign({}, ...chapter.beats.slice(0, index + 1).map((beat) => beat.shot ?? {}));
            return state.maximize !== undefined;
        }),
    ]),
);

/**
 * Beats that frame nothing in the script but act inside one group of tabs (the pointer picks a file of the diff, the next terminal).
 * Through a narrow opening that group would be half out of the picture, so the camera stays on it. `low`: the group at the foot of the window's right side.
 */
const stays: Record<string, { beats: number[]; low: boolean; pad: number }> = {
    review: { beats: [2, 3, 4], low: false, pad: 20 },
    machines: { beats: [1], low: true, pad: 24 },
};

const layout: TourLayout = {
    shadow: "0 34px 80px -36px rgba(0,0,0,0.75)",
    edge: "0 0 0 1px var(--theme-line)",
    spotlight: 0.5,
    frame: ({ chapter, beat, beatIndex, part, focused, vw, vh, narrow }) => {
        const sheet = sheetOf(vw, vh);
        const { margin, band, bar } = sheet;
        const radius = live.radius;
        const wide = vw - margin * 2;
        const side = sides[chapter.id];
        const at = pan[chapter.id]?.[beatIndex] ?? 0;

        // What the beat shows: the part the script names, or the group of tabs the camera stays on.
        const stay = !focused && stays[chapter.id]?.beats.includes(beatIndex) ? stays[chapter.id] : null;
        const kept = stay ? live.panels.find((item) => item.x + item.w > APP.w - 40 && (stay.low ? item.y > 200 && item.y + item.h > APP.h - 40 : item.y < 120)) : undefined;
        const air = kept && stay ? stay.pad : (beat.pad ?? 16);
        const subject = kept ? { x: Math.max(0, kept.x - air), y: Math.max(0, kept.y - air), w: Math.min(APP.w, kept.x + kept.w + air) - Math.max(0, kept.x - air), h: Math.min(APP.h, kept.y + kept.h + air) - Math.max(0, kept.y - air) } : part;
        const framed = focused || !!kept;

        if (narrow) {
            // A phone: the words on top, the opening under them down to the foot.
            const top = clamp((live.foot[chapter.id] ?? vh * 0.46) + 14, vh * 0.3, vh - band - 170);
            const open = { x: margin, y: top, w: wide, h: vh - top - band };
            if (chapter.id === "hero") {
                if (beatIndex > 0) {
                    const rect = { x: margin, y: bar + 12, w: wide, h: vh - bar - 24 };
                    return { rect, scale: rect.h / APP.h, anchor: [0.3, 0], cover: true, clip: "rect", radius };
                }
                return { rect: { ...open, h: vh - top + radius }, scale: 0.72, anchor: [0.3, 0], cover: true, clip: "rect", radius };
            }
            // On a phone the app is a detail, never the whole window: its text must still read.
            if (!framed) {
                const scale = Math.max(0.72, open.h / APP.h);
                const least = open.x + open.w - scale * APP.w;
                return place(part, scale, clamp(at > 1 ? open.x - scale * at : open.x + (open.w - scale * APP.w) * (side === "center" ? 0.3 : at), least, open.x), open.y, open, radius);
            }
            const scale = clamp(Math.min(open.w / subject.w, Math.max(open.h / subject.h, 0.9)), 0.8, 1.15);
            const broad = subject.w * scale > open.w;
            const tall = subject.h * scale > open.h;
            // A part wider than the phone shows its left end, where its text starts, without the air kept around it.
            const tx = clamp(broad ? open.x + 12 - scale * (subject.x + air) : open.x + open.w / 2 - scale * (subject.x + subject.w / 2), open.x + open.w - scale * APP.w, open.x);
            const ty = clamp(tall ? open.y - scale * subject.y : open.y + open.h / 2 - scale * (subject.y + subject.h / 2), open.y + open.h - scale * APP.h, open.y);
            return place(part, scale, tx, ty, open, radius);
        }

        if (chapter.id === "hero") {
            if (beatIndex === 0) {
                // The cover: the window whole, as wide as the sheet, rising from the bottom edge under the deck.
                const top = clamp((live.foot.hero ?? vh * 0.5) + Math.round(30 * sheet.unit), vh * 0.3, vh - 200);
                return { rect: { x: margin, y: top, w: wide, h: wide * ratio }, radius };
            }
            // Then alone on the sheet, as large as the screen lets it be.
            const h = vh - bar - 32;
            const w = Math.min(wide, h / ratio);
            return { rect: { x: (vw - w) / 2, y: bar + 16 + (h - w * ratio) / 2, w, h: w * ratio }, radius };
        }
        if (chapter.id === "finale") {
            // The last page: the cover again, closed at the foot so the colophon has its line.
            const top = clamp((live.foot.finale ?? vh * 0.5) + Math.round(30 * sheet.unit), vh * 0.3, vh - band - 160);
            return { rect: { x: margin, y: top, w: wide, h: vh - top - band }, scale: wide / APP.w, anchor: [0.5, 0], cover: true, clip: "rect", radius };
        }

        const open = openingOf(sheet, side);
        // The opening is always full: the window covers it, so its text is near its own size and no band shows.
        const full = Math.max(open.h / APP.h, open.w / APP.w);
        const least = open.x + open.w - full * APP.w;
        if (!framed) {
            // The whole window, of which the opening shows a part. Its left edge falls on the edge of a group of tabs when one is near:
            // the crop of a good picture ends on an edge, not through a column of numbers.
            let tx = clamp(at > 1 ? open.x - full * at : open.x + (open.w - full * APP.w) * at, least, open.x);
            const left = (open.x - tx) / full;
            let near = grown[chapter.id]?.[beatIndex] ? 0 : 110 / full;
            for (const item of live.panels) {
                // The first group starts a few pixels inside the window: that edge is the window's own, and stays.
                if (item.x < 24) continue;
                const edge = clamp(open.x - full * item.x, least, open.x);
                const away = Math.abs((open.x - edge) / full - left);
                if (away > 0.5 && away < near) {
                    near = away;
                    tx = edge;
                }
            }
            return place(part, full, tx, open.y, open, radius);
        }
        // A part. When it lives inside a group of tabs that can fill the width of the opening at a size that reads,
        // the opening shows that group from edge to edge and nothing of its neighbors. A small group may grow more, while it still fits whole.
        const ceiling = Math.max(full, 1.45);
        const inner = { x: subject.x + air, y: subject.y + air, w: Math.max(1, subject.w - air * 2), h: Math.max(1, subject.h - air * 2) };
        const panel = kept ?? live.panels.find((item) => inner.x >= item.x - 4 && inner.x + inner.w <= item.x + item.w + 4 && inner.y >= item.y - 4 && inner.y + inner.h <= item.y + item.h + 4);
        const fill = panel ? open.w / panel.w : 0;
        const snap = panel && fill >= Math.max(1, full) && (fill <= ceiling || (fill <= 2.1 && subject.h * fill <= open.h)) ? panel : null;
        // Otherwise as large as it fits. A tall one (a list, a diff) hangs from the top and may run off the foot.
        const scale = snap ? fill : clamp(Math.min(open.w / subject.w, Math.max(open.h / subject.h, 1.2)), full, ceiling);
        const tx = clamp(snap ? open.x - scale * snap.x : open.x + open.w / 2 - scale * (subject.x + subject.w / 2), open.x + open.w - scale * APP.w, open.x);
        // What hangs from the top of the opening when the part is tall: its group of tabs, or the title bar when it reaches it.
        const tall = subject.h * scale > open.h;
        const head = snap ? snap.y : subject.y < 30 ? 0 : subject.y;
        const ty = clamp(tall ? open.y - scale * head : open.y + open.h / 2 - scale * (subject.y + subject.h / 2), open.y + open.h - scale * APP.h, open.y);
        return place(part, scale, tx, ty, open, radius);
    },
    free: ({ vw, vh, narrow }) => {
        const sheet = sheetOf(vw, vh);
        if (narrow) {
            const w = vw * 2.2;
            return { rect: { x: sheet.margin, y: sheet.bar + 12, w, h: w * ratio }, anchor: [0, 0], radius: live.radius };
        }
        const h = vh - sheet.top - sheet.band;
        const w = Math.min(vw - sheet.margin * 2, h / ratio);
        return { rect: { x: (vw - w) / 2, y: sheet.top + (h - w * ratio) / 2, w, h: w * ratio }, radius: live.radius };
    },
};

// The type ----------------------------------------------------------------------------------------

/** What the proof sheet says of the face in front. */
type Type = {
    /** The mean advance of a letter of the display face, in em: near 0.42 for a narrow serif, 0.6 for a monospaced face. */
    k: number;
    /** The width in em of each line of each headline ("<chapter>:<line>"), and of the headline on one line ("<chapter>:all"). */
    widths: Record<string, number>;
};

type Desk = {
    sheet: Sheet;
    type: Type;
    /** 0 while the tour runs, 1 when the visitor has the controls: the columns fold away. */
    fold: MotionValue<number>;
    reduce: boolean;
    /** A headline tells the proof sheet how wide its hole is, in em. */
    setSlot: (id: string, em: number) => void;
};

const DeskContext = createContext<Desk | null>(null);

function useDesk(): Desk {
    const desk = useContext(DeskContext);
    if (!desk) throw new Error("useDesk must be used inside Editorial");
    return desk;
}

const PROOF = 100;
const SAMPLE = "the quick brown fox jumps over a lazy dog";
const proofs = chapters.flatMap((chapter) => {
    const rows = chapter.title.split("\n");
    return [...rows.map((text, row) => ({ key: `${chapter.id}:${row}`, id: chapter.id, text })), { key: `${chapter.id}:all`, id: chapter.id, text: rows.join(" ") }];
});

/**
 * The proof sheet: every headline set once at 100 px, out of sight, in the theme's face. Its widths size the real ones,
 * so a headline fills its measure in a narrow serif as in a monospaced face. It is read again when a font loads or the theme changes.
 */
function ProofSheet({ slots, onSet }: { slots: Record<string, number>; onSet: (type: Type) => void }) {
    const box = useRef<HTMLDivElement>(null);
    useLayoutEffect(() => {
        const element = box.current;
        if (!element) return;
        const read = () => {
            const widths: Record<string, number> = {};
            let k = 0.5;
            for (const span of element.querySelectorAll<HTMLElement>("[data-proof]")) {
                const em = span.getBoundingClientRect().width / PROOF;
                if (span.dataset.proof === "k") k = em / SAMPLE.length;
                else widths[span.dataset.proof ?? ""] = em;
            }
            if (k > 0.2) onSet({ k, widths });
        };
        const observer = new ResizeObserver(read);
        observer.observe(element);
        return () => observer.disconnect();
    }, [onSet]);
    return (
        <div ref={box} aria-hidden className="ed-display pointer-events-none invisible fixed left-0 top-0 -z-10 w-max whitespace-nowrap" style={{ fontSize: PROOF }}>
            <span data-proof="k" className="inline-block" style={{ fontWeight: 400, letterSpacing: 0 }}>
                {SAMPLE}
            </span>
            {proofs.map(({ key, id, text }) => (
                <span key={key} data-proof={key} className="inline-block">
                    {text.split("{word}").map((part, index) => (
                        <span key={index}>
                            {index > 0 ? <span className="inline-block" style={{ width: `${slots[id] ?? 1.8}em` }} /> : null}
                            {part}
                        </span>
                    ))}
                </span>
            ))}
        </div>
    );
}

const sameType = (a: Type, b: Type) => {
    if (Math.abs(a.k - b.k) > 0.002) return false;
    const keys = Object.keys(b.widths);
    return keys.length === Object.keys(a.widths).length && keys.every((key) => Math.abs((a.widths[key] ?? 0) - b.widths[key]) < 0.01);
};

/** The widest line of a chapter's headline, in em. 0 until the proof sheet is read. */
const widestOf = (type: Type, chapter: Chapter) => Math.max(0, ...chapter.title.split("\n").map((_, row) => type.widths[`${chapter.id}:${row}`] ?? 0));

// What the page reads of the screen, the theme and the scroll -------------------------------------------------

function useSheet(): Sheet {
    const { scroller } = useTour();
    const [size, setSize] = useState(() => (typeof window === "undefined" ? { vw: 1512, vh: 945 } : { vw: window.innerWidth, vh: window.innerHeight }));
    useLayoutEffect(() => {
        const box = scroller.current;
        if (!box) return;
        const read = () => setSize((was) => (was.vw === box.clientWidth && was.vh === box.clientHeight ? was : { vw: box.clientWidth, vh: box.clientHeight }));
        const observer = new ResizeObserver(read);
        observer.observe(box);
        read();
        return () => observer.disconnect();
    }, [scroller]);
    return useMemo(() => sheetOf(size.vw, size.vh), [size]);
}

/**
 * Keeps what the camera reads of the page: the corner of the theme's panels (square in Terminal, soft in Clay), where the app's
 * groups of tabs stand, and where the words end. Each is read when it changes, and again now and then, so nothing stays stale.
 */
function useLive() {
    const { ready, scroller } = useTour();
    useEffect(() => {
        const root = document.documentElement;
        const corner = () => {
            const radius = parseFloat(getComputedStyle(root).getPropertyValue("--theme-panel-radius"));
            live.radius = Number.isFinite(radius) ? clamp(radius * 1.2 + 2, 4, 22) : 14;
        };
        const feet = () => {
            for (const element of document.querySelectorAll<HTMLElement>("[data-ed-foot]")) live.foot[element.dataset.edFoot ?? ""] = element.offsetTop + element.offsetHeight;
        };
        // Only the first arrangement of the app counts: with one tab grown to the whole window there is one group left.
        const panels = () => {
            if (!ready) return;
            try {
                const doc = scroller.current?.parentElement?.querySelector("iframe")?.contentDocument;
                if (!doc) return;
                const found: Rect[] = [];
                for (const element of doc.querySelectorAll<HTMLElement>(".dv-groupview")) {
                    const box = element.getBoundingClientRect();
                    if (box.width > 60 && box.height > 60) found.push({ x: box.left, y: box.top, w: box.width, h: box.height });
                }
                if (found.length >= 3) live.panels = found;
            } catch {
                // The frame is still loading.
            }
        };
        const read = () => {
            corner();
            feet();
            panels();
        };
        read();
        const themed = new MutationObserver(corner);
        themed.observe(root, { attributes: true, attributeFilter: ["style", "data-pitwall-theme"] });
        const again = setInterval(read, 600);
        return () => {
            themed.disconnect();
            clearInterval(again);
        };
    }, [ready, scroller]);
}

/** The chapter whose words are in front: a little before its top reaches the top of the screen, when its words have come in. */
function useFront(): number {
    const { page, t } = useTour();
    const [front, setFront] = useState(0);
    useMotionValueEvent(page, "change", () => {
        let index = 0;
        for (let i = 1; i < chapters.length; i++) if (t(chapters[i].id).get() >= -0.28) index = i;
        setFront((was) => (was === index ? was : index));
    });
    return front;
}

/** Tells the camera where a fixed layer of words ends, from the top of the screen, as soon as its height changes. */
function useFoot(id: string) {
    const watching = useRef<ResizeObserver | null>(null);
    return useCallback(
        (element: HTMLElement | null) => {
            watching.current?.disconnect();
            watching.current = null;
            if (!element) return;
            const read = () => {
                live.foot[id] = element.offsetTop + element.offsetHeight;
            };
            watching.current = new ResizeObserver(read);
            watching.current.observe(element);
            read();
        },
        [id],
    );
}

// Small pieces ------------------------------------------------------------------------------------

const focus = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--theme-accent)]";
const solid = `inline-flex items-center justify-center whitespace-nowrap font-medium transition-[filter,transform] duration-150 hover:brightness-110 active:scale-[0.98] ${focus}`;
const quiet = `inline-flex items-center justify-center whitespace-nowrap font-medium transition-colors duration-150 hover:bg-[var(--theme-press)] active:scale-[0.98] ${focus}`;
const ink: CSSProperties = { background: "var(--theme-text)", color: "var(--theme-window)", borderRadius: "var(--theme-button-radius)" };
const outline: CSSProperties = { boxShadow: "inset 0 0 0 1px color-mix(in srgb, var(--theme-text) 24%, transparent)", borderRadius: "var(--theme-button-radius)" };

/** The one action of the page. In the masthead and on the cover it leads to the last page. */
function Download({ large = false }: { large?: boolean }) {
    const { jumpTo } = useTour();
    return (
        <a
            href="#finale"
            onClick={(event) => {
                event.preventDefault();
                jumpTo("finale");
            }}
            className={`${solid} ${large ? "h-11 px-5 text-[15px]" : "h-8 px-3.5 text-[13px]"}`}
            style={ink}
        >
            {brand.primary}
        </a>
    );
}

/** A chapter's number, set large as a figure. */
function Figure({ n, size }: { n: number; size: number }) {
    return (
        <p className="ed-figure" style={{ fontSize: size }}>
            <span aria-hidden>{two(n)}</span>
            <span className="sr-only">
                Chapter {n} of {chapters.length}
            </span>
        </p>
    );
}

/** The body of a chapter, set as a lede. Its drop cap is an agent's pixel mark, which twinkles while the chapter is in front. */
function Lede({ text, seed, size, working }: { text: string; seed: string; size: number; working: boolean }) {
    const leading = 1.42;
    return (
        <p className="ed-lede" style={{ fontSize: size, lineHeight: leading }}>
            <span aria-hidden className="float-left" style={{ marginRight: size * 0.6, marginTop: size * 0.2, lineHeight: 0 }}>
                <AgentMark seed={seed} size={Math.round(size * (leading * 2 - 0.36))} working={working} />
            </span>
            {text}
        </p>
    );
}

/** The short facts of a chapter, as a ruled list. */
function Points({ items, unit, open = false }: { items: string[]; unit: number; open?: boolean }) {
    return (
        <ul className="text-[14px] leading-5 text-[var(--theme-soft)]" style={{ borderBottom: "1px solid var(--ed-rule)" }}>
            {items.map((item, index) => (
                <li key={item} style={{ paddingBlock: Math.round(11 * unit), paddingTop: open && index === 0 ? 0 : undefined, borderTop: open && index === 0 ? undefined : "1px solid var(--ed-rule)", textWrap: "pretty" }}>
                    {item}
                </li>
            ))}
        </ul>
    );
}

// The masthead ------------------------------------------------------------------------------------

function Masthead({ front, onMenu }: { front: number; onMenu: () => void }) {
    const { sheet, reduce } = useDesk();
    const { jumpTo, free, setFree } = useTour();
    const section = front === last ? -1 : sections.reduce((found, item, index) => (item.index <= front ? index : found), -1);
    return (
        <header className="fixed inset-x-0 top-0 z-40" style={{ height: sheet.bar, background: "var(--theme-window)" }}>
            <div className="relative flex h-full items-center" style={{ marginInline: sheet.margin }}>
                <button type="button" onClick={() => jumpTo("hero")} className={`flex items-center gap-2.5 rounded-md ${focus}`} aria-label={`${brand.name}, back to the cover`}>
                    <AgentMark seed={brand.mark} size={sheet.narrow ? 24 : 26} />
                    <span className="ed-display text-[18px]">{brand.name}</span>
                </button>
                {/* The sections start on the line where the window starts: the masthead is set on the sheet's own grid. */}
                <nav className="absolute inset-y-0 hidden items-stretch gap-7 lg:flex" style={{ left: sheet.column + sheet.gutter }} aria-label="Sections">
                    {sections.map((item, index) => (
                        <button
                            key={item.chapter}
                            type="button"
                            onClick={() => jumpTo(item.chapter)}
                            aria-current={index === section ? "true" : undefined}
                            className={`relative flex items-center text-[13.5px] transition-colors duration-150 hover:text-[var(--theme-text)] ${index === section ? "text-[var(--theme-text)]" : "text-[var(--theme-soft)]"} ${focus}`}
                        >
                            {item.label}
                            {index === section ? <motion.span layoutId="ed-section" aria-hidden className="absolute inset-x-0 bottom-0 h-[2px]" style={{ background: "var(--theme-accent)" }} transition={{ duration: reduce ? 0 : 0.22, ease: [0.3, 0, 0.1, 1] }} /> : null}
                        </button>
                    ))}
                </nav>
                <div className="ml-auto flex items-center gap-1.5">
                    <span className="hidden md:block">
                        <button type="button" onClick={() => setFree(!free)} aria-pressed={free} className={`${quiet} h-8 px-3 text-[13px] text-[var(--theme-text)]`} style={{ borderRadius: "var(--theme-button-radius)" }}>
                            {free ? brand.giveBack : brand.takeControls}
                        </button>
                    </span>
                    <span className="hidden md:block">
                        <Download />
                    </span>
                    <span className="lg:hidden">
                        <button type="button" onClick={onMenu} className={`${quiet} h-8 px-3 text-[13px] text-[var(--theme-text)]`} style={{ borderRadius: "var(--theme-button-radius)", marginRight: -12 }}>
                            Contents
                        </button>
                    </span>
                </div>
                <span aria-hidden className="ed-rule absolute inset-x-0 bottom-0" />
            </div>
        </header>
    );
}

/** The contents page, for a screen too narrow for the sections: every chapter with its number. */
function Contents({ front, onClose }: { front: number; onClose: () => void }) {
    const { sheet, reduce } = useDesk();
    const { jumpTo } = useTour();
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") onClose();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [onClose]);
    return (
        <motion.div
            role="dialog"
            aria-modal="true"
            aria-label="Contents"
            initial={{ opacity: 0, y: reduce ? 0 : 10 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0 }}
            transition={{ duration: 0.18 }}
            className="fixed inset-0 z-50 flex flex-col overflow-y-auto"
            style={{ background: "var(--theme-window)", paddingInline: sheet.margin }}
        >
            <div className="flex flex-none items-center justify-between" style={{ height: sheet.bar, borderBottom: "1px solid var(--ed-rule)" }}>
                <span className="ed-display text-[18px]">Contents</span>
                <button type="button" autoFocus onClick={onClose} className={`${quiet} h-8 px-3 text-[13px]`} style={{ borderRadius: "var(--theme-button-radius)" }}>
                    Close
                </button>
            </div>
            <ol className="py-2">
                {chapters.map((chapter, index) => (
                    <li key={chapter.id} style={{ borderBottom: "1px solid var(--ed-rule)" }}>
                        <button
                            type="button"
                            onClick={() => {
                                jumpTo(chapter.id);
                                onClose();
                            }}
                            aria-current={index === front ? "true" : undefined}
                            className={`flex w-full items-baseline gap-4 py-2.5 text-left ${focus}`}
                        >
                            <span className="ed-figure w-9 text-[22px]" style={{ color: index === front ? "var(--theme-accent)" : "var(--theme-soft)", lineHeight: 1 }}>
                                {two(index + 1)}
                            </span>
                            <span className="ed-display text-[19px]">{chapter.nav}</span>
                        </button>
                    </li>
                ))}
            </ol>
        </motion.div>
    );
}

// The cover and the last page ---------------------------------------------------------------------------

/** The cover: one line of type across the sheet, a rule, a deck in columns, and the app whole and wide under it. */
const Cover = memo(function Cover({ chapter, inFront }: { chapter: Chapter; inFront: boolean }) {
    const { sheet, type, fold } = useDesk();
    const { p, jumpTo } = useTour();
    const { narrow, margin, unit } = sheet;
    const wide = sheet.vw - margin * 2;
    const progress = p(chapter.id);
    // The cover stays still, as print does: the window rises over it, and the words go as it covers them.
    const away = useTransform(progress, [0.26, 0.5], [1, 0]);
    const opacity = useTransform([away, fold], ([a, f]: number[]) => a * (1 - f));
    const visibility = useTransform(opacity, hide);
    const foot = useFoot(chapter.id);
    const line = type.widths[`${chapter.id}:all`] ?? 0;
    const widest = widestOf(type, chapter);
    const size = narrow ? (widest ? Math.min((wide / widest) * 0.97, 80) : 58) : line ? Math.min((wide / line) * 0.985, sheet.vh * 0.2) : 112 * unit;
    const lede = narrow ? clamp(wide / (40 * type.k), 15.5, 18) : clamp((wide * 0.37) / (44 * type.k), 17, 26);
    const second = (
        <button type="button" onClick={() => jumpTo(chapters[1].id)} className={`${quiet} h-11 px-5 text-[15px] text-[var(--theme-text)]`} style={outline}>
            {brand.secondary}
        </button>
    );
    return (
        <motion.div ref={foot} data-ed-foot={chapter.id} className="pointer-events-none fixed z-10" style={{ left: margin, width: wide, top: sheet.bar, paddingTop: narrow ? 26 : Math.round(34 * unit), opacity, visibility }}>
            <h1 className="ed-display whitespace-nowrap" style={{ fontSize: size, lineHeight: narrow ? 0.98 : 1, marginLeft: "-0.035em" }}>
                <ChapterTitle chapter={chapter} lines={narrow} />
            </h1>
            {narrow ? (
                <>
                    <div className="mt-5">
                        <Lede text={chapter.body} seed={brand.mark} size={lede} working={inFront} />
                    </div>
                    <div className="pointer-events-auto mt-5 flex flex-wrap gap-2.5">
                        <Download large />
                        {second}
                    </div>
                </>
            ) : (
                <>
                    <div className="ed-rule" style={{ marginTop: Math.round(20 * unit) }} />
                    <div className="grid items-start" style={{ gridTemplateColumns: "minmax(0, 1.15fr) minmax(0, 3.7fr) minmax(0, 2.8fr) auto", columnGap: sheet.gutter, paddingTop: Math.round(24 * unit) }}>
                        <Figure n={1} size={Math.round(88 * unit)} />
                        <Lede text={chapter.body} seed={brand.mark} size={lede} working={inFront} />
                        <Points items={chapter.points ?? []} unit={unit} open />
                        <div className="pointer-events-auto flex flex-col gap-2.5">
                            <Download large />
                            {second}
                        </div>
                    </div>
                </>
            )}
        </motion.div>
    );
});

/** The last page: the cover again. One line across the sheet, the download, and the app under it. */
const BackCover = memo(function BackCover({ chapter, index, inFront }: { chapter: Chapter; index: number; inFront: boolean }) {
    const { sheet, type, fold, reduce } = useDesk();
    const { t } = useTour();
    const { narrow, margin, unit } = sheet;
    const wide = sheet.vw - margin * 2;
    const time = t(chapter.id);
    const presence = useTransform(time, [-0.45, -0.1], [0, 1]);
    const opacity = useTransform([presence, fold], ([a, f]: number[]) => a * (1 - f));
    const y = useTransform(time, [-0.45, -0.1], [reduce ? 0 : 28, 0]);
    const visibility = useTransform(opacity, hide);
    const foot = useFoot(chapter.id);
    const line = type.widths[`${chapter.id}:all`] ?? 0;
    const widest = widestOf(type, chapter);
    const size = narrow ? (widest ? Math.min((wide / widest) * 0.97, 60) : 34) : line ? Math.min((wide / line) * 0.985, sheet.vh * 0.2) : 92 * unit;
    const lede = narrow ? clamp(wide / (40 * type.k), 15.5, 18) : clamp((wide * 0.37) / (44 * type.k), 17, 26);
    const action = (
        <div className="pointer-events-auto flex flex-col items-start gap-3">
            <a href="#finale" className={`${solid} h-11 px-5 text-[15px]`} style={ink}>
                {brand.primary}
            </a>
            <span className="text-[13px] text-[var(--theme-soft)]">{brand.requirement}</span>
        </div>
    );
    return (
        <motion.div ref={foot} data-ed-foot={chapter.id} className="pointer-events-none fixed z-10" style={{ left: margin, width: wide, top: sheet.bar, paddingTop: narrow ? 22 : Math.round(34 * unit), opacity, y, visibility }}>
            {narrow ? <Figure n={index + 1} size={40} /> : null}
            <h2 className={`ed-display whitespace-nowrap ${narrow ? "mt-3" : ""}`} style={{ fontSize: size, lineHeight: 1, marginLeft: "-0.035em" }}>
                <ChapterTitle chapter={chapter} lines={narrow} />
            </h2>
            {narrow ? (
                <>
                    <div className="mt-4">
                        <Lede text={chapter.body} seed={chapter.id} size={lede} working={inFront} />
                    </div>
                    <div className="mt-5">{action}</div>
                </>
            ) : (
                <>
                    <div className="ed-rule" style={{ marginTop: Math.round(20 * unit) }} />
                    <div className="grid items-start" style={{ gridTemplateColumns: "minmax(0, 1.15fr) minmax(0, 3.7fr) minmax(0, 2.8fr) auto", columnGap: sheet.gutter, paddingTop: Math.round(24 * unit) }}>
                        <Figure n={index + 1} size={Math.round(88 * unit)} />
                        <Lede text={chapter.body} seed={chapter.id} size={lede} working={inFront} />
                        <span />
                        {action}
                    </div>
                </>
            )}
        </motion.div>
    );
});

// A spread ----------------------------------------------------------------------------------------

/**
 * One chapter inside the magazine: its number, its headline and its lede at the head of the column, its facts at the foot,
 * on the line where the window on the app ends. With a word of the app in its headline, the headline starts as wide as the sheet,
 * the real piece of the app in its hole, then goes into the column as the camera pulls back into the window.
 */
const Spread = memo(function Spread({ chapter, index, inFront }: { chapter: Chapter; index: number; inFront: boolean }) {
    const { sheet, type, fold, reduce, setSlot } = useDesk();
    const { t, p } = useTour();
    const themeName = useThemeName();
    const { narrow, margin, column, unit } = sheet;
    const side = sides[chapter.id];
    const wordsRight = side === "left" && !narrow;
    const left = wordsRight ? sheet.vw - margin - column : margin;
    const outer = wordsRight ? 1 : -1;
    const turnIn = sides[chapters[index - 1].id] !== side && !narrow;
    const turnOut = sides[chapters[index + 1].id] !== side && !narrow;
    const pinned = chapter.screens - 1;
    const worded = chapter.beats[0]?.word === true;
    const time = t(chapter.id);
    const progress = p(chapter.id);

    // The words come in a little before the chapter, and leave before the window does.
    // Inside a subject they move up, as lines do. When the page turns, they leave by the outer edge and come in from the other.
    const presence = useTransform(time, [-0.45, -0.1, pinned + 0.15, pinned + 0.5], [0, 1, 1, 0]);
    const opacity = useTransform([presence, fold], ([a, f]: number[]) => a * (1 - f));
    const visibility = useTransform(opacity, hide);
    const x = useTransform([time, fold], ([now, f]: number[]) => {
        if (reduce) return 0;
        const entering = turnIn && !worded ? clamp((-0.1 - now) / 0.35) : 0;
        const leaving = turnOut ? clamp((now - pinned - 0.15) / 0.35) : 0;
        return outer * 44 * (entering + leaving + f);
    });
    const y = useTransform(time, (now) => {
        if (reduce) return 0;
        const entering = !turnIn && !worded ? clamp((-0.1 - now) / 0.35) : 0;
        const leaving = !turnOut ? clamp((now - pinned - 0.15) / 0.35) : 0;
        return 28 * (entering - leaving);
    });

    // The headline, fitted: its widest line fills the column. Too long for that at a size worth reading, it wraps.
    const rows = chapter.title.split("\n").length;
    const widest = widestOf(type, chapter);
    const low = narrow ? 27 : 34 * unit;
    // A narrow face looks small at the size of a wide one: it may be set larger.
    const high = (narrow ? 46 : 56 * unit) * clamp(Math.sqrt(0.5 / type.k), 0.92, 1.18);
    const fitted = widest ? (column / widest) * 0.97 : high;
    const wraps = !worded && fitted < low;
    const size = wraps ? low : Math.min(fitted, high);
    const leading = 1.03;
    const figure = narrow ? 40 : Math.round(92 * unit);
    const lede = narrow ? clamp(column / (46 * type.k), 14.5, 17) : clamp(column / (40 * type.k), 16, 26);

    // The same headline across the sheet, for the chapters that open on a word of the app.
    const seat = useRef<HTMLDivElement>(null);
    const head = useRef<HTMLHeadingElement>(null);
    const [seatTop, setSeatTop] = useState(0);
    const big = narrow || !widest ? size : Math.min(((sheet.vw - margin * 2) / widest) * 0.985, sheet.vh * 0.2);
    const areaTop = figure * 0.74 + Math.round(18 * unit) + 12;
    const areaHeight = sheet.vh - sheet.top - sheet.band - areaTop;
    // On a phone the headline cannot grow: it waits lower, alone in the middle of the screen, then goes up to its seat.
    const bigTop = narrow ? Math.max(seatTop, sheet.vh * 0.36 - sheet.top - (rows * size * leading) / 2) : areaTop + Math.max(0, areaHeight - rows * big * leading) * 0.4;
    const bigLeft = narrow ? 0 : margin - left;
    const second = chapter.beats[1]?.at ?? 0.4;
    const hold = second * (chapter.beats[0]?.hold ?? 0.32);
    const settle = useTransform(progress, (now) => (worded ? ease(clamp((now - hold) / (second * 0.94 - hold))) : 1));
    // The lede and the facts wait until the headline is nearly in its seat, so it never crosses them.
    const rest = useTransform(settle, [0.9, 1], [0, 1]);
    const headSize = useTransform(settle, (u) => big + (size - big) * u);
    const headLeft = useTransform(settle, (u) => bigLeft * (1 - u));
    const headTop = useTransform(settle, (u) => bigTop + (seatTop - bigTop) * u);

    useLayoutEffect(() => {
        const element = seat.current;
        const layer = element?.parentElement;
        if (!element || !layer) return;
        const read = () => setSeatTop(element.offsetTop);
        const observer = new ResizeObserver(read);
        observer.observe(layer);
        for (const child of layer.children) observer.observe(child);
        read();
        return () => observer.disconnect();
    }, [worded, narrow]);

    useEffect(() => {
        const slot = worded ? head.current?.querySelector<HTMLElement>("[data-word-slot]") : null;
        if (!slot) return;
        const read = () => {
            const box = slot.getBoundingClientRect();
            if (box.height > 0) setSlot(chapter.id, (0.86 * box.width) / box.height);
        };
        const observer = new ResizeObserver(read);
        observer.observe(slot);
        return () => observer.disconnect();
    }, [worded, chapter.id, setSlot]);

    // On a phone the opening starts where these words end.
    const foot = useFoot(chapter.id);
    const gap = Math.round((narrow ? 14 : 24) * unit);
    return (
        <motion.div
            ref={foot}
            data-ed-foot={chapter.id}
            className="pointer-events-none fixed z-10 flex flex-col"
            style={{ left, width: column, top: sheet.top, height: narrow ? undefined : sheet.vh - sheet.top - sheet.band, opacity, x, y, visibility }}
        >
            <Figure n={index + 1} size={figure} />
            {narrow ? null : <div className="ed-rule flex-none" style={{ marginTop: Math.round(18 * unit) }} />}
            <div className="flex-none" style={{ height: narrow ? 12 : Math.round(22 * unit) }} />
            {worded ? (
                <>
                    <motion.h2 ref={head} className="ed-display absolute whitespace-nowrap" style={{ left: headLeft, top: headTop, fontSize: headSize, lineHeight: leading }}>
                        <ChapterTitle chapter={chapter} />
                    </motion.h2>
                    <div ref={seat} aria-hidden className="flex-none" style={{ height: rows * size * leading }} />
                </>
            ) : (
                <h2 className="ed-display flex-none" style={{ fontSize: size, lineHeight: leading, whiteSpace: wraps ? "normal" : "nowrap", textWrap: "balance" }}>
                    <ChapterTitle chapter={chapter} />
                </h2>
            )}
            <motion.div className="flex-none" style={{ opacity: rest }}>
                <div style={{ marginTop: gap }}>
                    <Lede text={chapter.body} seed={chapter.id} size={lede} working={inFront} />
                </div>
                {chapter.id === "themes" ? (
                    <div className="pointer-events-auto" style={{ marginTop: gap }}>
                        <ThemeSwatches size={narrow ? 24 : 26} />
                        <p className="ed-display" aria-live="polite" style={{ fontSize: Math.round((narrow ? 22 : 28) * unit), lineHeight: 1.1, marginTop: Math.round(14 * unit) }}>
                            {themeName}
                        </p>
                    </div>
                ) : null}
            </motion.div>
            {narrow ? null : (
                <>
                    {/* The air between the words and the facts. On a tall, wide screen a chapter's live block stands in it. */}
                    <div className="min-h-4 flex-1 overflow-hidden">
                        <div className="ed-block pointer-events-auto max-w-[400px] pt-8">
                            <ChapterBlock id={chapter.block} />
                        </div>
                    </div>
                    {chapter.points ? (
                        <motion.div className="ed-facts flex-none" style={{ opacity: rest }}>
                            <Points items={chapter.points} unit={unit} />
                        </motion.div>
                    ) : null}
                </>
            )}
        </motion.div>
    );
});

// The foot of the sheet -----------------------------------------------------------------------------

/** The folio: sixteen ticks, one for each chapter, and the name of the one in front. It sits at the outer corner, under the words. */
function Folio({ front }: { front: number }) {
    const { sheet } = useDesk();
    const { jumpTo } = useTour();
    const [hover, setHover] = useState<number | null>(null);
    const right = sides[chapters[front].id] === "left";
    const named = hover ?? front;
    return (
        <AnimatePresence mode="wait" initial={false}>
            <motion.nav
                key={right ? "right" : "left"}
                aria-label="All chapters"
                initial={{ opacity: 0 }}
                animate={{ opacity: 1 }}
                exit={{ opacity: 0 }}
                transition={{ duration: 0.16 }}
                className="pointer-events-auto absolute inset-y-0 flex items-center gap-4"
                style={{ [right ? "right" : "left"]: sheet.margin, flexDirection: right ? "row-reverse" : "row", paddingBottom: 6 }}
            >
                <div className="flex items-end" onMouseLeave={() => setHover(null)}>
                    {chapters.map((chapter, index) => (
                        <button
                            key={chapter.id}
                            type="button"
                            className={`ed-tick ${focus}`}
                            data-state={index === front ? "here" : index < front ? "past" : undefined}
                            aria-label={`${two(index + 1)}, ${chapter.nav}`}
                            aria-current={index === front ? "true" : undefined}
                            onClick={() => jumpTo(chapter.id)}
                            onMouseEnter={() => setHover(index)}
                            onFocus={() => setHover(index)}
                            onBlur={() => setHover(null)}
                        >
                            <i />
                        </button>
                    ))}
                </div>
                <p className="flex items-baseline gap-2 text-[13px] leading-5">
                    <span className="tabular-nums text-[var(--theme-soft)]">{two(named + 1)}</span>
                    <span>{chapters[named].nav}</span>
                </p>
            </motion.nav>
        </AnimatePresence>
    );
}

/** The caption of the beat in front, set under the window as under a photograph. It leaves with the chapter's words. */
function Caption({ chapter, beat }: { chapter: Chapter; beat: number }) {
    const { sheet, reduce } = useDesk();
    const { t } = useTour();
    const pinned = chapter.screens - 1;
    const opacity = useTransform(t(chapter.id), [pinned + 0.08, pinned + 0.36], [1, 0]);
    const side = sides[chapter.id];
    const note = chapter.beats[beat]?.note;
    if (side === "center") return null;
    const open = openingOf(sheet, side);
    return (
        <motion.div aria-live="polite" className="absolute inset-y-0" style={{ left: sheet.narrow ? sheet.margin : open.x + 2, right: sheet.narrow ? sheet.margin + 56 : undefined, width: sheet.narrow ? undefined : open.w - 4, opacity, paddingTop: sheet.narrow ? 10 : 13 }}>
            <AnimatePresence mode="wait">
                {note ? (
                    <motion.p
                        key={beat}
                        initial={{ opacity: 0, y: reduce ? 0 : 6 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, y: reduce ? 0 : -4 }}
                        transition={{ duration: 0.18 }}
                        className="flex items-baseline gap-2.5 text-[14px] leading-5"
                    >
                        {/* A small arrowhead that points up at the picture, as a printed caption does. */}
                        <span aria-hidden className="flex-none" style={{ width: 0, height: 0, borderInline: "4.5px solid transparent", borderBottom: "7px solid var(--theme-accent)" }} />
                        {note}
                    </motion.p>
                ) : null}
            </AnimatePresence>
        </motion.div>
    );
}

function Band({ front }: { front: number }) {
    const { sheet, fold, reduce } = useDesk();
    const { free, setFree, active } = useTour();
    const calm = useTransform(fold, [0, 0.6], [1, 0]);
    const visibility = useTransform(calm, hide);
    const chapter = chapters.find((item) => item.id === active.chapter) ?? chapters[0];
    return (
        <div className="pointer-events-none fixed inset-x-0 bottom-0 z-30" style={{ height: sheet.band }}>
            <motion.div className="absolute inset-0" style={{ opacity: calm, visibility }}>
                {front > 0 && !sheet.narrow ? <Folio front={front} /> : null}
                {front > 0 && front < last && sheet.narrow ? (
                    <p className="absolute top-0 text-[13px] leading-5 tabular-nums text-[var(--theme-soft)]" style={{ right: sheet.margin, paddingTop: 10 }}>
                        {two(front + 1)} / {chapters.length}
                    </p>
                ) : null}
                <Caption key={chapter.id} chapter={chapter} beat={active.beat} />
                {/* The colophon: the last line of the last page. */}
                <AnimatePresence>
                    {front === last ? (
                        <motion.footer
                            initial={{ opacity: 0 }}
                            animate={{ opacity: 1 }}
                            exit={{ opacity: 0 }}
                            transition={{ duration: 0.25 }}
                            className="absolute inset-y-0 flex items-center text-[13px] leading-[18px] text-[var(--theme-soft)]"
                            style={sheet.narrow ? { left: sheet.margin, right: sheet.margin } : { right: sheet.margin, maxWidth: "60%", paddingBottom: 6, textAlign: "right" }}
                        >
                            {brand.footer}
                        </motion.footer>
                    ) : null}
                </AnimatePresence>
            </motion.div>
            <AnimatePresence>
                {free ? (
                    <motion.div
                        initial={{ opacity: 0, y: reduce ? 0 : 8 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0 }}
                        transition={{ duration: 0.2, delay: 0.12 }}
                        className="pointer-events-auto absolute inset-0 flex items-center justify-center gap-4 px-4 text-[14px]"
                        style={{ paddingBottom: 6 }}
                    >
                        <span>{brand.freeHint}</span>
                        <button type="button" onClick={() => setFree(false)} className={`${solid} h-8 px-3.5 text-[13px]`} style={ink}>
                            {brand.giveBack}
                        </button>
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

// The page ----------------------------------------------------------------------------------------

const css = `
.ed-display { font-family: var(--theme-font-display); font-weight: 560; letter-spacing: var(--ed-track); font-synthesis: none; font-kerning: normal; }
.ed-figure { font-family: var(--theme-font-display); font-weight: 300; letter-spacing: -0.045em; line-height: 0.8; font-synthesis: none; font-variant-numeric: lining-nums; }
@supports (text-box: trim-both cap alphabetic) { .ed-figure { line-height: 1; text-box: trim-both cap alphabetic; } }
.ed-lede { font-family: var(--theme-font-display); font-weight: 400; font-synthesis: none; text-wrap: pretty; }
.ed-rule { height: 1px; background: var(--ed-rule); }
.ed-tick { display: flex; align-items: flex-end; justify-content: center; width: 10px; height: 30px; cursor: pointer; }
.ed-tick i { display: block; width: 1.5px; height: 8px; border-radius: 1px; background: var(--theme-faint); transition: height 160ms, background-color 160ms; }
.ed-tick[data-state="past"] i { background: var(--theme-soft); }
.ed-tick[data-state="here"] i { height: 18px; background: var(--theme-accent); }
.ed-tick:hover i, .ed-tick:focus-visible i { height: 14px; background: var(--theme-text); }
.ed-block { display: none; }
@media (max-height: 640px) { .ed-facts { display: none; } }
@media (min-width: 1680px) and (min-height: 1040px) { .ed-block { display: block; } }
@media (prefers-reduced-motion: reduce) { .ed-tick i { transition: none; } }
`;

export default function Editorial() {
    useTourLayout(layout);
    useLive();
    const { free } = useTour();
    const reduce = useReducedMotion() ?? false;
    const sheet = useSheet();
    const front = useFront();
    const [menu, setMenu] = useState(false);
    const [slots, setSlots] = useState<Record<string, number>>({});
    const [type, setType] = useState<Type>({ k: 0.5, widths: {} });
    const onSet = useCallback((next: Type) => setType((was) => (sameType(was, next) ? was : next)), []);
    const setSlot = useCallback((id: string, em: number) => setSlots((was) => (Math.abs((was[id] ?? 0) - em) < 0.02 ? was : { ...was, [id]: em })), []);
    const closeMenu = useCallback(() => setMenu(false), []);

    // Taking the controls folds the columns away; giving them back unfolds them.
    const fold = useMotionValue(0);
    useEffect(() => {
        const controls = animate(fold, free ? 1 : 0, { duration: reduce ? 0 : 0.4, ease: [0.3, 0, 0.1, 1] });
        return () => controls.stop();
    }, [free, fold, reduce]);

    const desk = useMemo<Desk>(() => ({ sheet, type, fold, reduce, setSlot }), [sheet, type, fold, reduce, setSlot]);
    // Wide faces are set tighter, as a typesetter would: a monospaced headline holds together, a narrow serif keeps its air.
    const track = clamp(-0.004 - (type.k - 0.42) * 0.26, -0.055, -0.004);
    return (
        <DeskContext.Provider value={desk}>
            <div
                className="relative font-[family-name:var(--theme-font-body)]"
                style={{ background: "var(--theme-window)", color: "var(--theme-text)", "--ed-track": `${track.toFixed(4)}em`, "--ed-rule": "color-mix(in srgb, var(--theme-text) 16%, transparent)" } as CSSProperties}
            >
                <style>{css}</style>
                <ProofSheet slots={slots} onSet={onSet} />
                <Masthead front={front} onMenu={() => setMenu(true)} />
                <main>
                    {chapters.map((chapter, index) => (
                        <ChapterSection key={chapter.id} chapter={chapter}>
                            {index === 0 ? <Cover chapter={chapter} inFront={front === 0} /> : index === last ? <BackCover chapter={chapter} index={index} inFront={front === index} /> : <Spread chapter={chapter} index={index} inFront={front === index} />}
                        </ChapterSection>
                    ))}
                </main>
                <Band front={front} />
                <AnimatePresence>{menu ? <Contents front={front} onClose={closeMenu} /> : null}</AnimatePresence>
            </div>
        </DeskContext.Provider>
    );
}
