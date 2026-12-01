"use client";

// The tour: one app, live in a frame, that stays on screen from the top of the landing page to its end.
// The page moves in steps: one scroll (a wheel, a swipe, an arrow key) goes to the next beat and no further, however hard
// it was. The camera then travels there in its own time (zoom, pan, a lens), a pointer goes and clicks, and the beat puts
// the app in a state. A scroll never scrubs the animation: it only says "next" or "back".
// A variant of the page only says where the app sits on screen (a TourLayout) and draws the text around it.
//
// How it holds together:
//   - Each chapter is a tall <Chapter> section. Its beats sit at fractions of its pinned scroll.
//   - The page's scroll position is still what everything reads (the camera, each variant's text), but only the engine
//     moves it, from one beat's place to the next, in time. Between two beats the camera holds, then travels.
//   - Crossing a beat moves the pointer (in time, not scroll), then asks the app for the beat's state (a Shot).
//     States are merged from the chapter's first beat, so a jump or a scroll back lands right.
//   - A beat with `word` frames one small thing of the app (a button, a key) into a hole of the headline.

import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode } from "react";
import { motionValue, type MotionValue } from "framer-motion";
import { AgentMark } from "./parts";
import { ONCE, type Demo, type Shot } from "./shot";

/** The app's own size inside the frame. The camera scales it; it never reflows. */
export const APP = { w: 1512, h: 945 };

export type Rect = { x: number; y: number; w: number; h: number };

export type Beat = {
    /** Where in the chapter's pinned scroll, 0 to 1. The first beat of a chapter is at 0. */
    at: number;
    /** The part of the app to frame: a selector in the app (see `find`). Left out: the whole window. */
    focus?: string;
    /** App pixels kept around the focus. */
    pad?: number;
    /** Frame the focus into the hole of the chapter's headline (`<WordSlot>`), cut out of the app. */
    word?: boolean;
    /** How long the camera rests here before it leaves for the next beat, as a part of the way, 0 to 0.9. */
    hold?: number;
    /** Where the pointer goes: a selector in the app. It then clicks, and only then the shot lands. */
    cursor?: string;
    /** Really click what the pointer is on, for a control no Shot field covers. Only on the way down. */
    press?: boolean;
    /** Text typed after the click, letter by letter, into an input of the app. */
    type?: { into: string; text: string };
    /** The state of the app from this beat on, merged over the beats before it in the chapter. */
    shot?: Shot;
    /** A short caption a variant may show while this beat is in front. */
    note?: string;
    /** False: the rest of the app does not dim around the focus, even in a variant that dims. */
    spot?: boolean;
};

export type Chapter = {
    id: string;
    /** One or two words, for a list of chapters. */
    nav: string;
    /** The headline. `{word}` is the hole that a piece of the app fills. `\n` is a line break a variant may honor. */
    title: string;
    /** What stands in the hole until the app is there, and for screen readers. */
    word?: string;
    /** When the piece of the app is an agent's face, not a word: the agent's id. The hole then shows the same pixel mark. */
    wordMark?: string;
    body: string;
    /** Short facts, each a few words. */
    points?: string[];
    /** Height of the chapter, in screens. One of them is the way to the next chapter. */
    screens: number;
    beats: Beat[];
    /** An affectUI block that goes with the chapter: see blocks.tsx. */
    block?: string;
};

export type FrameContext = {
    chapter: Chapter;
    index: number;
    beat: Beat;
    beatIndex: number;
    /** The part of the app the beat frames, in the app's own pixels (the whole window is 1512 by 945). */
    part: Rect;
    /** True when the beat names a focus and it was found: `part` is then a piece of the window. */
    focused: boolean;
    vw: number;
    vh: number;
    /** Under 820 px wide: a phone or a narrow window. */
    narrow: boolean;
};

export type Framing = {
    /** Where on screen the framed part of the app goes. It is fitted inside (contain), unless `scale` is set. */
    rect: Rect;
    /** A fixed zoom instead of the fit: 1 is the app at its own size, where its 13 px text is 13 px. */
    scale?: number;
    /** Never zoom past this when fitting (a small button would otherwise fill the screen). */
    maxScale?: number;
    /** Which point of the part lands on the same point of `rect`: [0.5, 0.5] centers (the default), [0, 0] pins the top left corners together. */
    anchor?: [number, number];
    /** Slide the app so its window covers `rect` wherever it is large enough to: no empty band inside the frame beside a part that sits at the window's edge. */
    cover?: boolean;
    /** What of the app stays visible: "window" all of it (it may run off the screen), "rect" only what is inside `rect`, or a rect of the screen. */
    clip?: "window" | "rect" | Rect;
    /** The corner radius on screen, in px. */
    radius?: number;
};

export type TourLayout = {
    /** Where the app sits for a beat. Called every frame: keep it cheap and pure. */
    frame: (context: FrameContext) => Framing;
    /** Where the app sits when the visitor takes the controls. */
    free: (size: { vw: number; vh: number; narrow: boolean }) => Framing;
    /** The shadow under the app: a CSS box-shadow. */
    shadow?: string;
    /** A line around the app: a CSS box-shadow, inset or not. */
    edge?: string;
    /** How much the rest of the app dims around the part a beat frames, 0 (not at all, the default) to 1. */
    spotlight?: number;
    /**
     * An opening that plays, then clears by itself: once the page has landed on a chapter's first beat, it waits `after` ms,
     * then drifts `screens` further and rests there. For a title card that lies over the app and must lift without a second scroll.
     */
    settle?: (chapter: Chapter, index: number) => { screens: number; after: number } | null;
};

type Tour = {
    chapters: Chapter[];
    /** Screens scrolled since the chapter's top reached the top of the screen. Negative while it comes in. */
    t: (id: string) => MotionValue<number>;
    /** 0 to 1 through the chapter's pinned scroll. */
    p: (id: string) => MotionValue<number>;
    /** 0 to 1 through the whole page. */
    page: MotionValue<number>;
    /** Where on screen the part a beat frames is right now (its `focus`), or null when the beat frames the whole window. For a callout line, a label beside it. */
    focus: MotionValue<Rect | null>;
    /** Where on screen the app shows right now: the rounded opening it is cut to. */
    shown: MotionValue<Rect>;
    /** The chapter and the beat in front. */
    active: { chapter: string; beat: number };
    /** The app has loaded. */
    ready: boolean;
    /** The visitor drives the app: the tour waits. */
    free: boolean;
    setFree: (free: boolean) => void;
    jumpTo: (id: string) => void;
    register: (id: string, element: HTMLElement | null) => void;
    setLayout: (layout: TourLayout) => void;
    scroller: React.RefObject<HTMLDivElement | null>;
};

const TourContext = createContext<Tour | null>(null);

export function useTour(): Tour {
    const tour = useContext(TourContext);
    if (!tour) throw new Error("useTour must be used inside TourProvider");
    return tour;
}

/** A variant hands its layout to the tour. Give it a stable object (module level, or useMemo). */
export function useTourLayout(layout: TourLayout) {
    const { setLayout } = useTour();
    useEffect(() => setLayout(layout), [layout, setLayout]);
}

// Geometry ---------------------------------------------------------------------------------------

const clamp = (value: number, low = 0, high = 1) => Math.min(high, Math.max(low, value));
const lerp = (from: number, to: number, t: number) => from + (to - from) * t;
const ease = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);
const mixRect = (a: Rect, b: Rect, t: number): Rect => ({ x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t), w: lerp(a.w, b.w, t), h: lerp(a.h, b.h, t) });

type Cam = { s: number; tx: number; ty: number; clip: Rect; radius: number; /** The part to light, in the app's pixels, and how much. */ spot: Rect | null; light: number };

/** A part of the app placed in a screen rect. */
function camFor(part: Rect, framing: Framing): Cam {
    const { rect } = framing;
    const [ax, ay] = framing.anchor ?? [0.5, 0.5];
    const s = Math.max(0.01, framing.scale ?? Math.min(rect.w / part.w, rect.h / part.h, framing.maxScale ?? Infinity));
    let tx = rect.x + rect.w * ax - s * (part.x + part.w * ax);
    let ty = rect.y + rect.h * ay - s * (part.y + part.h * ay);
    if (framing.cover) {
        if (s * APP.w >= rect.w) tx = clamp(tx, rect.x + rect.w - s * APP.w, rect.x);
        if (s * APP.h >= rect.h) ty = clamp(ty, rect.y + rect.h - s * APP.h, rect.y);
    }
    const windowRect = { x: tx, y: ty, w: s * APP.w, h: s * APP.h };
    const clip = framing.clip === "rect" ? rect : typeof framing.clip === "object" ? framing.clip : windowRect;
    return { s, tx, ty, clip, radius: framing.radius ?? 12, spot: null, light: 0 };
}

/** Between two cameras. The scale moves evenly to the eye, and every point of the app travels on a straight line. */
function mixCam(a: Cam, b: Cam, t: number): Cam {
    if (t <= 0) return a;
    if (t >= 1) return b;
    const s = Math.exp(lerp(Math.log(a.s), Math.log(b.s), t));
    const w = Math.abs(b.s - a.s) < 1e-4 ? t : (s - a.s) / (b.s - a.s);
    const spot = a.spot && b.spot ? mixRect(a.spot, b.spot, t) : (a.spot ?? b.spot);
    return { s, tx: lerp(a.tx, b.tx, w), ty: lerp(a.ty, b.ty, w), clip: mixRect(a.clip, b.clip, w), radius: lerp(a.radius, b.radius, w), spot, light: lerp(a.light, b.light, t) };
}

// Finding things in the app ------------------------------------------------------------------------

/**
 * A selector in the app's document:
 *   "css"            any CSS selector
 *   "text=Allow"     the button, tab or link with exactly this text ("text^=Index" for one that starts with it)
 *   "A ^ B"          the closest ancestor B of A, e.g. "[data-demo='panel-changes'] ^ .dv-groupview" for a whole group of tabs
 * The first match that is on screen (not zero-sized) wins.
 */
function find(doc: Document, selector: string): HTMLElement | null {
    const [inner, outer] = selector.split(" ^ ");
    let found: HTMLElement | null = null;
    if (inner.startsWith("text=") || inner.startsWith("text^=")) {
        const starts = inner.startsWith("text^=");
        const text = inner.slice(starts ? 6 : 5);
        for (const element of doc.querySelectorAll<HTMLElement>("button, [role='tab'], [role='menuitem'], [role='option'], a")) {
            const own = element.textContent?.trim() ?? "";
            if ((starts ? own.startsWith(text) : own === text) && element.offsetWidth > 0) {
                found = element;
                break;
            }
        }
    } else {
        for (const element of doc.querySelectorAll<HTMLElement>(inner)) {
            if (element.offsetWidth > 0 || element.getClientRects().length > 0) {
                found = element;
                break;
            }
        }
    }
    return found && outer ? found.closest<HTMLElement>(outer) : found;
}

const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

// The provider: the page's scroll, the app in its frame, the camera and the pointer -------------------------------

export function TourProvider({ chapters, children }: { chapters: Chapter[]; children: ReactNode }) {
    const scroller = useRef<HTMLDivElement>(null);
    const frame = useRef<HTMLIFrameElement>(null);
    const world = useRef<HTMLDivElement>(null);
    const plate = useRef<HTMLDivElement>(null);
    const pointer = useRef<HTMLDivElement>(null);
    const ripple = useRef<HTMLDivElement>(null);
    const ring = useRef<HTMLDivElement>(null);
    const layer = useRef<HTMLDivElement>(null);
    const dim = useRef<HTMLDivElement>(null);
    const hole = useRef<HTMLDivElement>(null);

    const [ready, setReady] = useState(false);
    const [free, setFreeState] = useState(false);
    const [active, setActive] = useState({ chapter: chapters[0]?.id ?? "", beat: 0 });

    const values = useMemo(() => {
        const t = new Map<string, MotionValue<number>>();
        const p = new Map<string, MotionValue<number>>();
        for (const chapter of chapters) {
            t.set(chapter.id, motionValue(-1));
            p.set(chapter.id, motionValue(0));
        }
        return { t, p, page: motionValue(0), focus: motionValue<Rect | null>(null), shown: motionValue<Rect>({ x: 0, y: 0, w: 0, h: 0 }) };
    }, [chapters]);

    // Everything the frame loop reads, kept out of React so a scroll never renders.
    const state = useRef({
        layout: null as TourLayout | null,
        elements: new Map<string, HTMLElement>(),
        free: false,
        /** Until when the camera glides instead of jumping: after the controls change hands, and when a framed thing appears or moves in the app. */
        glideUntil: 0,
        rects: new Map<string, Rect>(),
        cam: null as Cam | null,
        smooth: -1,
        key: -1,
        fired: null as { chapter: number; beat: number } | null,
        action: 0,
        timer: 0 as ReturnType<typeof setTimeout> | 0,
        /** The scroll position of every stop, in order: one for each beat, and the foot of the page. */
        stops: [] as number[],
        /** The first stop of each chapter. */
        stopOf: new Map<string, number>(),
        /** The stop in front. */
        stop: 0,
        /** The way to a stop, while the page travels there. */
        travel: null as null | { from: number; to: number; start: number; duration: number; /** The drift after a chapter's opening, not a step. */ drift?: boolean },
        settleTimer: 0 as ReturnType<typeof setTimeout> | 0,
        /** The last wheel event, to tell a new push from the tail of the one before. */
        wheel: { time: 0, abs: 0, sign: 0 },
        cursor: { x: APP.w * 0.6, y: APP.h * 0.58, alpha: 0, press: 0, move: null as null | { fromX: number; fromY: number; target: string; start: number; duration: number; done: () => void } },
        ringFor: null as null | { selector: string; until: number },
    });

    const register = useCallback((id: string, element: HTMLElement | null) => {
        if (element) state.current.elements.set(id, element);
        else state.current.elements.delete(id);
    }, []);
    const setLayout = useCallback((layout: TourLayout) => {
        state.current.layout = layout;
    }, []);

    const demo = () => (frame.current?.contentWindow as (Window & { __demo?: Demo }) | null | undefined)?.__demo;
    const appDoc = () => {
        try {
            return frame.current?.contentDocument ?? null;
        } catch {
            return null;
        }
    };

    const setFree = useCallback((next: boolean) => {
        state.current.free = next;
        state.current.glideUntil = performance.now() + 700;
        const inside = demo();
        if (inside) inside.free = next;
        setFreeState(next);
    }, []);

    /** Travels to a stop, in time. The page never moves any other way. */
    const go = useCallback((index: number) => {
        const now = state.current;
        const box = scroller.current;
        if (!box || !now.stops.length) return;
        const next = clamp(index, 0, now.stops.length - 1);
        const to = now.stops[next];
        const from = box.scrollTop;
        clearTimeout(now.settleTimer);
        const screens = Math.abs(to - from) / Math.max(1, box.clientHeight);
        now.stop = next;
        if (screens < 0.005) return;
        if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
            now.travel = null;
            box.scrollTop = to;
            return;
        }
        now.travel = { from, to, start: performance.now(), duration: clamp(640 + screens * 360, 760, 1300) };
    }, []);

    const jumpTo = useCallback((id: string) => {
        const index = state.current.stopOf.get(id);
        if (index !== undefined) go(index);
    }, [go]);

    // The app is ready when its bridge answers.
    useEffect(() => {
        const poll = setInterval(() => {
            if (demo()) {
                setReady(true);
                clearInterval(poll);
            }
        }, 150);
        return () => clearInterval(poll);
    }, []);

    // One scroll, one step. A wheel, a swipe or a key only says "next" or "back"; the page then travels by itself.
    useEffect(() => {
        const host = window as Window & { __landingWheel?: (dy: number) => void; __landingStep?: (direction: number) => void };
        const now = state.current;

        const step = (direction: number) => {
            if (now.free) return;
            // On the way already: only a turn back is heard, so a long push never skips a beat.
            if (now.travel && !now.travel.drift && Math.sign(now.travel.to - now.travel.from) === direction) return;
            go(now.stop + direction);
        };

        /** A wheel event. A trackpad sends dozens for one push, then a fading tail: only the start of a push counts. */
        const wheel = (dy: number) => {
            if (Math.abs(dy) < 2) return;
            const time = performance.now();
            const abs = Math.abs(dy);
            const sign = Math.sign(dy);
            const last = now.wheel;
            // New: after a pause, in the other direction, or growing again (a tail only fades).
            const fresh = time - last.time > 160 || sign !== last.sign || abs > last.abs + 10;
            now.wheel = { time, abs, sign };
            if (fresh) step(sign);
        };

        /** A thing under the pointer that scrolls by itself (a menu, a list in a block) keeps its wheel and its swipe. */
        const scrollsItself = (target: EventTarget | null) => {
            const box = scroller.current;
            for (let node = target as HTMLElement | null; node && node !== box && node !== document.body; node = node.parentElement) {
                if (!(node instanceof HTMLElement)) continue;
                if (/(auto|scroll)/.test(getComputedStyle(node).overflowY) && node.scrollHeight > node.clientHeight + 1) return true;
            }
            return false;
        };

        const onWheel = (event: WheelEvent) => {
            if (event.ctrlKey || Math.abs(event.deltaX) > Math.abs(event.deltaY) || scrollsItself(event.target)) return;
            wheel(event.deltaMode === 1 ? event.deltaY * 16 : event.deltaY);
        };

        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape" && now.free) return setFree(false);
            if (now.free || event.metaKey || event.ctrlKey || event.altKey) return;
            const target = event.target as HTMLElement | null;
            const typing = target?.closest("input, textarea, select, [contenteditable='true']");
            const control = target?.closest("button, a, [role='radiogroup'], [role='listbox'], [role='menu']");
            if (typing) return;
            const key = event.key;
            const direction = key === "ArrowDown" || key === "PageDown" || (key === " " && !event.shiftKey) ? 1 : key === "ArrowUp" || key === "PageUp" || (key === " " && event.shiftKey) ? -1 : 0;
            if (direction && !(control && (key === " " || key.startsWith("Arrow")))) {
                event.preventDefault();
                step(direction);
            } else if (key === "Home" || key === "End") {
                event.preventDefault();
                go(key === "Home" ? 0 : now.stops.length - 1);
            }
        };

        // A swipe: one step when the finger has gone far enough, and no more until it lifts.
        let touch: { x: number; y: number } | null = null;
        const onTouchStart = (event: TouchEvent) => {
            touch = event.touches.length === 1 && !scrollsItself(event.target) ? { x: event.touches[0].clientX, y: event.touches[0].clientY } : null;
        };
        const onTouchMove = (event: TouchEvent) => {
            if (!touch) return;
            const dx = event.touches[0].clientX - touch.x;
            const dy = event.touches[0].clientY - touch.y;
            if (Math.abs(dy) < 44 || Math.abs(dy) < Math.abs(dx) * 1.2) return;
            touch = null;
            step(dy < 0 ? 1 : -1);
        };

        host.__landingWheel = wheel;
        host.__landingStep = step;
        window.addEventListener("keydown", onKey);
        window.addEventListener("wheel", onWheel, { passive: true });
        window.addEventListener("touchstart", onTouchStart, { passive: true });
        window.addEventListener("touchmove", onTouchMove, { passive: true });
        return () => {
            host.__landingWheel = undefined;
            host.__landingStep = undefined;
            window.removeEventListener("keydown", onKey);
            window.removeEventListener("wheel", onWheel);
            window.removeEventListener("touchstart", onTouchStart);
            window.removeEventListener("touchmove", onTouchMove);
        };
    }, [setFree, go]);

    useEffect(() => {
        if (!ready) return;
        const now = state.current;
        const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
        let raf = 0;
        let last = performance.now();
        let measured = 0;
        let keys: { y: number; chapter: number; beat: number }[] = [];
        let size = { vw: 0, vh: 0, total: 0 };
        let tops: { top: number; height: number }[] = [];

        const measure = () => {
            const box = scroller.current;
            if (!box) return;
            const origin = box.getBoundingClientRect().top - box.scrollTop;
            size = { vw: box.clientWidth, vh: box.clientHeight, total: box.scrollHeight };
            tops = chapters.map((chapter) => {
                const element = now.elements.get(chapter.id);
                if (!element) return { top: -1, height: 0 };
                return { top: element.getBoundingClientRect().top - origin, height: element.offsetHeight };
            });
            keys = [];
            chapters.forEach((chapter, index) => {
                if (tops[index].top < 0) return;
                const pinned = Math.max(1, tops[index].height - size.vh);
                chapter.beats.forEach((beat, beatIndex) => keys.push({ y: tops[index].top + beat.at * pinned, chapter: index, beat: beatIndex }));
            });
            keys.sort((a, b) => a.y - b.y);
            // The stops: each beat's place (a hair past it, so the beat counts as reached), and the foot of the page when it lies further.
            const held = now.stops[now.stop];
            const resting = !now.travel && held !== undefined && Math.abs(box.scrollTop - held) < 2;
            const stops = keys.map((key) => Math.ceil(key.y) + 1);
            const foot = size.total - size.vh;
            if (stops.length && foot > stops[stops.length - 1] + 40) stops.push(foot);
            now.stops = stops;
            now.stopOf = new Map();
            keys.forEach((key, index) => {
                if (!now.stopOf.has(chapters[key.chapter].id)) now.stopOf.set(chapters[key.chapter].id, index);
            });
            // The window changed size while the page rested on a stop: it stays on that stop.
            if (resting && stops[now.stop] !== undefined && Math.abs(stops[now.stop] - box.scrollTop) > 1) box.scrollTop = stops[now.stop];
        };

        const rectOf = (selector: string): Rect | null => {
            const doc = appDoc();
            const element = doc ? find(doc, selector) : null;
            if (element) {
                const box = element.getBoundingClientRect();
                if (box.width > 0 && box.height > 0) {
                    const rect = { x: box.left, y: box.top, w: box.width, h: box.height };
                    const before = now.rects.get(selector);
                    // It was not there a frame ago (a window just opened), or it jumped (a list grew above it): the camera glides to it.
                    if (!before || Math.abs(before.x - rect.x) + Math.abs(before.y - rect.y) + Math.abs(before.w - rect.w) + Math.abs(before.h - rect.h) > 60) now.glideUntil = performance.now() + 650;
                    now.rects.set(selector, rect);
                    return rect;
                }
            }
            return now.rects.get(selector) ?? null;
        };

        const camOf = (key: { chapter: number; beat: number }): Cam => {
            const chapter = chapters[key.chapter];
            const beat = chapter.beats[key.beat];
            const layout = now.layout!;
            const narrow = size.vw < 820;
            const found = beat.focus ? rectOf(beat.focus) : null;
            let part: Rect = { x: 0, y: 0, w: APP.w, h: APP.h };
            if (found) {
                const pad = beat.word ? 0 : (beat.pad ?? 16);
                const x = Math.max(0, found.x - pad);
                const y = Math.max(0, found.y - pad);
                part = { x, y, w: Math.min(APP.w, found.x + found.w + pad) - x, h: Math.min(APP.h, found.y + found.h + pad) - y };
            }
            if (beat.word && found) {
                const slot = scroller.current?.querySelector<HTMLElement>(`[data-word-slot="${chapter.id}"]`);
                if (slot && slot.offsetWidth > 0) {
                    const box = slot.getBoundingClientRect();
                    const radius = parseFloat(getComputedStyle(slot).borderTopLeftRadius) || box.height * 0.22;
                    return camFor(part, { rect: { x: box.left, y: box.top, w: box.width, h: box.height }, clip: "rect", radius });
                }
            }
            const cam = camFor(part, layout.frame({ chapter, index: key.chapter, beat, beatIndex: key.beat, part, focused: !!found, vw: size.vw, vh: size.vh, narrow }));
            if (found && beat.spot !== false && (layout.spotlight ?? 0) > 0) {
                cam.spot = { x: found.x - 6, y: found.y - 6, w: found.w + 12, h: found.h + 12 };
                cam.light = layout.spotlight ?? 0;
            }
            return cam;
        };

        /** The page landed on a chapter's first beat, and the look's opening there clears by itself: after a moment, drift on. */
        const settle = (index: number) => {
            clearTimeout(now.settleTimer);
            const key = keys[index];
            const plan = key && key.beat === 0 ? now.layout?.settle?.(chapters[key.chapter], key.chapter) : null;
            if (!plan) return;
            now.settleTimer = setTimeout(() => {
                const box = scroller.current;
                if (!box || now.travel || now.free || now.stop !== index || Math.abs(box.scrollTop - now.stops[index]) > 3) return;
                const to = Math.min(now.stops[index] + plan.screens * size.vh, (now.stops[index + 1] ?? Infinity) - 4);
                if (reduce) box.scrollTop = to;
                else now.travel = { from: box.scrollTop, to, start: performance.now(), duration: 900, drift: true };
            }, plan.after);
        };

        const mergedShot = (chapter: number, upTo: number): Shot => Object.assign({}, ...chapters[chapter].beats.slice(0, upTo + 1).map((beat) => beat.shot ?? {}));

        /** The pointer goes to a thing of the app, in time. Resolves when it is there. */
        const moveTo = (selector: string) =>
            new Promise<void>((resolve) => {
                const target = rectOf(selector);
                const cursor = now.cursor;
                if (!target) return resolve();
                const distance = Math.hypot(target.x + target.w / 2 - cursor.x, target.y + target.h / 2 - cursor.y);
                cursor.move = { fromX: cursor.x, fromY: cursor.y, target: selector, start: performance.now(), duration: clamp(distance * 0.9, 380, 900), done: resolve };
            });

        const typeInto = async (selector: string, text: string, live: () => boolean, instant: boolean) => {
            const doc = appDoc();
            const element = doc ? (find(doc, selector) as HTMLInputElement | HTMLTextAreaElement | null) : null;
            const view = doc?.defaultView as (Window & typeof globalThis) | null | undefined;
            if (!element || !view) return;
            const proto = element.tagName === "TEXTAREA" ? view.HTMLTextAreaElement.prototype : view.HTMLInputElement.prototype;
            const setter = Object.getOwnPropertyDescriptor(proto, "value")?.set;
            if (!setter) return;
            const write = (value: string) => {
                setter.call(element, value);
                element.dispatchEvent(new view.Event("input", { bubbles: true }));
            };
            if (instant) return write(text);
            for (let index = 1; index <= text.length && live(); index++) {
                write(text.slice(0, index));
                await sleep(34 + ((index * 37) % 5) * 9);
            }
        };

        /** A beat came in front: the pointer plays, then the app takes the beat's state. */
        const fire = async (key: { chapter: number; beat: number }, forward: boolean) => {
            const inside = demo();
            if (!inside) return;
            const mine = ++now.action;
            const live = () => mine === now.action && !now.free;
            const before = now.fired;
            now.fired = key;
            const chapter = chapters[key.chapter];
            const beat = chapter.beats[key.beat];
            const sameChapter = before?.chapter === key.chapter;
            // "fresh" and "layout" happen once: on the way into the chapter, or at the beat that asks for them on the way down.
            const once = (shot: Shot, from: Shot): Shot => {
                const next: Record<string, unknown> = { ...shot };
                for (const field of ONCE) {
                    if (from[field]) next[field] = from[field];
                    else delete next[field];
                }
                return next as Shot;
            };
            const merged = mergedShot(key.chapter, key.beat);
            const crossed: Shot = sameChapter ? (forward ? Object.assign({}, ...chapter.beats.slice((before?.beat ?? -1) + 1, key.beat + 1).map((item) => item.shot ?? {})) : {}) : merged;
            let full = once(merged, crossed);
            setActive({ chapter: chapter.id, beat: key.beat });

            const plays = beat.cursor && forward && !reduce;
            if (!plays) {
                await inside.apply(full);
                if (beat.cursor) {
                    const rect = rectOf(beat.cursor);
                    if (rect) Object.assign(now.cursor, { x: rect.x + rect.w * 0.6, y: rect.y + rect.h * 0.6, move: null });
                }
                if (beat.type && live()) await typeInto(beat.type.into, beat.type.text, live, true);
                return;
            }
            // Landing in the middle of a chapter: the state before the click first, so the pointer finds its target.
            if (!sameChapter && key.beat > 0) {
                await inside.apply(mergedShot(key.chapter, key.beat - 1));
                full = once(merged, beat.shot ?? {});
            }
            if (!live()) return;
            await sleep(120);
            await moveTo(beat.cursor!);
            if (!live()) return;
            now.ringFor = { selector: beat.cursor!, until: performance.now() + 1100 };
            now.cursor.press = performance.now();
            const dot = ripple.current;
            if (dot) {
                dot.classList.remove("tour-ripple");
                void dot.offsetWidth;
                dot.classList.add("tour-ripple");
            }
            await sleep(140);
            if (!live()) return;
            if (beat.press) {
                const doc = appDoc();
                (doc ? find(doc, beat.cursor!) : null)?.click();
            }
            await inside.apply(full);
            if (beat.type && live()) {
                await sleep(260);
                await typeInto(beat.type.into, beat.type.text, live, false);
            }
        };

        const tick = (time: number) => {
            raf = requestAnimationFrame(tick);
            const box = scroller.current;
            const layout = now.layout;
            if (!box || !layout || !world.current) return;
            if (time - measured > 400 || box.clientWidth !== size.vw || box.clientHeight !== size.vh) {
                measure();
                measured = time;
            }
            if (!keys.length) return;
            const dt = Math.min(64, time - last);
            last = time;
            // On the way to a stop: quick off the mark, soft on arrival.
            if (now.travel) {
                const { from, to, start, duration } = now.travel;
                const u = clamp((time - start) / duration);
                box.scrollTop = lerp(from, to, 1 - Math.pow(1 - u, 3));
                if (u >= 1) {
                    const landed = !now.travel.drift;
                    box.scrollTop = to;
                    now.travel = null;
                    if (landed) settle(now.stop);
                }
            } else if (now.stops.length && Math.abs(box.scrollTop - now.stops[now.stop]) > 2) {
                // Something else placed the page (a link to a chapter, a test): the stop in front is the last one passed.
                let index = 0;
                while (index + 1 < now.stops.length && now.stops[index + 1] <= box.scrollTop + 2) index++;
                now.stop = index;
            }
            const y = box.scrollTop;
            now.smooth = reduce || now.smooth < 0 || Math.abs(y - now.smooth) < 0.4 ? y : now.smooth + (y - now.smooth) * (1 - Math.exp(-dt / 95));
            const at = now.smooth;

            chapters.forEach((chapter, index) => {
                const { top, height } = tops[index];
                if (top < 0) return;
                values.t.get(chapter.id)?.set((at - top) / size.vh);
                values.p.get(chapter.id)?.set(clamp((at - top) / Math.max(1, height - size.vh)));
            });
            values.page.set(clamp(at / Math.max(1, size.total - size.vh)));

            let k = 0;
            while (k + 1 < keys.length && keys[k + 1].y <= at + 1) k++;
            const here = keys[k];
            const next = keys[k + 1];
            const narrow = size.vw < 820;

            // The camera.
            let target: Cam;
            if (now.free) {
                target = camFor({ x: 0, y: 0, w: APP.w, h: APP.h }, layout.free({ vw: size.vw, vh: size.vh, narrow }));
                if (now.cam?.spot) Object.assign(target, { spot: now.cam.spot, light: 0 });
            } else if (next) {
                const hold = chapters[here.chapter].beats[here.beat].hold ?? 0.32;
                const raw = clamp((at - here.y) / Math.max(1, next.y - here.y));
                target = mixCam(camOf(here), camOf(next), ease(clamp((raw - hold) / (1 - hold))));
            } else {
                target = camOf(here);
            }
            // A change that is not the scroll's (the controls change hands, a window opens in the app) glides; the scroll itself is already smooth.
            const gliding = time < now.glideUntil && now.cam;
            const cam = gliding ? mixCam(now.cam!, target, 1 - Math.exp(-dt / 110)) : target;
            now.cam = cam;

            const windowRect = { x: cam.tx, y: cam.ty, w: cam.s * APP.w, h: cam.s * APP.h };
            const left = Math.max(cam.clip.x, windowRect.x);
            const top = Math.max(cam.clip.y, windowRect.y);
            const right = Math.min(cam.clip.x + cam.clip.w, windowRect.x + windowRect.w);
            const bottom = Math.min(cam.clip.y + cam.clip.h, windowRect.y + windowRect.h);
            const shown = { x: left, y: top, w: Math.max(0, right - left), h: Math.max(0, bottom - top) };
            world.current.style.transform = `translate3d(${cam.tx}px, ${cam.ty}px, 0) scale(${cam.s})`;
            world.current.style.clipPath = `inset(${(shown.y - cam.ty) / cam.s}px ${(windowRect.x + windowRect.w - shown.x - shown.w) / cam.s}px ${(windowRect.y + windowRect.h - shown.y - shown.h) / cam.s}px ${(shown.x - cam.tx) / cam.s}px round ${cam.radius / cam.s}px)`;
            if (plate.current) {
                const style = plate.current.style;
                style.transform = `translate3d(${shown.x}px, ${shown.y}px, 0)`;
                style.width = `${shown.w}px`;
                style.height = `${shown.h}px`;
                style.borderRadius = `${cam.radius}px`;
                // No heavy shadow under a word-sized cut.
                style.opacity = String(clamp((Math.min(shown.w, shown.h) - 90) / 160));
            }
            values.shown.set(shown);
            const part = !now.free && next ? (ease(clamp((clamp((at - here.y) / Math.max(1, next.y - here.y)) - 0.32) / 0.68)) < 0.5 ? here : next) : here;
            const partBeat = chapters[part.chapter].beats[part.beat];
            const partRect = !now.free && partBeat.focus && !partBeat.word ? rectOf(partBeat.focus) : null;
            values.focus.set(partRect ? { x: cam.tx + cam.s * partRect.x, y: cam.ty + cam.s * partRect.y, w: cam.s * partRect.w, h: cam.s * partRect.h } : null);
            // The rest of the app dims around the part in front.
            if (dim.current && hole.current) {
                const lit = cam.spot && cam.light > 0.004;
                dim.current.style.opacity = lit ? String(cam.light) : "0";
                if (lit && cam.spot) {
                    dim.current.style.transform = `translate3d(${shown.x}px, ${shown.y}px, 0)`;
                    dim.current.style.width = `${shown.w}px`;
                    dim.current.style.height = `${shown.h}px`;
                    dim.current.style.borderRadius = `${cam.radius}px`;
                    hole.current.style.transform = `translate3d(${cam.tx + cam.s * cam.spot.x - shown.x}px, ${cam.ty + cam.s * cam.spot.y - shown.y}px, 0)`;
                    hole.current.style.width = `${cam.s * cam.spot.w}px`;
                    hole.current.style.height = `${cam.s * cam.spot.h}px`;
                    hole.current.style.borderRadius = `${Math.min(18, 12 * cam.s)}px`;
                }
            }
            // A word slot the app sits in exactly hides its own stand-in, so no edge of it shows around the real thing.
            for (const key of next ? [here, next] : [here]) {
                if (!chapters[key.chapter].beats[key.beat].word) continue;
                const slot = box.querySelector<HTMLElement>(`[data-word-slot="${chapters[key.chapter].id}"]`);
                if (!slot) continue;
                const edge = slot.getBoundingClientRect();
                const filled = !now.free && Math.abs(edge.left - shown.x) < 3 && Math.abs(edge.top - shown.y) < 3 && Math.abs(edge.width - shown.w) < 6 && Math.abs(edge.height - shown.h) < 6;
                if (filled !== slot.hasAttribute("data-filled")) slot.toggleAttribute("data-filled", filled);
            }

            // The beat in front. A short wait, so a fast scroll does not fire every beat it flies over.
            if (k !== now.key && !now.free) {
                const forward = k > now.key;
                now.key = k;
                clearTimeout(now.timer);
                now.timer = setTimeout(() => void fire({ chapter: here.chapter, beat: here.beat }, forward), 70);
            }

            // The pointer, in the app's own space, so it rides the camera.
            const cursor = now.cursor;
            if (cursor.move) {
                const move = cursor.move;
                const rect = rectOf(move.target);
                const u = clamp((time - move.start) / move.duration);
                const e = ease(u);
                if (rect) {
                    const toX = rect.x + rect.w * 0.6;
                    const toY = rect.y + Math.min(rect.h * 0.6, rect.h - 4);
                    const arc = Math.sin(e * Math.PI) * Math.min(46, Math.hypot(toX - move.fromX, toY - move.fromY) * 0.12);
                    cursor.x = lerp(move.fromX, toX, e);
                    cursor.y = lerp(move.fromY, toY, e) - arc;
                }
                if (u >= 1) {
                    cursor.move = null;
                    move.done();
                }
            }
            const chapterHasCursor = chapters[here.chapter].beats.some((beat) => beat.cursor);
            const sx = cam.tx + cam.s * cursor.x;
            const sy = cam.ty + cam.s * cursor.y;
            const inside = sx >= shown.x - 4 && sx <= shown.x + shown.w + 4 && sy >= shown.y - 4 && sy <= shown.y + shown.h + 4;
            const wanted = chapterHasCursor && !now.free && inside && shown.w > 260 ? 1 : 0;
            cursor.alpha += (wanted - cursor.alpha) * (1 - Math.exp(-dt / 120));
            if (pointer.current) {
                const pressed = time - cursor.press < 170 ? 0.86 : 1;
                pointer.current.style.transform = `translate3d(${sx}px, ${sy}px, 0) scale(${pressed})`;
                pointer.current.style.opacity = String(cursor.alpha);
            }
            if (ripple.current) ripple.current.style.transform = `translate3d(${sx}px, ${sy}px, 0)`;
            if (ring.current) {
                const target = now.ringFor && time < now.ringFor.until ? rectOf(now.ringFor.selector) : null;
                if (target && wanted) {
                    const style = ring.current.style;
                    const grow = 5;
                    style.transform = `translate3d(${cam.tx + cam.s * target.x - grow}px, ${cam.ty + cam.s * target.y - grow}px, 0)`;
                    style.width = `${cam.s * target.w + grow * 2}px`;
                    style.height = `${cam.s * target.h + grow * 2}px`;
                    style.opacity = String(clamp((now.ringFor!.until - time) / 400));
                } else {
                    ring.current.style.opacity = "0";
                }
            }
        };
        raf = requestAnimationFrame(tick);
        return () => {
            cancelAnimationFrame(raf);
            clearTimeout(now.timer);
            clearTimeout(now.settleTimer);
            now.action++;
        };
    }, [ready, chapters, values]);

    const tour = useMemo<Tour>(
        () => ({
            chapters,
            t: (id) => values.t.get(id) ?? values.page,
            p: (id) => values.p.get(id) ?? values.page,
            page: values.page,
            focus: values.focus,
            shown: values.shown,
            active,
            ready,
            free,
            setFree,
            jumpTo,
            register,
            setLayout,
            scroller,
        }),
        [chapters, values, active, ready, free, setFree, jumpTo, register, setLayout],
    );

    const layoutNow = state.current.layout;
    return (
        <TourContext.Provider value={tour}>
            <style>{tourCss}</style>
            {/* The page's own scroller: it never scrolls by itself. The engine moves it from stop to stop. */}
            <div ref={scroller} data-tour-scroller className="h-[100dvh] overflow-hidden" style={{ overscrollBehavior: "none", touchAction: "none" }}>
                {children}
            </div>
            {/* The stage: above the page (z 20). Text that must cover the app takes a z-index over 20, the rest stays under.
                It clips instead of hiding its overflow: a focus inside the app must never scroll the stage sideways. */}
            <div ref={layer} aria-hidden={!free} className="pointer-events-none fixed inset-0 z-20 overflow-clip transition-opacity duration-700" style={{ opacity: ready ? 1 : 0 }}>
                <div ref={plate} className="absolute left-0 top-0" style={{ background: "var(--theme-window, #161615)", boxShadow: [layoutNow?.edge, layoutNow?.shadow ?? "0 40px 120px -30px rgba(0,0,0,0.75)"].filter(Boolean).join(", ") }} data-tour-plate />
                <div ref={world} className="absolute left-0 top-0 origin-top-left" style={{ width: APP.w, height: APP.h }}>
                    <iframe ref={frame} src="/landing/app" title="Bastion, live" width={APP.w} height={APP.h} className="pointer-events-auto block border-0" style={{ width: APP.w, height: APP.h, background: "var(--theme-window, #161615)" }} tabIndex={free ? 0 : -1} />
                </div>
                <div ref={dim} className="absolute left-0 top-0 overflow-hidden opacity-0">
                    <div ref={hole} className="absolute left-0 top-0" style={{ boxShadow: "0 0 0 6000px var(--theme-window, #161615)" }} />
                </div>
                <div ref={ring} className="absolute left-0 top-0 opacity-0" style={{ borderRadius: 10, boxShadow: "0 0 0 1.5px var(--theme-accent, #d9c7a5), 0 0 0 6px color-mix(in srgb, var(--theme-accent, #d9c7a5) 18%, transparent)" }} />
                <div ref={ripple} className="absolute left-0 top-0 size-0">
                    <span className="tour-ripple-dot" />
                </div>
                <div ref={pointer} className="absolute left-0 top-0 origin-top-left opacity-0" style={{ willChange: "transform" }}>
                    <Pointer />
                </div>
            </div>
        </TourContext.Provider>
    );
}

/** The Mac's arrow. */
function Pointer() {
    return (
        <svg width="22" height="26" viewBox="0 0 22 26" fill="none" style={{ filter: "drop-shadow(0 3px 5px rgba(0,0,0,0.45))", marginLeft: -3, marginTop: -2 }}>
            <path d="M3 2.2v19.1l5.1-4.6 3.2 7.3 3.3-1.4-3.2-7.2 6.9-.5L3 2.2Z" fill="#0b0b0c" stroke="#fff" strokeWidth="1.4" strokeLinejoin="round" />
        </svg>
    );
}

const tourCss = `
[data-word-slot][data-filled] { background: transparent !important; color: transparent !important; box-shadow: none !important; }
[data-word-slot][data-filled] > * { visibility: hidden; }
.tour-ripple-dot { position: absolute; left: -22px; top: -22px; width: 44px; height: 44px; border-radius: 999px; opacity: 0; background: color-mix(in srgb, var(--theme-accent, #d9c7a5) 30%, transparent); box-shadow: 0 0 0 1.5px color-mix(in srgb, var(--theme-accent, #d9c7a5) 70%, transparent); }
.tour-ripple .tour-ripple-dot { animation: tour-ripple 620ms cubic-bezier(0.2, 0, 0, 1); }
@keyframes tour-ripple { from { opacity: 0.9; transform: scale(0.25); } to { opacity: 0; transform: scale(1.5); } }
@media (prefers-reduced-motion: reduce) { .tour-ripple .tour-ripple-dot { animation: none; } }
`;

// What a variant builds with ----------------------------------------------------------------------------

/** One chapter: a section as tall as the chapter is long. Put a sticky child inside to pin its text. */
export function ChapterSection({ chapter, className, style, children }: { chapter: Chapter; className?: string; style?: CSSProperties; children?: ReactNode }) {
    const { register } = useTour();
    const ref = useCallback((element: HTMLElement | null) => register(chapter.id, element), [register, chapter.id]);
    return (
        <section ref={ref} id={chapter.id} data-chapter={chapter.id} aria-label={chapter.nav} className={className} style={{ height: `${chapter.screens * 100}dvh`, ...style }}>
            {children}
        </section>
    );
}

/**
 * The hole in a headline that a piece of the app fills (the real Allow button, the real ⌘P key).
 * It takes the shape of that piece, at the height of the line. Until the app is there, it shows the word.
 */
export function WordSlot({ chapter, className, style }: { chapter: Chapter; className?: string; style?: CSSProperties }) {
    const { ready, scroller } = useTour();
    const [aspect, setAspect] = useState<number | null>(null);
    const beat = chapter.beats.find((item) => item.word);
    useEffect(() => {
        if (!ready || !beat?.focus) return;
        const read = () => {
            const frame = scroller.current?.parentElement?.querySelector("iframe");
            try {
                const element = frame?.contentDocument ? find(frame.contentDocument, beat.focus!) : null;
                if (element && element.offsetHeight > 0) setAspect(element.offsetWidth / element.offsetHeight);
            } catch {
                // The frame is still loading.
            }
        };
        read();
        const again = setInterval(read, 1200);
        return () => clearInterval(again);
    }, [ready, beat, scroller]);
    if (chapter.wordMark) {
        // An agent's face: the same mark the app draws, so nothing changes when the real one leaves the hole.
        return (
            <span data-word-slot={chapter.id} className={className} style={{ display: "inline-flex", verticalAlign: "middle", borderRadius: "0.26em", ...style }}>
                <AgentMark seed={chapter.wordMark} size="0.86em" />
            </span>
        );
    }
    return (
        <span
            data-word-slot={chapter.id}
            className={className}
            style={{
                display: "inline-flex",
                alignItems: "center",
                justifyContent: "center",
                verticalAlign: "middle",
                height: "0.86em",
                aspectRatio: aspect ? String(aspect) : undefined,
                padding: aspect ? 0 : "0 0.3em",
                borderRadius: "0.2em",
                background: "var(--theme-text)",
                color: "var(--theme-window)",
                overflow: "hidden",
                ...style,
            }}
        >
            <span style={{ fontSize: "0.36em", fontWeight: 600, letterSpacing: "-0.01em", whiteSpace: "nowrap" }}>{chapter.word}</span>
        </span>
    );
}

/** The headline of a chapter, with its hole. `lines` keeps the line breaks the copy asks for. */
export function ChapterTitle({ chapter, lines = true, slotClassName }: { chapter: Chapter; lines?: boolean; slotClassName?: string }) {
    const rows = (lines ? chapter.title.split("\n") : [chapter.title.replace(/\n/g, " ")]).map((row) => row.split("{word}"));
    return (
        <>
            {rows.map((parts, row) => (
                <span key={row} style={lines ? { display: "block" } : undefined}>
                    {parts.map((part, index) => (
                        <span key={index}>
                            {index > 0 ? <WordSlot chapter={chapter} className={slotClassName} /> : null}
                            {part}
                        </span>
                    ))}
                </span>
            ))}
        </>
    );
}
