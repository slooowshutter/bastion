"use client";

// Cinema: the page is a film of the app, and the app is the whole screen. From the second chapter on it runs edge to edge
// between two thin letterbox bars, and the camera tells the story: wide, a hard push on the part a beat frames, back out.
// Words lie over the picture as in a film. Each chapter opens on a title card (the headline very large over the picture,
// which goes dark and out of focus), then the card lifts and the same headline shrinks into a lower third at the bottom left.
// The beat's caption is a subtitle, the points pass one at a time as credits at the bottom right, and the bars hold the only
// chrome: the mark and the chapters on top, a timeline of the sixteen chapters with a timecode below.
//
// Everything of this look sits in two layers that stick to the top of the scroll (not `fixed`: the wheel over a fixed
// element does not scroll the page around it): one under the app, for the headlines the app grows out of, one over it.

import { AnimatePresence, motion, useMotionValueEvent, useReducedMotion, useTransform, type MotionValue } from "framer-motion";
import { Fragment, createContext, useContext, useEffect, useLayoutEffect, useMemo, useRef, useState, type MouseEvent } from "react";
import { brand, chapters } from "../content";
import { ChapterBlock } from "../blocks";
import { AgentMark, ThemeSwatches, useThemeName } from "../parts";
import { APP, ChapterSection, WordSlot, useTour, useTourLayout, type Beat, type Chapter, type Framing, type Rect, type TourLayout } from "../tour";

// The picture ------------------------------------------------------------------------------------------------------

/** The letterbox while the picture plays, in px. The app is framed between the two bars. */
const TOP = 44;
const BOTTOM = 48;
const BOTTOM_NARROW = 44;

type Size = { vw: number; vh: number; narrow: boolean };

const clamp = (value: number, low = 0, high = 1) => Math.min(high, Math.max(low, value));
/** 0 before `from`, 1 after `to`, eased between. */
const step = (value: number, from: number, to: number) => {
    const u = clamp((value - from) / (to - from));
    return u * u * (3 - 2 * u);
};

const WINDOW: Rect = { x: 0, y: 0, w: APP.w, h: APP.h };
const pictureOf = ({ vw, vh, narrow }: Size): Rect => ({ x: 0, y: TOP, w: vw, h: vh - TOP - (narrow ? BOTTOM_NARROW : BOTTOM) });

/** Under this width the subtitle has no room beside the lower third: it goes under it, as on a phone. */
const STACKED = 1200;
/** The foot of the picture, where the lower third and the subtitle lie over a floor of the window's color (see Floor). */
const floorOf = (vw: number) => (vw < STACKED ? 112 : 92);

/**
 * The app at a zoom, its top left corner at (x, y) of the screen. Full bleed: it is slid so it always covers the picture,
 * nothing clips it but the screen, and it has no corner. `part` is the part the engine places (the beat's own).
 * `lift`: the foot of the window may rise that far over the bottom bar, where the floor hides that it ends.
 */
function shot(size: Size, part: Rect, scale: number, x: number, y: number, cover = true, lift = 0, radius = 0): Framing {
    const view = pictureOf(size);
    if (cover) {
        if (scale * APP.w >= view.w) x = clamp(x, view.x + view.w - scale * APP.w, view.x);
        if (scale * APP.h >= view.h - lift) y = clamp(y, view.y + view.h - lift - scale * APP.h, view.y);
    }
    return { rect: { x: x + scale * part.x, y: y + scale * part.y, w: 1, h: 1 }, scale, anchor: [0, 0], clip: { x: 0, y: 0, w: size.vw, h: size.vh }, radius };
}

/** The wide shot: the window as wide as the screen, hung from the top bar. `ax` slides it on a screen narrower than it. */
function wide(size: Size, part: Rect, zoom = 1, ax = 0.5, ay = 0): Framing {
    const view = pictureOf(size);
    const scale = Math.max(view.w / APP.w, view.h / APP.h) * zoom;
    return shot(size, part, scale, view.x + (view.w - scale * APP.w) * ax, view.y + (view.h - scale * APP.h) * ay);
}

/**
 * The whole window between the bars, over `foot` px kept for the text: the opening's reveal, and the app when the visitor
 * drives it. The only two moments the window shows its own edge, so it has a Mac window's corner there.
 */
function whole(size: Size, part: Rect, foot = 0): Framing {
    const view = pictureOf(size);
    const air = 10;
    const scale = Math.min((view.w - air * 2) / APP.w, (view.h - foot - air * 2) / APP.h);
    return shot(size, part, scale, view.x + (view.w - scale * APP.w) / 2, view.y + (view.h - foot - scale * APP.h) / 2, false, 0, 12);
}

/**
 * The close-up on a part: as large as it reads well (1.4 to 2.2 on a laptop), set to the right of the screen and over the
 * band of text at its foot, so the lower third keeps the bottom left. A part too tall for that hangs from the top bar and
 * runs off the bottom. `placed` is the part the engine places, `part` the one to frame: they differ when a beat holds the
 * part of the beat before.
 */
function close(size: Size, placed: Rect, part: Rect, pad: number, zoom = 1): Framing {
    const { vw, narrow } = size;
    const view = pictureOf(size);
    const side = narrow ? 10 : Math.round(Math.max(32, vw * 0.026));
    const band = vw < STACKED ? 176 : 152;
    const safe = { x: side, y: view.y + 20, w: vw - side * 2, h: view.h - 20 - band };
    const left = narrow ? side : Math.round(vw * 0.265);
    const region = { x: left, w: vw - left - side };
    // What the beat frames, without the air it asks around it (the air is cut where the part touches the window's edge).
    const x0 = part.x > 0 ? part.x + pad : part.x;
    const y0 = part.y > 0 ? part.y + pad : part.y;
    const x1 = part.x + part.w < APP.w ? part.x + part.w - pad : APP.w;
    const y1 = part.y + part.h < APP.h ? part.y + part.h - pad : APP.h;
    const inner = { x: x0, y: y0, w: Math.max(1, x1 - x0), h: Math.max(1, y1 - y0) };

    const unit = narrow ? 1 : clamp(vw / 1512, 0.9, 1.35);
    const low = (narrow ? 0.8 : 1.4) * unit;
    const high = (narrow ? 1.35 : 2.2) * unit;
    const fit = Math.min(safe.w / part.w, safe.h / part.h);
    const scale = (fit >= low * 0.9 ? Math.min(fit, high) : clamp(Math.min(region.w / inner.w, Math.max(safe.h / inner.h, view.h / (0.78 * inner.h))), (narrow ? 0.8 : 1.3) * unit, high)) * zoom;

    const w = inner.w * scale;
    const h = inner.h * scale;
    const x = w <= region.w ? region.x + region.w / 2 - scale * (inner.x + inner.w / 2) : w <= safe.w ? safe.x + safe.w - scale * (inner.x + inner.w) : region.x - scale * inner.x;
    const y = h <= safe.h ? safe.y + safe.h / 2 - scale * (inner.y + inner.h / 2) : view.y - scale * (inner.y - 8);
    return shot(size, placed, scale, x, y, true, floorOf(vw));
}

/**
 * Chapters where a beat that names no part still plays inside the one the beat before framed (a click on a tab of the
 * same group, on a link of the same chat): the camera stays on it. The value is where that part is in the first
 * arrangement of the window, for a visitor who lands in the middle of the chapter.
 */
const HELD: Record<string, { part: Rect; pad: number }> = {
    chat: { part: { x: 267, y: 72, w: 786, h: 873 }, pad: 16 },
    review: { part: { x: 1024, y: 24, w: 488, h: 679 }, pad: 20 },
    machines: { part: { x: 1020, y: 667, w: 492, h: 278 }, pad: 24 },
};
/** The part the camera last framed in a chapter. */
const kept = new Map<string, { part: Rect; pad: number }>();
/** A second push, when a beat frames the content of a panel after the beat before framed its whole group. */
const PUSH: Record<string, number> = { chat: 1.16, editor: 1.28 };
const pushOf = (chapter: Chapter, beat: Beat | undefined, narrow: boolean) => (!narrow && beat?.focus?.includes("panel-") && !beat.focus.includes(" ^ ") ? (PUSH[chapter.id] ?? 1) : 1);
/** Chapters whose page fills the window: on a phone the camera shows its top left. */
const PAGES = new Set(["workspaces", "data", "structure", "stores", "dashboard", "fleet"]);

const layout: TourLayout = {
    settle: (chapter, index) => (index > 0 && index < chapters.length - 1 && !chapter.beats[0]?.word ? SETTLE : null),
    // Seen only when the picture is not the whole screen: as it closes on a word of a headline or opens from it, and around the whole window.
    shadow: "0 40px 120px -30px rgba(0, 0, 0, 0.7)",
    edge: "0 0 0 1px var(--theme-line)",
    spotlight: 0.5,
    frame: (context) => {
        const { chapter, beat, beatIndex, part, focused, vw, narrow } = context;
        const view = pictureOf(context);
        const slide = narrow ? 0.3 : 0.5;
        if (chapter.id === "hero") {
            // Behind the title: big and centered. Then whole, for a moment.
            if (beatIndex === 0) return wide(context, part, narrow ? 1.08 : 1.12, slide, 0.4);
            return narrow ? wide(context, part, 1, slide) : whole(context, part, 70);
        }
        if (chapter.id === "finale") return wide(context, part, 1.14, slide, 0.35);
        if (focused) {
            const pad = beat.word ? 0 : (beat.pad ?? 16);
            if (!beat.word) kept.set(chapter.id, { part, pad });
            return close(context, part, part, pad, pushOf(chapter, beat, narrow));
        }
        if (HELD[chapter.id] && !beat.focus && beatIndex > 0) {
            // The push of the beat before stays too: a held beat is the same shot.
            const last = kept.get(chapter.id) ?? HELD[chapter.id];
            return close(context, part, last.part, last.pad, pushOf(chapter, chapter.beats[beatIndex - 1], narrow));
        }
        if (chapter.id === "palette") {
            // The command bar opens under the title bar, in the middle of the window.
            const scale = narrow ? 0.8 : 1.62 * clamp(vw / 1512, 0.9, 1.35);
            return shot(context, part, scale, narrow ? 12 - scale * 436 : vw / 2 - scale * (APP.w / 2), view.y);
        }
        return wide(context, part, 1, narrow && PAGES.has(chapter.id) ? 0 : slide);
    },
    free: (size) => (size.narrow ? shot(size, WINDOW, (size.vw * 2.2) / APP.w, 0, TOP, false) : whole(size, WINDOW)),
};

// The cut: what each chapter does over the picture, in screens since its top reached the top of the screen ------------------------

type Plan = {
    chapter: Chapter;
    kind: "hero" | "card" | "word" | "finale";
    /** A word chapter: when the camera leaves the word, and when it is back out. */
    hold: number;
    back: number;
};

const plans: Plan[] = chapters.map((chapter, index) => {
    const second = (chapter.beats[1]?.at ?? 0.4) * (chapter.screens - 1);
    const kind = index === 0 ? "hero" : index === chapters.length - 1 ? "finale" : chapter.beats[0]?.word ? "word" : "card";
    return { chapter, kind, hold: second * (chapter.beats[0]?.hold ?? 0.32), back: second };
});

/** A title card comes over the picture before the chapter's top, and lifts just after it. */
const COME: [number, number] = [-0.86, -0.5];
const SHOW: [number, number] = [-0.72, -0.44];
const LIFT: [number, number] = [0.04, 0.24];
/** The page moves in steps, so a card cannot wait for a scroll to lift: the engine lets it play, then drifts just past the lift. */
const SETTLE = { screens: 0.27, after: 1500 };
/** The opening keeps its card, and its two buttons, a little longer. */
const LIFT_HERO: [number, number] = [0.1, 0.42];
const liftOf = (plan: Plan) => (plan.kind === "hero" ? LIFT_HERO : LIFT);
/** What stands around the headline on its card (the body, the buttons) leaves first, so the headline crosses nothing on its way down. */
const CLEAR: [number, number] = [0, 0.08];
const CLEAR_HERO: [number, number] = [0.03, 0.14];
const clearOf = (plan: Plan) => (plan.kind === "hero" ? CLEAR_HERO : CLEAR);
/** The text of the chapter before leaves as the next card comes: in screens before the next chapter's top. */
const LEAVE: [number, number] = [-0.96, -0.78];

/** 1 while the chapter's headline is a title card, 0 once it is a lower third. */
const cardAt = (plan: Plan, t: number) => 1 - step(t, liftOf(plan)[0], liftOf(plan)[1]);
const comeAt = (plan: Plan, t: number) => (plan.kind === "hero" ? 1 : step(t, SHOW[0], SHOW[1]));
const leaveAt = (plan: Plan, t: number) => (plan.kind === "finale" ? 1 : 1 - step(t - plan.chapter.screens, LEAVE[0], LEAVE[1]));
/** How deep the scrim of the chapter's card lies over the picture. A word chapter has none: the app itself closes on the word. */
const scrimAt = (plan: Plan, t: number) => {
    if (plan.kind === "word") return 0;
    return (plan.kind === "hero" ? 1 : step(t, COME[0], COME[1])) * (plan.kind === "finale" ? 1 : cardAt(plan, t));
};
/** How much the bars grow for the chapter's card. */
const barsAt = (plan: Plan, t: number) => (plan.kind === "word" ? step(t, -0.7, -0.3) * (1 - step(t, plan.hold, plan.hold + 0.3)) : scrimAt(plan, t));
/** How much the chapter's card keeps the subtitle off the picture. */
const coverAt = (plan: Plan, t: number) => {
    const coming = plan.kind === "hero" ? 1 : step(t, LEAVE[0], LEAVE[1]);
    if (plan.kind === "finale") return coming;
    return coming * (1 - (plan.kind === "word" ? step(t, plan.back - 0.2, plan.back) : step(t, liftOf(plan)[1] - 0.18, liftOf(plan)[1] + 0.04)));
};

// What the pieces share ---------------------------------------------------------------------------------------------

type Metrics = Size & {
    /** The margin at the sides of the screen. */
    side: number;
    bottom: number;
    /** How much each bar grows for a title card. */
    grow: number;
    /** The size of a headline once it is a lower third. */
    small: number;
    /** From the bottom bar up to the foot of the lower third. */
    foot: number;
};

type Film = { m: Metrics; scrim: MotionValue<number>; bars: MotionValue<number>; clear: MotionValue<number>; front: number };

const FilmContext = createContext<Film | null>(null);
function useFilm(): Film {
    const film = useContext(FilmContext);
    if (!film) throw new Error("useFilm must be used inside Cinema");
    return film;
}

const display = "font-[family-name:var(--theme-font-display)]";
const ring = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--theme-accent)]";
/** The bars: the theme's window color, deeper, so they read as the edge of the film and not as a part of the app. */
const BAR = "color-mix(in srgb, var(--theme-window) 56%, black)";
const LEADING = 1.04;
const hiddenUnder = (value: number) => (value < 0.01 ? "hidden" : "visible");

const css = `
.cinema-floor {
    -webkit-mask-image: linear-gradient(to top, black 0%, black 46%, rgba(0, 0, 0, 0.7) 62%, rgba(0, 0, 0, 0.28) 81%, transparent 100%);
    mask-image: linear-gradient(to top, black 0%, black 46%, rgba(0, 0, 0, 0.7) 62%, rgba(0, 0, 0, 0.28) 81%, transparent 100%);
}
.cinema-touch { pointer-events: none; }
@media (pointer: coarse) { .cinema-touch { pointer-events: auto; } }
`;

function useMetrics(): Metrics {
    const { scroller } = useTour();
    const [size, setSize] = useState(() => (typeof window === "undefined" ? { vw: 1512, vh: 945 } : { vw: window.innerWidth, vh: window.innerHeight }));
    useEffect(() => {
        const read = () => {
            const box = scroller.current;
            const next = { vw: box?.clientWidth ?? window.innerWidth, vh: box?.clientHeight ?? window.innerHeight };
            setSize((before) => (before.vw === next.vw && before.vh === next.vh ? before : next));
        };
        read();
        window.addEventListener("resize", read);
        return () => window.removeEventListener("resize", read);
    }, [scroller]);
    return useMemo(() => {
        const { vw, vh } = size;
        const narrow = vw < 820;
        return {
            vw,
            vh,
            narrow,
            side: narrow ? 16 : Math.round(clamp(vw * 0.022, 24, 44)),
            bottom: narrow ? BOTTOM_NARROW : BOTTOM,
            grow: narrow ? 8 : Math.round(clamp(vh * 0.024, 12, 28)),
            small: narrow ? 20 : Math.round(clamp(vw * 0.0175, 22, 30)),
            foot: vw < STACKED ? 60 : 24,
        };
    }, [size]);
}

/** The chapter in front, for the timecode: it turns as the next title card comes over the picture. */
function useFront(): number {
    const { t, page } = useTour();
    const [front, setFront] = useState(0);
    useMotionValueEvent(page, "change", () => {
        let index = 0;
        plans.forEach((plan, at) => {
            if (t(plan.chapter.id).get() >= -0.62) index = at;
        });
        setFront((before) => (before === index ? before : index));
    });
    return front;
}

/**
 * Fits a headline to the screen in the theme's own face, serif or monospaced: its widest line takes `measure` px,
 * and its size never goes over `cap`. Each line must be a direct child, as wide as its text.
 */
function useFitted(cap: number, measure: number) {
    const ref = useRef<HTMLHeadingElement>(null);
    const [size, setSize] = useState(cap * 0.8);
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const lines = Array.from(element.children) as HTMLElement[];
        const read = () => {
            const current = parseFloat(getComputedStyle(element).fontSize) || 1;
            const widest = Math.max(0, ...lines.map((line) => line.offsetWidth));
            if (widest < 1) return;
            const next = Math.min(cap, (measure * current) / widest);
            setSize((before) => (Math.abs(before - next) < 0.5 ? before : next));
        };
        read();
        // The theme changes the face, and a face loads late: the lines change width, and the headline is fitted again.
        const observer = new ResizeObserver(read);
        lines.forEach((line) => observer.observe(line));
        return () => observer.disconnect();
    }, [cap, measure]);
    return [ref, size] as const;
}

/** A halo of the window color under a line that lies over the picture, for the moments it crosses something bright. */
const HALO = "0 1px 14px var(--theme-window)";
const HALO_LARGE = "0 2px 36px color-mix(in srgb, var(--theme-window) 70%, transparent)";

const button = `inline-flex h-[46px] items-center px-[22px] text-[15.5px] font-medium [text-shadow:none] transition-[filter,background-color,transform] duration-150 active:scale-[0.98] ${ring}`;

function Download() {
    const { jumpTo } = useTour();
    const go = (event: MouseEvent) => {
        event.preventDefault();
        jumpTo("finale");
    };
    return (
        <a href="#finale" onClick={go} className={`${button} hover:brightness-110`} style={{ background: "var(--theme-text)", color: "var(--theme-window)", borderRadius: "var(--theme-button-radius)" }}>
            {brand.primary}
        </a>
    );
}

// The title card and the lower third ---------------------------------------------------------------------------------

/** One line of a headline: centered while `k` is 1 (the card), flush left when it is 0 (the lower third). */
function Line({ text, k, half }: { text: string; k: MotionValue<number>; half: number }) {
    const x = useTransform(k, (value) => `calc(${value.toFixed(4)} * (${half}px - 50%))`);
    return (
        <motion.span className="block w-fit whitespace-nowrap" style={{ x }}>
            {text}
        </motion.span>
    );
}

/** The points of a chapter, on a phone: under the body of its title card, as the small lines at the foot of a film's poster. */
function Billing({ points }: { points: string[] }) {
    return (
        <ul className="mt-6 flex flex-col gap-1 text-[13.5px] leading-[1.45] text-[var(--theme-soft)]">
            {points.map((point) => (
                <li key={point}>{point}</li>
            ))}
        </ul>
    );
}

/** On the themes chapter the swatches take the foot of the picture: where the screen is not wide enough, the lower third and the credits step over them. */
const raiseOf = (chapter: Chapter, m: Metrics) => (chapter.id === "themes" && m.vw < STACKED ? (m.narrow ? 104 : 84) : 0);

/** One point, alone at the bottom right while its part of the chapter plays, as a credit over the picture. */
function Credit({ plan, text, start, end }: { plan: Plan; text: string; start: number; end: number }) {
    const { t } = useTour();
    const { m } = useFilm();
    const time = t(plan.chapter.id);
    const fade = 0.07;
    const opacity = useTransform(time, [start, start + fade, end - fade, end], [0, 1, 1, 0]);
    const y = useTransform(time, [start, start + fade, end - fade, end], [10, 0, 0, -10]);
    const visibility = useTransform(opacity, hiddenUnder);
    return (
        <motion.li className="absolute text-right leading-[1.42] text-[var(--theme-soft)]" style={{ right: m.side, bottom: m.bottom + m.foot + raiseOf(plan.chapter, m), maxWidth: Math.min(360, m.vw * 0.24), fontSize: clamp(m.vw * 0.0098, 13.5, 16), textShadow: HALO, opacity, y, visibility, textWrap: "balance" }}>
            {text}
        </motion.li>
    );
}

function Credits({ plan, from }: { plan: Plan; from: number }) {
    const { m } = useFilm();
    const points = plan.chapter.points ?? [];
    if (m.narrow || !points.length) return null;
    const to = plan.chapter.screens + LEAVE[0];
    const each = (to - from) / points.length;
    return (
        <ul>
            {points.map((point, index) => (
                <Credit key={point} plan={plan} text={point} start={from + each * index} end={index === points.length - 1 ? plan.chapter.screens + LEAVE[1] : from + each * (index + 1) + 0.035} />
            ))}
        </ul>
    );
}

/**
 * A chapter's words. The headline is one element from end to end: very large and centered over the scrim as a title card,
 * with the body under it, then small at the bottom left as a lower third, once the scrim has cleared.
 */
function Card({ plan }: { plan: Plan }) {
    const { chapter } = plan;
    const hero = plan.kind === "hero";
    const { t, jumpTo } = useTour();
    const { m } = useFilm();
    const time = t(chapter.id);
    // The film's own title runs on one line across the screen, as a title in scope.
    const rows = hero && !m.narrow ? [chapter.title.replace(/\n/g, " ")] : chapter.title.split("\n");
    const points = chapter.points ?? [];
    const width = m.vw - m.side * 2;
    const widest = m.narrow ? (hero ? 0.16 : rows.length > 2 ? 0.105 : 0.125) : rows.length > 2 ? 0.07 : rows.length === 1 ? 0.104 : 0.094;
    // The chapter's live block stands on its title card, under the body, where the screen is large enough for both.
    // Over the picture it would only cover the app, which shows the same thing whole a moment later.
    const roomy = !!chapter.block && m.vw >= 1536 && m.vh >= 1000;
    const [ref, size] = useFitted(Math.min(m.vw * widest, (m.vh * (hero ? 0.34 : roomy ? 0.3 : 0.42)) / (rows.length * LEADING)), width * (m.narrow ? 0.96 : 0.86));

    // The card, centered on the screen: where the foot of the headline is, from the top.
    const headline = rows.length * size * LEADING;
    const gap = Math.max(m.narrow ? 14 : 20, size * 0.18);
    const bodySize = m.narrow ? 16 : Math.round(clamp(m.vw * 0.0128, 17, 21));
    const bodyWidth = Math.min(width, m.narrow ? 420 : 700);
    const body = Math.ceil((chapter.body.length * bodySize * 0.47) / bodyWidth) * bodySize * 1.5;
    const mark = m.narrow ? 56 : 76;
    const lead = Math.max(14, size * 0.13);
    const insert = useRef<HTMLDivElement>(null);
    const [insertHeight, setInsertHeight] = useState(0);
    useLayoutEffect(() => {
        const element = insert.current;
        if (!element) return setInsertHeight(0);
        const read = () => setInsertHeight(element.offsetHeight);
        read();
        const observer = new ResizeObserver(read);
        observer.observe(element);
        return () => observer.disconnect();
    }, [roomy]);
    const above = hero ? mark + 14 + 26 + lead : 0;
    const below = gap + body + (hero ? 30 + 46 : 0) + (m.narrow && points.length ? 20 + points.length * 20 : 0) + (insertHeight ? 30 + insertHeight : 0);
    const foot = m.vh * 0.49 - (above + headline + below) / 2 + above + headline;
    // The lower third: where the foot of the headline rests, and how small it is there.
    const rest = m.vh - m.bottom - m.foot - raiseOf(chapter, m);
    const shrink = m.small / size;

    const seen = (v: number) => comeAt(plan, v) * leaveAt(plan, v);
    const rise = (v: number) => (hero ? 0 : (1 - step(v, SHOW[0], SHOW[1])) * 26);
    const k = useTransform(time, (v) => cardAt(plan, v));
    const opacity = useTransform(time, seen);
    const y = useTransform(time, (v) => cardAt(plan, v) * (foot - rest) + rise(v));
    const scale = useTransform(time, (v) => shrink + (1 - shrink) * cardAt(plan, v));
    const visibility = useTransform(opacity, hiddenUnder);
    // What stands around the headline only while it is a card: the body, the buttons.
    const around = useTransform(time, (v) => seen(v) * (1 - step(v, clearOf(plan)[0], clearOf(plan)[1])));
    const aroundY = useTransform(time, rise);
    const aroundVisibility = useTransform(around, hiddenUnder);
    const reach = useTransform(around, (value) => (value > 0.6 ? "auto" : "none"));

    const Heading = hero ? motion.h1 : motion.h2;
    return (
        <>
            {hero ? (
                <motion.div className="absolute inset-x-0 flex flex-col items-center" style={{ bottom: m.vh - (foot - headline) + lead, opacity: around, visibility: aroundVisibility }}>
                    <AgentMark seed={brand.mark} size={mark} working />
                    <span className={`${display} mt-3.5 text-[21px] font-semibold leading-[26px] tracking-[-0.02em]`}>{brand.name}</span>
                </motion.div>
            ) : null}
            <Heading
                ref={ref}
                className={`${display} absolute origin-bottom-left font-semibold`}
                style={{ left: m.side, bottom: m.vh - rest, width, fontSize: size, lineHeight: LEADING, letterSpacing: "-0.04em", textShadow: HALO_LARGE, opacity, y, scale, visibility }}
            >
                {rows.map((row) => (
                    <Line key={row} text={row} k={k} half={width / 2} />
                ))}
            </Heading>
            <motion.div className="absolute inset-x-0 flex flex-col items-center text-center" style={{ top: foot + gap, paddingInline: m.side, textShadow: HALO, opacity: around, y: aroundY, visibility: aroundVisibility }}>
                <p className="leading-[1.5]" style={{ maxWidth: bodyWidth, fontSize: bodySize, textWrap: "pretty" }}>
                    {chapter.body}
                </p>
                {hero ? (
                    <motion.div className="mt-[30px] flex flex-wrap items-center justify-center gap-3" style={{ pointerEvents: reach }}>
                        <Download />
                        <button type="button" onClick={() => jumpTo("workspaces")} className={`${button} bg-[var(--theme-tint)] hover:bg-[var(--theme-press)]`} style={{ boxShadow: "inset 0 0 0 1px var(--theme-line)", borderRadius: "var(--theme-button-radius)" }}>
                            {brand.secondary}
                        </button>
                    </motion.div>
                ) : null}
                {m.narrow && points.length ? <Billing points={points} /> : null}
                {roomy ? (
                    <motion.div ref={insert} className="mt-[30px] w-[380px] text-left [text-shadow:none]" style={{ pointerEvents: reach }}>
                        <ChapterBlock id={chapter.block} />
                    </motion.div>
                ) : null}
            </motion.div>
            <Credits plan={plan} from={liftOf(plan)[1] + (hero ? -0.04 : 0.03)} />
        </>
    );
}

// The word chapters ---------------------------------------------------------------------------------------------------

/**
 * Under the app: the headline of a word chapter, huge on the theme's window color. The app closes on the hole in it
 * (the real button, the real key), holds, then opens again from the word until it fills the screen.
 */
function WordTitle({ plan }: { plan: Plan }) {
    const { chapter, hold, back } = plan;
    const { t } = useTour();
    const { m } = useFilm();
    const time = t(chapter.id);
    const rows = chapter.title.split("\n");
    const points = chapter.points ?? [];
    const width = m.vw - m.side * 2;
    const [ref, size] = useFitted(Math.min(m.vw * (m.narrow ? 0.125 : 0.098), (m.vh * 0.4) / (rows.length * 1.1)), width * (m.narrow ? 0.96 : 0.84));
    // The headline stays until the picture has grown over most of it; the body leaves as the camera does.
    const opacity = useTransform(time, (v) => step(v, -0.95, -0.5) * (1 - step(v, hold + (back - hold) * 0.3, hold + (back - hold) * 0.78)));
    const rest = useTransform(time, (v) => step(v, -0.5, -0.16) * (1 - step(v, hold - 0.04, hold + 0.14)));
    const visibility = useTransform(opacity, hiddenUnder);
    return (
        <motion.div className="absolute inset-0 flex flex-col items-center justify-center text-center" style={{ paddingInline: m.side, paddingBottom: m.vh * 0.02, opacity, visibility }}>
            <h2 ref={ref} className={`${display} font-semibold`} style={{ fontSize: size, lineHeight: 1.1, letterSpacing: "-0.04em" }}>
                {rows.map((row) => (
                    <span key={row} className="mx-auto block w-fit whitespace-nowrap">
                        {row.split("{word}").map((part, index) => (
                            <Fragment key={index}>
                                {index > 0 ? <WordSlot chapter={chapter} /> : null}
                                {part}
                            </Fragment>
                        ))}
                    </span>
                ))}
            </h2>
            <motion.div className="flex flex-col items-center" style={{ marginTop: Math.max(m.narrow ? 14 : 20, size * 0.2), opacity: rest }}>
                <p className="leading-[1.5]" style={{ maxWidth: Math.min(width, m.narrow ? 420 : 700), fontSize: m.narrow ? 16 : Math.round(clamp(m.vw * 0.0128, 17, 21)), textWrap: "pretty" }}>
                    {chapter.body}
                </p>
                {m.narrow && points.length ? <Billing points={points} /> : null}
            </motion.div>
        </motion.div>
    );
}

/** Over the app: the same headline as a lower third, once the camera is back out of the word. The word is then a key cap. */
function WordThird({ plan }: { plan: Plan }) {
    const { chapter, back } = plan;
    const { t } = useTour();
    const { m } = useFilm();
    const time = t(chapter.id);
    const opacity = useTransform(time, (v) => step(v, back - 0.24, back - 0.02) * leaveAt(plan, v));
    const visibility = useTransform(opacity, hiddenUnder);
    return (
        <>
            <motion.div aria-hidden className={`${display} absolute font-semibold`} style={{ left: m.side, bottom: m.bottom + m.foot, fontSize: m.small, lineHeight: LEADING, letterSpacing: "-0.04em", textShadow: HALO, opacity, visibility }}>
                {chapter.title.split("\n").map((row) => (
                    <span key={row} className="block w-fit whitespace-nowrap">
                        {row.split("{word}").map((part, index) => (
                            <Fragment key={index}>
                                {index === 0 ? null : chapter.wordMark ? (
                                    <span className="inline-flex align-middle">
                                        <AgentMark seed={chapter.wordMark} size="0.86em" />
                                    </span>
                                ) : (
                                    <span className="mx-[0.06em] inline-flex h-[1.05em] items-center px-[0.42em] align-[0.16em] text-[0.62em] tracking-[-0.01em]" style={{ borderRadius: "0.26em", background: "var(--theme-text)", color: "var(--theme-window)", textShadow: "none" }}>
                                        {chapter.word}
                                    </span>
                                )}
                                {part}
                            </Fragment>
                        ))}
                    </span>
                ))}
            </motion.div>
            <Credits plan={plan} from={back + 0.02} />
        </>
    );
}

// The end -------------------------------------------------------------------------------------------------------------

/** The last card does not lift: the mark, the headline, the download, and the page's last line as the end credit. */
function Finale({ plan }: { plan: Plan }) {
    const { chapter } = plan;
    const { t } = useTour();
    const { m } = useFilm();
    const time = t(chapter.id);
    const rows = chapter.title.split("\n");
    const width = m.vw - m.side * 2;
    const [ref, size] = useFitted(Math.min(m.vw * (m.narrow ? 0.125 : 0.09), (m.vh * 0.34) / (rows.length * LEADING)), width * (m.narrow ? 0.96 : 0.86));
    const opacity = useTransform(time, (v) => step(v, SHOW[0], SHOW[1]));
    const y = useTransform(time, (v) => (1 - step(v, SHOW[0], SHOW[1])) * 26);
    const visibility = useTransform(opacity, hiddenUnder);
    const credit = useTransform(time, (v) => step(v, 0.25, 0.7));
    return (
        <motion.div className="absolute inset-0 flex flex-col items-center justify-center text-center" style={{ paddingInline: m.side, paddingBottom: m.vh * 0.03, textShadow: HALO, opacity, visibility }}>
            <motion.div className="flex flex-col items-center" style={{ y }}>
                <AgentMark seed={brand.mark} size={m.narrow ? 52 : 68} working />
                <h2 ref={ref} className={`${display} font-semibold`} style={{ marginTop: Math.max(18, size * 0.2), fontSize: size, lineHeight: LEADING, letterSpacing: "-0.04em", textShadow: HALO_LARGE }}>
                    {rows.map((row) => (
                        <span key={row} className="mx-auto block w-fit whitespace-nowrap">
                            {row}
                        </span>
                    ))}
                </h2>
                <p className="leading-[1.5]" style={{ marginTop: Math.max(m.narrow ? 14 : 20, size * 0.18), maxWidth: Math.min(width, m.narrow ? 420 : 700), fontSize: m.narrow ? 16 : Math.round(clamp(m.vw * 0.0128, 17, 21)), textWrap: "pretty" }}>
                    {chapter.body}
                </p>
                <div className="pointer-events-auto mt-[30px] flex flex-col items-center gap-3.5">
                    <Download />
                    <span className="text-[13.5px] text-[var(--theme-soft)]">{brand.requirement}</span>
                </div>
            </motion.div>
            <motion.footer className="absolute inset-x-0 text-[13.5px] leading-[1.45] text-[var(--theme-soft)]" style={{ bottom: m.bottom + m.grow + (m.narrow ? 18 : 26), paddingInline: m.side, opacity: credit, textWrap: "balance" }}>
                {brand.footer}
            </motion.footer>
        </motion.div>
    );
}

// What lies over the picture while it plays --------------------------------------------------------------------------------

/**
 * The scrim of the title cards: the picture goes dark and out of focus, deeper toward the edges. It comes and goes by its
 * own depth and blur, not by opacity: a half transparent element loses its backdrop blur, and the focus would jump.
 */
function Scrim() {
    const { scrim } = useFilm();
    const visibility = useTransform(scrim, (value) => (value < 0.004 ? "hidden" : "visible"));
    const blur = useTransform(scrim, (value) => `blur(${(value * 20).toFixed(2)}px)`);
    const background = useTransform(scrim, (value) => `radial-gradient(115% 95% at 50% 46%, color-mix(in srgb, var(--theme-window) ${(value * 48).toFixed(1)}%, transparent), color-mix(in srgb, var(--theme-window) ${(value * 86).toFixed(1)}%, transparent))`);
    return <motion.div aria-hidden className="absolute inset-0" style={{ visibility, background, backdropFilter: blur, WebkitBackdropFilter: blur }} />;
}

/**
 * The foot of the picture, where the lower third, the subtitle and the credits lie: the app sinks there into the dark,
 * out of focus, so every line of them reads over anything.
 */
function Floor() {
    const { m, scrim, front } = useFilm();
    const visibility = useTransform(scrim, (value) => (value > 0.996 ? "hidden" : "visible"));
    const blur = useTransform(scrim, (value) => `blur(${((1 - value) * 14).toFixed(2)}px)`);
    const background = useTransform(scrim, (value) => `color-mix(in srgb, var(--theme-window) ${((1 - value) * 84).toFixed(1)}%, transparent)`);
    const chapter = chapters[front];
    const rows = front === 0 && !m.narrow ? 1 : chapter.title.split("\n").length;
    // Its solid part (the lower 46%, see the mask) is as tall as the lower third in front; over it the picture comes back.
    const height = (m.foot + 6 + rows * (m.small + 1) + (chapter.id === "themes" ? (m.vw < STACKED ? 104 : 62) : 0)) / 0.46;
    return <motion.div aria-hidden className="cinema-floor absolute inset-x-0 transition-[height] duration-300" style={{ bottom: m.bottom, height, visibility, background, backdropFilter: blur, WebkitBackdropFilter: blur }} />;
}

/** The caption of the beat in front, as a subtitle: one line at the foot of the picture. */
function Subtitle() {
    const { active } = useTour();
    const { m, clear } = useFilm();
    const reduce = useReducedMotion();
    const chapter = chapters.find((item) => item.id === active.chapter);
    const note = chapter?.beats[active.beat]?.note;
    const visibility = useTransform(clear, hiddenUnder);
    // The swatches of the themes chapter keep the foot of the picture: the subtitle sits over them.
    const raise = active.chapter === "themes" ? (m.narrow ? 104 : 86) : 0;
    return (
        <motion.div className="absolute inset-x-0 flex justify-center" style={{ bottom: m.bottom + (m.vw < STACKED ? 16 : 23) + raise, paddingInline: m.narrow ? 30 : m.side, opacity: clear, visibility }}>
            <AnimatePresence mode="wait">
                {note ? (
                    <motion.p
                        key={`${active.chapter}-${active.beat}`}
                        initial={reduce ? false : { opacity: 0, y: 8 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={reduce ? { opacity: 0 } : { opacity: 0, y: -6 }}
                        transition={{ duration: 0.2 }}
                        className={`text-center font-medium leading-[1.4] ${m.vw < STACKED ? "" : "whitespace-nowrap"}`}
                        style={{ fontSize: m.narrow ? 14.5 : clamp(m.vw * 0.0116, 16, 20), textShadow: HALO, textWrap: "balance" }}
                    >
                        {note}
                    </motion.p>
                ) : null}
            </AnimatePresence>
        </motion.div>
    );
}

/** The themes chapter: every theme at the foot of the picture, from its title card to its end. A click re-themes the film. */
function Swatches({ plan }: { plan: Plan }) {
    const { t } = useTour();
    const { m } = useFilm();
    const name = useThemeName();
    const opacity = useTransform(t(plan.chapter.id), (v) => comeAt(plan, v) * leaveAt(plan, v));
    const visibility = useTransform(opacity, hiddenUnder);
    return (
        <motion.div className="absolute inset-x-0 flex justify-center" style={{ bottom: m.bottom + (m.narrow ? 16 : 24), opacity, visibility }}>
            <div className="flex flex-col items-center gap-2.5">
                <span className={`${display} text-[15px] font-medium leading-5`} style={{ textShadow: HALO }}>
                    {name}
                </span>
                <ThemeSwatches size={m.narrow ? 24 : Math.round(clamp(m.vw * 0.0165, 24, 30))} className={`pointer-events-auto ${m.narrow ? "max-w-[334px] justify-center" : "!flex-nowrap"}`} />
            </div>
        </motion.div>
    );
}

// The letterbox -----------------------------------------------------------------------------------------------------

function TopBar() {
    const { jumpTo, free, setFree } = useTour();
    const { m, bars, front } = useFilm();
    const height = useTransform(bars, [0, 1], [TOP, TOP + m.grow]);
    const go = (id: string) => {
        if (free) setFree(false);
        jumpTo(id);
    };
    // The entry of the navigation whose part of the film is in front.
    let here = "";
    if (front < chapters.length - 1) for (const item of brand.nav) if (chapters.findIndex((chapter) => chapter.id === item.chapter) <= front) here = item.chapter;
    const download = (event: MouseEvent) => {
        event.preventDefault();
        go("finale");
    };
    return (
        <motion.header className="pointer-events-auto absolute inset-x-0 top-0 z-10 flex items-center justify-between" style={{ height, paddingInline: m.side, background: BAR }}>
            <button type="button" onClick={() => go("hero")} className={`flex items-center gap-2.5 rounded-md ${ring}`} aria-label={`${brand.name}, back to the top`}>
                <AgentMark seed={brand.mark} size={24} working />
                <span className={`${display} text-[15.5px] font-semibold tracking-[-0.02em]`}>{brand.name}</span>
            </button>
            {m.narrow ? null : (
                <nav className="absolute left-1/2 flex -translate-x-1/2 items-center gap-1" aria-label="Chapters">
                    {brand.nav.map((item) => (
                        <button
                            key={item.chapter}
                            type="button"
                            onClick={() => go(item.chapter)}
                            aria-current={here === item.chapter ? "true" : undefined}
                            className={`h-7 px-3 text-[13.5px] transition-colors duration-150 hover:text-[var(--theme-text)] ${here === item.chapter ? "text-[var(--theme-text)]" : "text-[var(--theme-soft)]"} ${ring}`}
                            style={{ borderRadius: "var(--theme-button-radius)" }}
                        >
                            {item.label}
                        </button>
                    ))}
                </nav>
            )}
            <a href="#finale" onClick={download} className={`inline-flex h-7 items-center px-3 text-[13px] font-medium transition-[filter] duration-150 hover:brightness-110 ${ring}`} style={{ background: "var(--theme-text)", color: "var(--theme-window)", borderRadius: "var(--theme-button-radius)" }}>
                {brand.primary}
            </a>
        </motion.header>
    );
}

/** One chapter on the timeline: as long as the chapter is, filled as it plays. */
function Segment({ plan, index }: { plan: Plan; index: number }) {
    const { t, jumpTo } = useTour();
    const { front } = useFilm();
    const { chapter } = plan;
    const length = index === plans.length - 1 ? chapter.screens - 1 : chapter.screens;
    const played = useTransform(t(chapter.id), [0, length], [0, 1]);
    const current = front === index;
    return (
        <button
            type="button"
            onClick={() => jumpTo(chapter.id)}
            aria-label={`Chapter ${index + 1} of ${plans.length}, ${chapter.nav}`}
            aria-current={current ? "step" : undefined}
            className={`group relative h-7 min-w-0 basis-0 rounded-sm ${ring}`}
            style={{ flexGrow: chapter.screens }}
        >
            <span className="absolute inset-x-0 top-1/2 -translate-y-1/2 overflow-hidden rounded-full transition-[height,background-color] duration-200" style={{ height: current ? 5 : 3, background: `color-mix(in srgb, var(--theme-text) ${current ? 26 : 15}%, transparent)` }}>
                <motion.span className="absolute inset-0 origin-left" style={{ scaleX: played, background: current ? "var(--theme-accent)" : "color-mix(in srgb, var(--theme-text) 52%, transparent)" }} />
            </span>
            <span
                className="pointer-events-none absolute bottom-full left-1/2 mb-1.5 -translate-x-1/2 whitespace-nowrap px-2.5 py-1 text-[12.5px] opacity-0 transition-opacity duration-150 group-hover:opacity-100 group-focus-visible:opacity-100"
                style={{ background: "var(--theme-raised)", boxShadow: "inset 0 0 0 1px var(--theme-line), 0 10px 24px -10px black", borderRadius: "var(--theme-button-radius)" }}
            >
                {chapter.nav}
            </span>
        </button>
    );
}

function BottomBar() {
    const { free, setFree } = useTour();
    const { m, bars, front } = useFilm();
    const height = useTransform(bars, [0, 1], [m.bottom, m.bottom + m.grow]);
    const chapter = chapters[front];
    return (
        <motion.div className="pointer-events-auto absolute inset-x-0 bottom-0 z-10 flex items-center" style={{ height, paddingInline: m.side, gap: m.narrow ? 14 : 24, background: BAR }}>
            <p className="flex shrink-0 items-baseline gap-3 text-[13px] tabular-nums" style={{ minWidth: m.narrow ? 0 : 190 }}>
                <span className="sr-only">{`Chapter ${front + 1} of ${chapters.length}, ${chapter.nav}`}</span>
                <span aria-hidden>
                    {String(front + 1).padStart(2, "0")}
                    <span className="text-[var(--theme-soft)]"> / {chapters.length}</span>
                </span>
                {m.narrow ? null : (
                    <span aria-hidden className="text-[var(--theme-soft)]">
                        {chapter.nav}
                    </span>
                )}
            </p>
            {free ? (
                <p className="min-w-0 flex-1 text-center text-[13.5px]">{brand.freeHint}</p>
            ) : (
                <nav className="flex min-w-0 flex-1 items-center gap-[3px]" aria-label="Timeline">
                    {plans.map((plan, index) => (
                        <Segment key={plan.chapter.id} plan={plan} index={index} />
                    ))}
                </nav>
            )}
            {m.narrow ? null : (
                <div className="flex shrink-0 justify-end" style={{ minWidth: 190 }}>
                    <button
                        type="button"
                        onClick={() => setFree(!free)}
                        aria-pressed={free}
                        className={`h-7 px-3 text-[13px] font-medium transition-[background-color,filter] duration-150 ${free ? "hover:brightness-110" : "bg-[var(--theme-tint)] hover:bg-[var(--theme-press)]"} ${ring}`}
                        style={free ? { background: "var(--theme-text)", color: "var(--theme-window)", borderRadius: "var(--theme-button-radius)" } : { boxShadow: "inset 0 0 0 1px var(--theme-line)", borderRadius: "var(--theme-button-radius)" }}
                    >
                        {free ? brand.giveBack : brand.takeControls}
                    </button>
                </div>
            )}
        </motion.div>
    );
}

// The film ------------------------------------------------------------------------------------------------------------

export default function Cinema() {
    useTourLayout(layout);
    const { t, free } = useTour();
    const m = useMetrics();
    const front = useFront();
    // One value for all the cards: the deepest one in front wins.
    const scrim = useTransform(() => Math.max(...plans.map((plan) => scrimAt(plan, t(plan.chapter.id).get()))));
    const bars = useTransform(() => (free ? 0 : Math.max(...plans.map((plan) => barsAt(plan, t(plan.chapter.id).get())))));
    const clear = useTransform(() => 1 - Math.max(...plans.map((plan) => coverAt(plan, t(plan.chapter.id).get()))));
    const film = useMemo<Film>(() => ({ m, scrim, bars, clear, front }), [m, scrim, bars, clear, front]);
    const stepBack = { opacity: free ? 0 : 1, transition: "opacity 320ms" };
    return (
        <FilmContext.Provider value={film}>
            <style>{css}</style>
            <div className="relative font-[family-name:var(--theme-font-body)]" style={{ background: "var(--theme-window)", color: "var(--theme-text)" }}>
                {/* Under the app: the headlines the app closes on, and opens from. */}
                <div className="sticky top-0 z-10 h-0">
                    <div className="pointer-events-none absolute inset-x-0 top-0 h-[100dvh] overflow-hidden" inert={free} style={stepBack}>
                        {plans.filter((plan) => plan.kind === "word").map((plan) => (
                            <WordTitle key={plan.chapter.id} plan={plan} />
                        ))}
                    </div>
                </div>
                {/* Over the app: the scrim, the cards, the lower thirds, the subtitle, and the two bars. */}
                <div className="sticky top-0 z-30 h-0">
                    <div className="pointer-events-none absolute inset-x-0 top-0 h-[100dvh] overflow-hidden">
                        {/* The top bar comes first for the keyboard; both bars lie over everything else (z 10 in this layer). */}
                        <TopBar />
                        {/* Under a finger the app would swallow the scroll: on a touch screen this takes it, until the visitor drives. */}
                        {free ? null : <div aria-hidden className="cinema-touch absolute inset-0" />}
                        <div className="absolute inset-0" inert={free} style={stepBack}>
                            <Floor />
                            <Scrim />
                            {plans.map((plan) => (plan.kind === "word" ? <WordThird key={plan.chapter.id} plan={plan} /> : plan.kind === "finale" ? <Finale key={plan.chapter.id} plan={plan} /> : <Card key={plan.chapter.id} plan={plan} />))}
                            {plans.filter((plan) => plan.chapter.id === "themes").map((plan) => (
                                <Swatches key={plan.chapter.id} plan={plan} />
                            ))}
                            <Subtitle />
                        </div>
                        <BottomBar />
                    </div>
                </div>
                <main>
                    {chapters.map((chapter) => (
                        <ChapterSection key={chapter.id} chapter={chapter} />
                    ))}
                </main>
            </div>
        </FilmContext.Provider>
    );
}
