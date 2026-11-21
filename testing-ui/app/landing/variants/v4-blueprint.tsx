"use client";

// Blueprint: the app as an object on a drawing table. A fine grid lies under everything and every edge of the page sits
// on it. The sixteen chapters are a numbered index in a rail, under the maker's stamp. The app is a plate with crop marks
// and a scale that reads the camera's real zoom. The caption of the beat in front is a museum label, and a leader line
// runs from it to the part of the app it names, and follows that part as the camera moves.
//
// One system, two placements of the words: beside the plate (a column, for the chapters that look at parts of the app)
// and above it (a band of three columns, for the chapters that show the whole window, which then gets the full width).

import { AnimatePresence, easeInOut, motion, useMotionValueEvent, useReducedMotion, useTransform } from "framer-motion";
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from "react";
import { ChapterBlock } from "../blocks";
import { brand, chapters } from "../content";
import { AgentMark, ThemeSwatches, useThemeName } from "../parts";
import { APP, ChapterSection, ChapterTitle, useTour, useTourLayout, type Beat, type Chapter, type Framing, type Rect, type TourLayout } from "../tour";

// The sheet -----------------------------------------------------------------------------------------------------------

/** The pitch of the grid. Every edge of the layout is a multiple of it. */
const G = 24;
const RAIL = 7 * G;

const clamp = (value: number, low: number, high: number) => Math.min(high, Math.max(low, value));
const unit = (value: number) => clamp(value, 0, 1);
const smooth = (from: number, to: number, value: number) => {
    const u = unit((value - from) / (to - from));
    return u * u * (3 - 2 * u);
};
const easeOut = (value: number) => 1 - Math.pow(1 - value, 3);
const floorG = (value: number) => Math.floor(value / G) * G;
const roundG = (value: number) => Math.round(value / G) * G;

type Kind = "opening" | "closing" | "beside" | "above";

/** A chapter that looks at parts of the app has its words beside the plate; one that shows the whole window, above it. */
const kinds = new Map<string, Kind>(chapters.map((chapter, index) => [chapter.id, index === 0 ? "opening" : index === chapters.length - 1 ? "closing" : chapter.beats.some((beat) => beat.focus) ? "beside" : "above"]));
const kindOf = (chapter: Chapter): Kind => kinds.get(chapter.id) ?? "above";

type Sheet = {
    vw: number;
    vh: number;
    /** A phone or a small window: no rail, the words on top, the plate under them. */
    narrow: boolean;
    /** The width of the rail, 0 when there is none. */
    rail: number;
    left: number;
    right: number;
    width: number;
    top: number;
    /** The column of words beside the plate. */
    col: number;
    /** The three columns of the band above the plate: headline, body, legend. */
    a: number;
    b: number;
    c: number;
    /** The size of the opening's headline, before the face's own fit. */
    display: number;
    beside: Rect;
    above: Rect;
    opening: Rect;
    alone: Rect;
    closing: Rect;
    /** The middle of the label's first row, where its leader line starts. */
    labelY: number;
};

let lastSheet: Sheet | null = null;

/** Where everything sits for a size of the screen. The camera and the text both read it, so they cannot disagree. */
function sheetOf(vw: number, vh: number): Sheet {
    if (lastSheet && lastSheet.vw === vw && lastSheet.vh === vh) return lastSheet;
    // Too narrow for the rail and a column beside the plate (a phone, a small window): the words on top, the plate under them.
    const narrow = vw < 1100;
    let sheet: Sheet;
    if (narrow) {
        const y = Math.max(Math.round(vh * 0.45), 372);
        const plate = { x: 12, y, w: vw - 24, h: vh - y - 86 };
        const col = Math.min(vw - 32, 560);
        sheet = { vw, vh, narrow, rail: 0, left: 16, right: vw - 16, width: vw - 32, top: 62, col, a: 0, b: 0, c: 0, display: Math.min(col / 6.3, 60), beside: plate, above: plate, opening: plate, alone: { x: 12, y: 96, w: vw - 24, h: vh - 182 }, closing: plate, labelY: vh - 62 };
    } else {
        const rail = RAIL;
        const left = rail + G;
        const right = floorG(vw - 25);
        const top = 2 * G;
        const width = right - left;
        const col = roundG(clamp(vw * 0.222, 264, 384));
        const foot = floorG(vh - 56);
        const a = roundG(width * 0.357);
        const c = roundG(width * 0.25);
        const b = Math.min(width - a - c - 4 * G, 20 * G);
        const display = clamp(vw * 0.05, 44, 88);
        const x = left + col + G;
        const band = roundG(3.12 * (a / 10.8) + 14);
        const openingY = roundG(top + 2 * display + 60);
        sheet = {
            vw,
            vh,
            narrow,
            rail,
            left,
            right,
            width,
            top,
            col,
            a,
            b,
            c,
            display,
            beside: { x, y: top, w: right - x, h: foot - top },
            above: { x: left, y: top + band, w: width, h: floorG(vh - 80) - top - band },
            opening: { x: left, y: openingY, w: width, h: foot - openingY },
            alone: { x: left, y: top + G, w: width, h: vh - 2 * (top + G) },
            closing: { x: left, y: openingY, w: width, h: floorG(vh - 104) - openingY },
            labelY: vh - 72,
        };
    }
    lastSheet = sheet;
    return sheet;
}

/** The corner of the plate, from the theme's own panels. An effect keeps it in step with the theme. */
let plateRadius = 8;

/** Where the chat starts in the window's first arrangement, in the app's pixels. */
const CHAT_LEFT = 280;
/** The zoom of the whole window on a phone. */
const PHONE = 0.78;

/** The whole window: all of it when it reads at that size, else as wide as the plate and cut at its foot. */
function whole(area: Rect, narrow: boolean, anchorY: number, from = 0): Framing {
    if (Math.min(area.w / APP.w, area.h / APP.h) >= 0.6) return { rect: area, anchor: [0.5, anchorY], radius: plateRadius };
    if (narrow) {
        // A phone cannot show the window whole: it shows it at a size that reads, from a place where the text starts clean.
        return { rect: { ...area, x: area.x - from * PHONE, w: area.w + from * PHONE }, scale: PHONE, anchor: [0, 0], cover: true, clip: area, radius: plateRadius };
    }
    return { rect: area, scale: Math.max(0.6, area.w / APP.w), anchor: [0.3, 0], cover: true, clip: "rect", radius: plateRadius };
}

/** A part that starts above this line of the window, in the app's pixels, starts inside its title bar. */
const TITLE_BAR = 64;

/** A part of the window, drawn large inside the plate. A tall part hangs from the top. */
function detail(area: Rect, found: Rect, pad: number, narrow: boolean, engine: Rect = found): Framing {
    // A part that starts inside the title bar brings the whole bar along, so the plate's edge never slices it.
    const part = found.y > 0 && found.y < TITLE_BAR ? { ...found, y: 0, h: found.h + found.y } : found;
    const fit = Math.min(area.w / part.w, area.h / part.h);
    let scale = narrow ? clamp(fit, 0.85, 1.25) : clamp(fit, 1.2, 1.8);
    // Too wide for the plate at that size (a window of settings): its own width, without what is around it, fills the plate.
    const own = Math.max(1, part.w - 2 * pad);
    if (!narrow && own * scale > area.w - 16) scale = clamp((area.w - 16) / own, 0.86, scale);
    // A tall part that is nearly as wide as the plate takes its whole width, so no sliver of its neighbours shows beside it.
    const across = (area.w - (pad > 0 ? 16 : 0)) / own;
    if (!narrow && part.h * scale > area.h && across <= 1.5) scale = Math.max(scale, Math.min(1.8, across));
    const tall = part.h * scale > area.h;
    // On a phone a part wider than the plate shows from its own left edge, where its text starts.
    const wide = narrow && own * scale > area.w - 24;
    if (!tall && !wide) return place(part, { rect: area, scale, cover: true, clip: "rect", radius: plateRadius }, engine);
    // A tall part hangs from the top of the plate, from its own top edge: not from the strip kept around it.
    const lift = !tall || part.y <= 0 ? 0 : -pad * scale;
    const shift = !wide || part.x <= 0 ? 0 : 12 - pad * scale;
    return place(part, { rect: { x: area.x + shift, y: area.y + lift, w: area.w - shift, h: area.h - lift }, scale, anchor: [wide ? 0 : 0.5, tall ? 0 : 0.5], cover: true, clip: area, radius: plateRadius }, engine);
}

/** The whole window, in the app's pixels. */
const WINDOW: Rect = { x: 0, y: 0, w: APP.w, h: APP.h };

/**
 * The engine frames the part a beat names (`engine`), or else the whole window. To draw another part (one the beat does
 * not name, or the named one with the title bar over it), this says where the engine's part must sit so that `part`
 * shows as `framing` asks: the engine's own placement, done here.
 */
function place(part: Rect, framing: Framing, engine: Rect): Framing {
    const { rect } = framing;
    const [ax, ay] = framing.anchor ?? [0.5, 0.5];
    const scale = framing.scale ?? Math.min(rect.w / part.w, rect.h / part.h);
    let x = rect.x + rect.w * ax - scale * (part.x + part.w * ax);
    let y = rect.y + rect.h * ay - scale * (part.y + part.h * ay);
    if (framing.cover) {
        if (scale * APP.w >= rect.w) x = clamp(x, rect.x + rect.w - scale * APP.w, rect.x);
        if (scale * APP.h >= rect.h) y = clamp(y, rect.y + rect.h - scale * APP.h, rect.y);
    }
    return { rect: { x: x + scale * engine.x, y: y + scale * engine.y, w: scale * engine.w, h: scale * engine.h }, scale, anchor: [0, 0], clip: framing.clip === "rect" ? rect : framing.clip, radius: framing.radius };
}

/** Where the command bar opens: the top middle of the window. A beat that opens it is drawn there at the app's own size, so what is typed reads. */
const COMMAND_BAR: Rect = { x: APP.w * 0.2, y: 0, w: APP.w * 0.6, h: APP.h * 0.62 };

/** The part each chapter last looked at, in the app's pixels. */
const lastPart = new Map<string, { part: Rect; pad: number; beat: number }>();

/** A beat that frames nothing, and only clicks inside the part the chapter was looking at: the camera stays on that part. */
function staysOn(beat: Beat): boolean {
    const shot = beat.shot ?? {};
    return !!beat.cursor && !beat.focus && !(shot.workspace || shot.layout || shot.maximize || shot.file || shot.settings || shot.data || shot.dashboard || shot.palette !== undefined);
}

/** The part an earlier beat of the chapter framed, read from the app when the camera has not been there yet (a jump into the middle of a chapter). */
function partBefore(chapter: Chapter, beatIndex: number): { part: Rect; pad: number } | null {
    const kept = lastPart.get(chapter.id);
    if (kept && kept.beat < beatIndex) return kept;
    for (let index = beatIndex - 1; index >= 0; index--) {
        const beat = chapter.beats[index];
        if (!beat.focus || beat.word || beat.focus.startsWith("text")) continue;
        try {
            const [inner, outer] = beat.focus.split(" ^ ");
            const found = document.querySelector<HTMLIFrameElement>("iframe[title='Pitwall, live']")?.contentDocument?.querySelector<HTMLElement>(inner);
            const box = (found && outer ? found.closest<HTMLElement>(outer) : found)?.getBoundingClientRect();
            if (!box || box.width <= 0) return null;
            const pad = beat.pad ?? 16;
            const x = Math.max(0, box.left - pad);
            const y = Math.max(0, box.top - pad);
            const part = { x, y, w: Math.min(APP.w, box.right + pad) - x, h: Math.min(APP.h, box.bottom + pad) - y };
            lastPart.set(chapter.id, { part, pad, beat: index });
            return { part, pad };
        } catch {
            return null;
        }
    }
    return null;
}

const layout: TourLayout = {
    shadow: "0 30px 70px -48px rgba(0,0,0,0.75)",
    edge: "0 0 0 1px color-mix(in srgb, var(--theme-text) 26%, transparent)",
    spotlight: 0.4,
    frame: ({ chapter, beat, beatIndex, part, focused, vw, vh }) => {
        const sheet = sheetOf(vw, vh);
        const { narrow } = sheet;
        const kind = kindOf(chapter);
        if (kind === "opening") return whole(beatIndex === 0 ? sheet.opening : sheet.alone, narrow, beatIndex === 0 ? 0 : 0.5, CHAT_LEFT);
        if (kind === "closing") return whole(sheet.closing, narrow, 0, CHAT_LEFT);
        // A page that takes the whole window (data, the dashboard): a phone shows its middle.
        if (kind === "above") return focused ? detail(sheet.above, part, beat.pad ?? 16, narrow) : whole(sheet.above, narrow, 0, Math.max(0, (APP.w - sheet.above.w / PHONE) / 2));
        if (focused) {
            if (!beat.word) lastPart.set(chapter.id, { part, pad: beat.pad ?? 16, beat: beatIndex });
            return detail(sheet.beside, part, beat.pad ?? 16, narrow);
        }
        if (beat.shot?.palette !== undefined) return narrow ? whole(sheet.beside, narrow, 0.5, COMMAND_BAR.x + 130) : detail(sheet.beside, COMMAND_BAR, 0, narrow, WINDOW);
        const kept = staysOn(beat) ? partBefore(chapter, beatIndex) : null;
        return kept ? detail(sheet.beside, kept.part, kept.pad, narrow, WINDOW) : whole(sheet.beside, narrow, 0.5, CHAT_LEFT);
    },
    free: ({ vw, vh, narrow }) => {
        if (narrow) {
            const w = vw * 2.2;
            return { rect: { x: 12, y: 72, w, h: (w * APP.h) / APP.w }, anchor: [0, 0], radius: plateRadius };
        }
        return { rect: { x: G, y: 3 * G, w: vw - 2 * G, h: vh - 3 * G - 44 }, radius: plateRadius };
    },
};

// What the parts of the page share ---------------------------------------------------------------------------------------

type Look = { sheet: Sheet; /** How much the theme's headline face is scaled so a line takes the same room in every face. */ fit: number };
const LookContext = createContext<Look | null>(null);
function useLook(): Look {
    const look = useContext(LookContext);
    if (!look) throw new Error("useLook must be used inside Blueprint");
    return look;
}

/** The size of the page, as the engine reads it. */
function useSheet(): Sheet {
    const { scroller } = useTour();
    const [size, setSize] = useState(() => ({ vw: typeof window === "undefined" ? 1512 : window.innerWidth, vh: typeof window === "undefined" ? 945 : window.innerHeight }));
    useEffect(() => {
        const box = scroller.current;
        if (!box) return;
        const read = () => setSize((before) => (before.vw === box.clientWidth && before.vh === box.clientHeight ? before : { vw: box.clientWidth, vh: box.clientHeight }));
        read();
        const observer = new ResizeObserver(read);
        observer.observe(box);
        return () => observer.disconnect();
    }, [scroller]);
    return useMemo(() => sheetOf(size.vw, size.vh), [size]);
}

const SAMPLE = "Nothing runs until you say, one click from the chat";

/**
 * A headline must hold in a narrow serif and in a monospaced face. This reads how wide the theme's headline face runs
 * and answers with a factor for its size, so a line takes about the same room whatever the face.
 */
function useFaceFit(): number {
    const theme = useThemeName();
    const [fit, setFit] = useState(1);
    useEffect(() => {
        let alive = true;
        const probe = () => {
            if (!alive) return;
            const span = document.createElement("span");
            span.textContent = SAMPLE;
            span.style.cssText = "position:absolute;left:-9999px;top:0;visibility:hidden;white-space:nowrap;font-size:100px;font-weight:500;letter-spacing:-0.03em;font-family:var(--theme-font-display)";
            document.body.append(span);
            const advance = span.getBoundingClientRect().width / SAMPLE.length / 100;
            span.remove();
            if (advance > 0) setFit(Math.round(clamp(0.43 / advance, 0.8, 1.14) * 100) / 100);
            const panel = parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--theme-panel-radius"));
            plateRadius = Number.isFinite(panel) ? clamp(panel * 0.8, 2, 12) : 8;
        };
        // The theme's variables land on <html> in an effect of their own, and a face may still be on its way.
        const first = requestAnimationFrame(probe);
        const later = [setTimeout(probe, 300), setTimeout(probe, 1200)];
        document.fonts?.addEventListener("loadingdone", probe);
        return () => {
            alive = false;
            cancelAnimationFrame(first);
            later.forEach(clearTimeout);
            document.fonts?.removeEventListener("loadingdone", probe);
        };
    }, [theme]);
    return fit;
}

const display = "font-[family-name:var(--theme-font-display)]";
/** Lifts a headline so the top of its capitals, not of its line box, sits on the grid line. */
const CAP = "-0.14em";
const focusRing = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--theme-accent)]";
const tone = {
    /** The lines of the drawing. */
    hair: "color-mix(in srgb, var(--theme-text) 34%, transparent)",
    /** Small secondary text: still 4.5 to 1 on the page. */
    quiet: "color-mix(in srgb, var(--theme-soft) 84%, var(--theme-window))",
};
/** The hole in a headline takes the corner of the theme's own buttons, so a square theme gets a square word. */
const slot = "![border-radius:min(0.2em,calc(var(--theme-button-radius)*3))]";

const button = `inline-flex h-10 items-center justify-center whitespace-nowrap px-4 text-[14px] font-medium transition-[background-color,filter,transform] duration-150 active:scale-[0.98] ${focusRing}`;

function Download({ className = "" }: { className?: string }) {
    return (
        <a href="#finale" className={`${button} hover:brightness-110 ${className}`} style={{ background: "var(--theme-text)", color: "var(--theme-window)", borderRadius: "var(--theme-button-radius)" }}>
            {brand.primary}
        </a>
    );
}

const quietButton = { background: "var(--theme-tint)", boxShadow: "inset 0 0 0 1px var(--theme-line)", borderRadius: "var(--theme-button-radius)" };

/** The points of a chapter, as the numbered legend of a drawing. */
function Legend({ points, className = "" }: { points: string[]; className?: string }) {
    return (
        <ol className={`flex flex-col gap-2.5 ${className}`}>
            {points.map((point, index) => (
                <li key={point} className="flex gap-3 text-[13px] leading-[1.45] text-[var(--theme-soft)]">
                    <span aria-hidden className="mt-px inline-grid size-[18px] flex-none place-items-center rounded-full text-[10.5px] tabular-nums text-[var(--theme-text)]" style={{ boxShadow: `inset 0 0 0 1px ${tone.hair}` }}>
                        {index + 1}
                    </span>
                    <span>{point}</span>
                </li>
            ))}
        </ol>
    );
}

/** The grid of the drawing table: fine lines, and a firmer one every fifth. */
function Grid() {
    const minor = "color-mix(in srgb, var(--theme-text) 3.4%, transparent)";
    const major = "color-mix(in srgb, var(--theme-text) 6.5%, transparent)";
    return (
        <div
            aria-hidden
            className="pointer-events-none fixed inset-0 z-0"
            style={{
                backgroundImage: `linear-gradient(to right, ${major} 1px, transparent 1px), linear-gradient(to bottom, ${major} 1px, transparent 1px), linear-gradient(to right, ${minor} 1px, transparent 1px), linear-gradient(to bottom, ${minor} 1px, transparent 1px)`,
                backgroundSize: `${5 * G}px ${5 * G}px, ${5 * G}px ${5 * G}px, ${G}px ${G}px, ${G}px ${G}px`,
            }}
        />
    );
}

// The words ------------------------------------------------------------------------------------------------------------

/** When a chapter's words come and go, in screens since its top. They are gone before the plate travels over their place. */
function presenceOf(chapter: Chapter): [number, number, number, number] {
    const last = chapter.beats[chapter.beats.length - 1];
    const lastAt = last.at * (chapter.screens - 1);
    const leaves = lastAt + (last.hold ?? 0.32) * (chapter.screens - lastAt);
    const gone = leaves + 0.26 * (chapter.screens - leaves);
    return [-0.2, -0.04, gone - 0.2, gone];
}

/** The opening: the title block of the drawing. The headline, the body with the two buttons, the legend. */
function Opening({ chapter }: { chapter: Chapter }) {
    const { p, jumpTo } = useTour();
    const { sheet, fit } = useLook();
    const progress = p(chapter.id);
    const opacity = useTransform(progress, [0.05, 0.3], [1, 0]);
    const y = useTransform(progress, [0, 0.3], [0, -24]);
    const visibility = useTransform(opacity, (value) => (value < 0.01 ? "hidden" : "visible"));
    const title = (
        <h1 className={`${display} font-medium`} style={{ fontSize: sheet.display * fit, lineHeight: 1, letterSpacing: "-0.04em", marginTop: CAP }}>
            <ChapterTitle chapter={chapter} />
        </h1>
    );
    const actions = (
        <div className="pointer-events-auto flex flex-wrap items-center gap-2.5">
            <Download />
            <button type="button" onClick={() => jumpTo(chapters[1].id)} className={`${button} text-[var(--theme-text)] hover:bg-[var(--theme-press)]`} style={quietButton}>
                {brand.secondary}
            </button>
        </div>
    );
    if (sheet.narrow) {
        return (
            <motion.div className="fixed z-10" style={{ left: sheet.left, top: sheet.top + 4, width: sheet.col, opacity, y, visibility }}>
                {title}
                <p className="mt-4 text-[15px] leading-[1.5] text-[var(--theme-soft)]" style={{ textWrap: "pretty" }}>
                    {chapter.body}
                </p>
                <div className="mt-5">{actions}</div>
            </motion.div>
        );
    }
    return (
        <motion.div className="fixed z-10 grid items-start justify-between" style={{ left: sheet.left, top: sheet.top, width: sheet.width, gridTemplateColumns: `${sheet.a}px ${sheet.b}px ${sheet.c}px`, opacity, y, visibility }}>
            {title}
            <div style={{ paddingTop: sheet.display * 0.11 }}>
                <p className="text-[clamp(15px,1.12vw,18px)] leading-[1.5] text-[var(--theme-soft)]" style={{ textWrap: "pretty" }}>
                    {chapter.body}
                </p>
                <div className="mt-5">{actions}</div>
            </div>
            {chapter.points ? (
                <div style={{ paddingTop: sheet.display * 0.11 + 2 }}>
                    <Legend points={chapter.points} />
                </div>
            ) : null}
        </motion.div>
    );
}

/** A chapter's words: a column beside the plate, or a band above it. A headline with a word of the app starts large, alone on the grid. */
function Words({ chapter }: { chapter: Chapter }) {
    const { t, p } = useTour();
    const { sheet, fit } = useLook();
    const themeName = useThemeName();
    const kind = sheet.narrow ? "beside" : kindOf(chapter);
    const time = t(chapter.id);
    const progress = p(chapter.id);
    const [comes, here, leaves, gone] = useMemo(() => presenceOf(chapter), [chapter]);
    const opacity = useTransform(time, [comes, here, leaves, gone], [0, 1, 1, 0]);
    const visibility = useTransform(opacity, (value) => (value < 0.01 ? "hidden" : "visible"));

    // The word: while the camera rests in its hole the headline stands large and alone. As the camera pulls back it
    // goes home to the top of the column, and the rest of the words come.
    const worded = chapter.beats[0]?.word === true;
    const second = chapter.beats[1]?.at ?? 0.4;
    const hold = chapter.beats[0]?.hold ?? 0.32;
    const home = useTransform(progress, [second * hold * 0.94, second * (hold + (1 - hold) * 0.52)], worded ? [0, 1] : [1, 1], { ease: easeInOut });
    const rest = useTransform(progress, [second * (hold + (1 - hold) * 0.68), second * (hold + (1 - hold) * 0.94)], worded ? [0, 1] : [1, 1]);

    // The headline's box is set in ems, so its lines break the same way at every size.
    const measure = sheet.narrow ? 9.4 : 8.4;
    const base = kind === "above" ? (sheet.a / 10.8) * fit * (chapter.title.split("\n").length > 2 ? 0.86 : 1) : Math.min(sheet.col / measure, sheet.narrow ? 42 : 99) * fit;
    const large = !worded ? base : sheet.narrow ? base * 1.24 : clamp(sheet.width * 0.075, 60, 124) * fit;
    const title = useRef<HTMLHeadingElement>(null);
    const [rows, setRows] = useState(2.08);
    useEffect(() => {
        const element = title.current;
        if (!element) return;
        const read = () => {
            const size = parseFloat(getComputedStyle(element).fontSize);
            if (!(size > 0)) return;
            const next = Math.round((element.getBoundingClientRect().height / size) * 20) / 20;
            setRows((before) => (before === next ? before : next));
        };
        read();
        const observer = new ResizeObserver(read);
        observer.observe(element);
        return () => observer.disconnect();
    }, [kind]);
    const startX = !worded || sheet.narrow ? 0 : roundG(sheet.left + (sheet.width - (measure * large) / fit) * 0.45) - sheet.left;
    const startY = !worded ? 0 : Math.max(0, sheet.vh * (sheet.narrow ? 0.38 : 0.5) - (rows * large) / 2 - sheet.top - 10);
    const fontSize = useTransform(home, (value) => large + (base - large) * value);
    const x = useTransform(home, (value) => startX * (1 - value));
    const y = useTransform(home, (value) => startY * (1 - value));

    // A phone shows the legend when the headline and the body leave it room over the plate. An estimate, on the safe side.
    const lines = (text: string, width: number, advance: number) => Math.ceil((text.length * advance) / width);
    const roomy =
        sheet.narrow &&
        chapter.id !== "themes" &&
        rows * base + 12 + lines(chapter.body, sheet.col, 6.9) * 21.75 + 16 + (chapter.points ?? []).reduce((sum, point) => sum + lines(point, sheet.col - 30, 6.4) * 19 + 10, 0) <= sheet.beside.y - sheet.top - 16;

    if (kind === "above") {
        return (
            <motion.div className="fixed z-10 grid items-start justify-between" style={{ left: sheet.left, top: sheet.top, width: sheet.width, gridTemplateColumns: `${sheet.a}px ${sheet.b}px ${sheet.c}px`, opacity, visibility }}>
                <h2 ref={title} className={`${display} font-medium`} style={{ fontSize: base, lineHeight: 1.04, letterSpacing: "-0.03em", textWrap: "balance", marginTop: CAP }}>
                    <ChapterTitle chapter={chapter} />
                </h2>
                <p className="pt-[7px] text-[14.5px] leading-[1.55] text-[var(--theme-soft)]" style={{ textWrap: "pretty" }}>
                    {chapter.body}
                </p>
                {chapter.points ? <Legend points={chapter.points} className="pt-[9px]" /> : <span />}
            </motion.div>
        );
    }
    return (
        <motion.div className="fixed z-10" style={{ left: sheet.left, top: sheet.top, width: sheet.col, opacity, visibility }}>
            <motion.h2 ref={title} className={`${display} font-medium`} style={{ fontSize, x, y, width: `${measure / fit}em`, lineHeight: 1.04, letterSpacing: "-0.03em", textWrap: "balance", marginTop: CAP }}>
                <ChapterTitle chapter={chapter} slotClassName={chapter.wordMark ? undefined : slot} />
            </motion.h2>
            <motion.div style={{ opacity: rest }}>
                <p className={`text-[14.5px] text-[var(--theme-soft)] ${sheet.narrow ? "mt-3 leading-[1.5]" : "mt-5 leading-[1.6]"}`} style={{ textWrap: "pretty" }}>
                    {chapter.body}
                </p>
                {chapter.id === "themes" ? (
                    <div className={`pointer-events-auto ${sheet.narrow ? "mt-3" : "mt-6"}`}>
                        <ThemeSwatches size={Math.floor(sheet.col / (sheet.narrow ? 14 : 8.8))} />
                        <p className={`${display} mt-4 text-[19px] leading-none tracking-[-0.01em]`}>{themeName}</p>
                    </div>
                ) : null}
                {chapter.points && (!sheet.narrow || roomy) ? <Legend points={chapter.points} className={sheet.narrow ? "mt-4" : "mt-7"} /> : null}
            </motion.div>
        </motion.div>
    );
}

/** The last chapter: the headline, and the download beside it. */
function Closing({ chapter }: { chapter: Chapter }) {
    const { t } = useTour();
    const { sheet, fit } = useLook();
    const opacity = useTransform(t(chapter.id), [-0.2, -0.04], [0, 1]);
    const visibility = useTransform(opacity, (value) => (value < 0.01 ? "hidden" : "visible"));
    const wide = sheet.a + sheet.b + 2 * G;
    const size = sheet.narrow ? Math.min(sheet.col / 9.4, 42) * fit : Math.min(sheet.display, wide / 10.4) * fit;
    const download = (
        <div className="pointer-events-auto flex flex-wrap items-center gap-x-4 gap-y-2">
            <Download />
            <span className="text-[13px] text-[var(--theme-soft)]">{brand.requirement}</span>
        </div>
    );
    if (sheet.narrow) {
        return (
            <motion.div className="fixed z-10" style={{ left: sheet.left, top: sheet.top, width: sheet.col, opacity, visibility }}>
                <h2 className={`${display} font-medium`} style={{ fontSize: size, lineHeight: 1.04, letterSpacing: "-0.03em", textWrap: "balance", marginTop: CAP }}>
                    <ChapterTitle chapter={chapter} />
                </h2>
                <p className="mb-4 mt-3 text-[14.5px] leading-[1.5] text-[var(--theme-soft)]">{chapter.body}</p>
                {download}
            </motion.div>
        );
    }
    return (
        <motion.div className="fixed z-10 grid items-start justify-between" style={{ left: sheet.left, top: sheet.top, width: sheet.width, gridTemplateColumns: `${wide}px ${sheet.c}px`, opacity, visibility }}>
            <h2 className={`${display} font-medium`} style={{ fontSize: size, lineHeight: 1, letterSpacing: "-0.04em", marginTop: CAP }}>
                <ChapterTitle chapter={chapter} />
            </h2>
            <div style={{ paddingTop: size * 0.11 }}>
                <p className="mb-5 text-[15px] leading-[1.55] text-[var(--theme-soft)]" style={{ textWrap: "pretty" }}>
                    {chapter.body}
                </p>
                {download}
            </div>
        </motion.div>
    );
}

/** The affectUI block of a chapter, as an inset view in the corner of the plate. Wide screens only; nothing shows until the block is ready. */
function Inset({ chapter }: { chapter: Chapter }) {
    const { t } = useTour();
    const pinned = chapter.screens - 1;
    const opacity = useTransform(t(chapter.id), [0.5, 0.85, pinned - 0.1, pinned + 0.15], [0, 1, 1, 0]);
    const visibility = useTransform(opacity, (value) => (value < 0.01 ? "hidden" : "visible"));
    return (
        <motion.aside className="pointer-events-auto fixed bottom-[120px] right-[72px] z-30 hidden w-[400px] max-w-[30vw] 2xl:block" style={{ opacity, visibility }}>
            <ChapterBlock id={chapter.block} />
        </motion.aside>
    );
}

/** The caption of the beat in front, set like a museum label: a small number, the sentence. Its leader line starts beside the number. */
function Label() {
    const { active, t } = useTour();
    const { sheet } = useLook();
    const reduce = useReducedMotion();
    const index = Math.max(0, chapters.findIndex((chapter) => chapter.id === active.chapter));
    const chapter = chapters[index];
    const note = chapter.beats[active.beat]?.note;
    const count = chapter.beats.slice(0, active.beat + 1).filter((beat) => beat.note).length;
    const width = sheet.narrow ? sheet.width : kindOf(chapter) === "beside" ? sheet.col : Math.min(sheet.width, 560);
    // It leaves with its chapter's words, before the plate travels to the next chapter.
    const [, , leaves, gone] = presenceOf(chapter);
    const opacity = useTransform(t(chapter.id), [leaves, gone], [1, 0]);
    return (
        <motion.div className="pointer-events-none fixed z-30" style={{ left: sheet.left, top: sheet.labelY - 8, width, opacity }}>
            <AnimatePresence mode="wait">
                {note ? (
                    <motion.div key={`${active.chapter}-${active.beat}`} initial={{ opacity: 0, y: reduce ? 0 : 4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.16 }}>
                        <div className="flex h-4 items-center text-[11.5px] tabular-nums text-[var(--theme-accent)]">
                            {index + 1}.{count}
                        </div>
                        <p className="mt-1.5 text-[14px] leading-[1.4]" style={{ textWrap: "balance" }}>
                            {note}
                        </p>
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </motion.div>
    );
}

// The drawing over the plate: crop marks, the scale, the leader line, the opening's callouts ---------------------------------

type Callout = { label: string; from: number; to: number; side: "top" | "bottom" };
/** The parts the opening names: what each one spans of the window's width, and on which edge its name sits. */
const CALLOUTS: Callout[] = [
    { label: "Workspaces", from: 0.006, to: 0.184, side: "top" },
    { label: "Chat", from: 0.189, to: 0.686, side: "top" },
    { label: "Changes", from: 0.691, to: 0.994, side: "top" },
    { label: "Terminals", from: 0.691, to: 0.994, side: "bottom" },
];
/** Is the word of this chapter on the last line of its headline? Then its dimension goes under it, else over it. */
const wordIsLast = (chapter: Chapter) => (chapter.title.split("\n").pop() ?? "").includes("{word}");

function Ring() {
    return (
        <>
            <circle r="5.5" fill="var(--theme-window)" stroke="var(--theme-accent)" strokeWidth="1.25" />
            <circle r="1.6" fill="var(--theme-accent)" />
        </>
    );
}

function Annotations() {
    const tour = useTour();
    const { sheet } = useLook();
    const reduce = useReducedMotion() ?? false;
    const { active, free, ready } = tour;
    const chapterIndex = Math.max(0, chapters.findIndex((chapter) => chapter.id === active.chapter));

    const crop = useRef<SVGPathElement>(null);
    const part = useRef<SVGGElement>(null);
    const brackets = useRef<SVGPathElement>(null);
    const leader = useRef<SVGPathElement>(null);
    const ring = useRef<SVGGElement>(null);
    const dimension = useRef<SVGPathElement>(null);
    const dimensionText = useRef<HTMLDivElement>(null);
    const plateNote = useRef<HTMLDivElement>(null);
    const scaleText = useRef<HTMLSpanElement>(null);
    const names = useRef<(HTMLDivElement | null)[]>([]);
    const drops = useRef<(SVGPathElement | null)[]>([]);
    const world = useRef<HTMLElement | null>(null);

    // What the frame loop reads, kept out of React so a scroll never renders.
    const live = useRef({ sheet, chapterIndex, beat: active.beat, free, reduce, since: 0 });
    useEffect(() => {
        const now = live.current;
        if (now.chapterIndex !== chapterIndex || now.beat !== active.beat) now.since = performance.now();
        Object.assign(now, { sheet, chapterIndex, beat: active.beat, free, reduce });
    }, [sheet, chapterIndex, active.beat, free, reduce]);

    const paint = useCallback(() => {
        const now = live.current;
        const shown = tour.shown.get();
        if (shown.w < 2) return;
        // The camera's real zoom, from the transform the engine puts on the app.
        if (!world.current?.isConnected) world.current = document.querySelector<HTMLElement>("iframe[title='Pitwall, live']")?.parentElement ?? null;
        const transform = world.current?.style.transform ?? "";
        const zoom = Number(/scale\(([^)]+)\)/.exec(transform)?.[1]) || 1;
        const time = performance.now();
        const x0 = Math.round(shown.x) - 0.5;
        const y0 = Math.round(shown.y) - 0.5;
        const x1 = Math.round(shown.x + shown.w) + 0.5;
        const y1 = Math.round(shown.y + shown.h) + 0.5;

        // The plate: crop marks at its corners, its number and its scale under it. Not around a word-sized cut.
        const framed = unit((Math.min(shown.w, shown.h) - 100) / 120);
        if (crop.current) {
            const gap = 6;
            const arm = 12;
            crop.current.setAttribute(
                "d",
                `M${x0 - gap - arm} ${y0}H${x0 - gap}M${x0} ${y0 - gap - arm}V${y0 - gap}M${x1 + gap} ${y0}H${x1 + gap + arm}M${x1} ${y0 - gap - arm}V${y0 - gap}M${x1 + gap} ${y1}H${x1 + gap + arm}M${x1} ${y1 + gap}V${y1 + gap + arm}M${x0 - gap - arm} ${y1}H${x0 - gap}M${x0} ${y1 + gap}V${y1 + gap + arm}`,
            );
            crop.current.style.opacity = String(framed);
        }
        // In the opening the plate's foot names the terminals on the right, so the note sits under the left corner. It changes sides unseen.
        const opening = 1 - smooth(1.2, 1.36, tour.t(chapters[0].id).get());
        if (plateNote.current) {
            plateNote.current.style.transform = opening > 0.5 ? `translate3d(${x0 + 13.5}px, ${y1 + 11}px, 0)` : `translate3d(${x1 - 13.5}px, ${y1 + 11}px, 0) translateX(-100%)`;
            plateNote.current.style.opacity = String(framed * Math.abs(2 * opening - 1));
        }
        if (scaleText.current) {
            const text = Math.abs(zoom - 1) < 0.005 ? "1 : 1" : `${zoom.toFixed(2)}×`;
            if (scaleText.current.textContent !== text) scaleText.current.textContent = text;
        }

        // The beat in front, and how far the scroll is on its way to the next one.
        const chapter = chapters[now.chapterIndex];
        const beat = chapter.beats[now.beat] ?? chapter.beats[0];
        const pinned = Math.max(0.001, chapter.screens - 1);
        const t = tour.t(chapter.id).get();
        const at = beat.at * pinned;
        const until = now.beat + 1 < chapter.beats.length ? chapter.beats[now.beat + 1].at * pinned : chapter.screens;
        const raw = (t - at) / Math.max(0.001, until - at);
        // The line belongs to this beat's part: it lets go before the camera turns to the next one.
        const presence = 1 - smooth(0.46, 0.62, raw);
        const drawn = now.reduce ? 1 : easeOut(unit((time - now.since - 90) / 420));

        // The part the beat frames: brackets at its corners, and the leader line from the label to its edge.
        const focus = now.free ? null : tour.focus.get();
        let partOpacity = 0;
        if (focus && presence > 0.01) {
            const pad = 9;
            const inset = 5;
            const fx0 = Math.round(focus.x - pad) + 0.5;
            const fy0 = Math.round(focus.y - pad) + 0.5;
            const fx1 = Math.round(focus.x + focus.w + pad) - 0.5;
            const fy1 = Math.round(focus.y + focus.h + pad) - 0.5;
            const vx0 = Math.max(fx0, x0 + inset);
            const vy0 = Math.max(fy0, y0 + inset);
            const vx1 = Math.min(fx1, x1 - inset);
            const vy1 = Math.min(fy1, y1 - inset);
            if (vx1 - vx0 > 28 && vy1 - vy0 > 28) {
                partOpacity = presence;
                // Brackets at its corners, when the whole part is in the plate.
                const entire = fx0 >= x0 + inset && fx1 <= x1 - inset && fy0 >= y0 + inset && fy1 <= y1 - inset;
                const arm = Math.min(14, (fx1 - fx0) / 3, (fy1 - fy0) / 3);
                brackets.current?.setAttribute("d", entire ? `M${fx0 + arm} ${fy0}H${fx0}V${fy0 + arm}M${fx1 - arm} ${fy0}H${fx1}V${fy0 + arm}M${fx1 - arm} ${fy1}H${fx1}V${fy1 - arm}M${fx0 + arm} ${fy1}H${fx0}V${fy1 - arm}` : "");
                if (brackets.current) brackets.current.style.opacity = String(drawn);

                let line = "";
                if (beat.note) {
                    const sx = now.sheet.left + 38;
                    const sy = Math.round(now.sheet.labelY) + 0.5;
                    const ex = now.sheet.narrow ? sx + 26 : kindOf(chapter) === "beside" ? now.sheet.left + now.sheet.col + 8 : sx + 150;
                    // The nearest edge of the part, a little away from a corner of it.
                    const m = Math.min(22, (vx1 - vx0) / 2, (vy1 - vy0) / 2);
                    const lowX = vx0 + (vx0 === fx0 ? m : 4);
                    const highX = vx1 - (vx1 === fx1 ? m : 4);
                    const lowY = vy0 + (vy0 === fy0 ? m : 4);
                    const highY = vy1 - (vy1 === fy1 ? m : 4);
                    const outX = ex < vx0 ? vx0 - ex : ex > vx1 ? ex - vx1 : 0;
                    const outY = sy < vy0 ? vy0 - sy : sy > vy1 ? sy - vy1 : 0;
                    let tx: number;
                    let ty: number;
                    if (outX >= outY) {
                        tx = ex < vx0 ? vx0 : vx1;
                        ty = clamp(sy, lowY, highY);
                    } else {
                        ty = sy < vy0 ? vy0 : vy1;
                        tx = clamp(ex, lowX, highX);
                    }
                    const length = Math.hypot(tx - ex, ty - sy) || 1;
                    line = `M${sx} ${sy}H${ex}L${tx - ((tx - ex) / length) * 5.5} ${ty - ((ty - sy) / length) * 5.5}`;
                    ring.current?.setAttribute("transform", `translate(${tx} ${ty})`);
                }
                if (leader.current) {
                    leader.current.setAttribute("d", line);
                    leader.current.style.strokeDashoffset = String(1 - drawn);
                }
                if (ring.current) ring.current.style.opacity = line ? String(unit((drawn - 0.8) / 0.2)) : "0";
            }
        }
        if (part.current) part.current.style.opacity = String(partOpacity);

        // A word of the headline: its true size in the app, on a dimension line.
        let sized = 0;
        if (beat.word && now.beat === 0 && !now.free && shown.h < 260) {
            const leave = (chapter.beats[1]?.at ?? 0.4) * (beat.hold ?? 0.32);
            sized = (1 - smooth(leave * 0.66, leave * 0.96, t / pinned)) * smooth(-0.03, 0.01, t);
            const below = wordIsLast(chapter);
            const side = below ? 1 : -1;
            const edge = below ? y1 : y0;
            const y = edge + side * 17;
            dimension.current?.setAttribute("d", `M${x0} ${edge + side * 5}V${y + side * 5}M${x1} ${edge + side * 5}V${y + side * 5}M${x0} ${y}H${x1}M${x0 - 3.5} ${y + 3.5}L${x0 + 3.5} ${y - 3.5}M${x1 - 3.5} ${y + 3.5}L${x1 + 3.5} ${y - 3.5}`);
            if (dimensionText.current) {
                const text = `${Math.round(shown.w / zoom)} × ${Math.round(shown.h / zoom)} px`;
                if (dimensionText.current.textContent !== text) dimensionText.current.textContent = text;
                dimensionText.current.style.transform = `translate3d(${(x0 + x1) / 2}px, ${below ? y + 11 : y - 27}px, 0) translateX(-50%)`;
            }
        }
        if (dimension.current) dimension.current.style.opacity = String(sized);
        if (dimensionText.current) dimensionText.current.style.opacity = String(sized);

        // The opening's callouts ride the window.
        if (opening > 0) {
            // Each bracket spans its part of the window as the camera shows it. A part the plate cuts keeps an open end; one out of the plate has no name.
            const origin = Number(/translate3d\(([^p]+)px/.exec(transform)?.[1]) || 0;
            CALLOUTS.forEach((item, index) => {
                const start = origin + zoom * item.from * APP.w + 9;
                const end = origin + zoom * item.to * APP.w - 9;
                const from = Math.round(Math.max(start, x0 + 4)) + 0.5;
                const to = Math.round(Math.min(end, x1 - 4)) - 0.5;
                const seen = to - from > 44;
                const top = item.side === "top";
                const line = top ? y0 - 14 : y1 + 14;
                const foot = top ? y0 - 8 : y1 + 8;
                const name = names.current[index];
                if (name) {
                    name.style.transform = `translate3d(${(from + to) / 2}px, ${top ? y0 - 38 : y1 + 22}px, 0) translateX(-50%)`;
                    name.style.opacity = seen ? "1" : "0";
                }
                drops.current[index]?.setAttribute("d", seen ? `M${from} ${start < x0 + 4 ? line : foot}V${line}H${to}V${end > x1 - 4 ? line : foot}` : "");
            });
        }
    }, [tour]);
    useMotionValueEvent(tour.shown, "change", paint);
    useMotionValueEvent(tour.focus, "change", paint);

    const openingTime = tour.t(chapters[0].id);
    const named = useTransform(openingTime, [1.2, 1.36], [1, 0]);
    const namedVisibility = useTransform(named, (value) => (value < 0.01 ? "hidden" : "visible"));
    const quiet = { opacity: ready && !free ? 1 : 0 };
    return (
        <>
            <svg aria-hidden className="pointer-events-none fixed inset-0 z-30 h-full w-full" fill="none">
                <path ref={crop} stroke={tone.hair} strokeWidth="1" shapeRendering="crispEdges" style={{ opacity: 0 }} />
                <g ref={part} style={{ opacity: 0 }}>
                    <path ref={brackets} stroke="var(--theme-accent)" strokeWidth="1" shapeRendering="crispEdges" />
                    <path ref={leader} stroke="var(--theme-accent)" strokeWidth="1" pathLength={1} strokeDasharray="1 1" strokeLinejoin="round" />
                    <g ref={ring} style={{ opacity: 0 }}>
                        <Ring />
                    </g>
                </g>
                <path ref={dimension} stroke={tone.hair} strokeWidth="1" className="transition-opacity duration-200" style={{ opacity: 0 }} />
                <g className="transition-opacity duration-500" style={quiet}>
                    <motion.g style={{ opacity: named, visibility: namedVisibility }}>
                        {CALLOUTS.map((item, index) => (
                            <path
                                key={item.label}
                                ref={(element) => {
                                    drops.current[index] = element;
                                }}
                                stroke="var(--theme-accent)"
                                strokeWidth="1"
                                shapeRendering="crispEdges"
                            />
                        ))}
                    </motion.g>
                </g>
            </svg>
            <div aria-hidden className="pointer-events-none fixed inset-0 z-30 transition-opacity duration-500" style={quiet}>
                <motion.div style={{ opacity: named, visibility: namedVisibility }}>
                    {CALLOUTS.map((item, index) => (
                        <div
                            key={item.label}
                            ref={(element) => {
                                names.current[index] = element;
                            }}
                            className="absolute left-0 top-0 whitespace-nowrap text-[12.5px] leading-4"
                        >
                            {item.label}
                        </div>
                    ))}
                </motion.div>
            </div>
            <div ref={dimensionText} aria-hidden className="pointer-events-none fixed left-0 top-0 z-30 whitespace-nowrap text-[12px] leading-4 tabular-nums text-[var(--theme-soft)] opacity-0 transition-opacity duration-200" />
            <div ref={plateNote} className="pointer-events-none fixed left-0 top-0 z-30 flex items-baseline gap-4 whitespace-nowrap text-[11.5px] leading-4 tabular-nums opacity-0" style={{ color: tone.quiet }}>
                <span>
                    Plate {chapterIndex + 1}
                </span>
                <span>
                    Scale <span ref={scaleText} className="text-[var(--theme-soft)]" />
                </span>
            </div>
        </>
    );
}

// Moving around ----------------------------------------------------------------------------------------------------------

const total = chapters.reduce((sum, chapter) => sum + chapter.screens, 0);

/** Where the page is, counted in chapters: 2.5 is the middle of the third. */
function placeOf(page: number): number {
    const position = page * (total - 1);
    let start = 0;
    for (let index = 0; index < chapters.length; index++) {
        const last = index === chapters.length - 1;
        if (last) return index;
        if (position < start + chapters[index].screens) return index + unit((position - start) / chapters[index].screens);
        start += chapters[index].screens;
    }
    return 0;
}

/** The download button of the rail steps aside while the page shows its own: in the opening and in the last chapter. */
function useDownloadPresence() {
    const { p, t } = useTour();
    const opacity = useTransform<number, number>([p(chapters[0].id), t(chapters[chapters.length - 1].id)], ([opening, closing]) => Math.min(smooth(0.18, 0.34, opening), 1 - smooth(-0.3, -0.08, closing)));
    const visibility = useTransform(opacity, (value) => (value < 0.01 ? "hidden" : "visible"));
    return { opacity, visibility };
}

/** The rail: the maker's stamp, the sixteen chapters as a numbered index, and the two ways out of the tour. */
function Rail() {
    const { jumpTo, page, active, free, setFree } = useTour();
    const { sheet } = useLook();
    const reduce = useReducedMotion();
    const row = clamp(Math.floor((sheet.vh - 6 * G - 150) / chapters.length), 19, 26);
    const marker = useTransform(page, (value) => placeOf(value) * row);
    const download = useDownloadPresence();
    return (
        <motion.aside
            className="fixed inset-y-0 left-0 z-30 flex flex-col"
            style={{ width: RAIL, boxShadow: "inset -1px 0 var(--theme-line)" }}
            initial={false}
            animate={{ x: free ? -RAIL : 0, opacity: free ? 0 : 1 }}
            transition={{ duration: reduce ? 0 : 0.28, ease: [0.3, 0, 0, 1] }}
            inert={free}
        >
            <button type="button" onClick={() => jumpTo(chapters[0].id)} aria-label={`${brand.name}, back to the top`} className={`ml-6 mt-6 flex w-fit flex-col items-start gap-2.5 rounded-lg ${focusRing}`}>
                <AgentMark seed={brand.mark} size={44} working />
                <span className={`${display} text-[17px] font-semibold leading-none tracking-[-0.02em]`}>{brand.name}</span>
            </button>
            <nav aria-label="Chapters" className="absolute inset-x-0" style={{ top: 6 * G }}>
                <motion.span aria-hidden className="absolute left-[7px] h-px w-[10px]" style={{ top: row / 2, y: marker, background: "var(--theme-accent)" }} />
                <ol>
                    {chapters.map((chapter, index) => {
                        const here = chapter.id === active.chapter;
                        return (
                            <li key={chapter.id}>
                                <button
                                    type="button"
                                    onClick={() => jumpTo(chapter.id)}
                                    aria-current={here ? "step" : undefined}
                                    className={`flex w-full items-center gap-2.5 pl-6 pr-2 text-left text-[12.5px] transition-colors duration-150 hover:text-[var(--theme-text)] focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[var(--theme-accent)]`}
                                    style={{ height: row, color: here ? "var(--theme-text)" : tone.quiet }}
                                >
                                    <span className="w-[18px] flex-none text-[11px] tabular-nums" style={{ color: here ? "var(--theme-accent)" : undefined }}>
                                        {String(index + 1).padStart(2, "0")}
                                    </span>
                                    <span className="truncate">{chapter.nav}</span>
                                </button>
                            </li>
                        );
                    })}
                </ol>
            </nav>
            <div className="mt-auto flex flex-col gap-2 px-4 pb-6">
                <button type="button" onClick={() => setFree(true)} className={`${button} !h-9 !px-0 !text-[13px] text-[var(--theme-text)] hover:bg-[var(--theme-press)]`} style={quietButton}>
                    {brand.takeControls}
                </button>
                <motion.div className="flex flex-col" style={download}>
                    <Download className="!h-9 !px-0 !text-[13px]" />
                </motion.div>
            </div>
        </motion.aside>
    );
}

/** Without the rail (a phone, a narrow window): the stamp, a small index button, the download. The index opens as a sheet. */
function TopBar() {
    const { jumpTo, active, free, setFree } = useTour();
    const { sheet } = useLook();
    const [open, setOpen] = useState(false);
    const index = Math.max(0, chapters.findIndex((chapter) => chapter.id === active.chapter));
    const download = useDownloadPresence();
    useEffect(() => {
        if (!open) return;
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") setOpen(false);
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [open]);
    if (free) return null;
    return (
        <>
            <header className="fixed inset-x-0 top-0 z-40 flex h-[52px] items-center gap-2 px-4" style={{ background: "linear-gradient(var(--theme-window) 60%, color-mix(in srgb, var(--theme-window) 0%, transparent))" }}>
                <button type="button" onClick={() => jumpTo(chapters[0].id)} aria-label={`${brand.name}, back to the top`} className={`flex items-center gap-2.5 rounded-lg ${focusRing}`}>
                    <AgentMark seed={brand.mark} size={28} working />
                    <span className={`${display} text-[16px] font-semibold tracking-[-0.02em]`}>{brand.name}</span>
                </button>
                <button type="button" onClick={() => setOpen(true)} aria-expanded={open} aria-label={`Index, chapter ${index + 1} of ${chapters.length}`} className={`${button} ml-auto !h-8 gap-2 !px-3 !text-[12.5px] tabular-nums text-[var(--theme-text)]`} style={quietButton}>
                    <span style={{ color: "var(--theme-accent)" }}>{String(index + 1).padStart(2, "0")}</span>
                    <span className="text-[var(--theme-soft)]">of {chapters.length}</span>
                </button>
                {sheet.vw < 640 ? null : (
                    <button type="button" onClick={() => setFree(true)} className={`${button} !h-8 !px-3 !text-[12.5px] text-[var(--theme-text)]`} style={quietButton}>
                        {brand.takeControls}
                    </button>
                )}
                <motion.div className="flex" style={download}>
                    <Download className="!h-8 !px-3 !text-[12.5px]" />
                </motion.div>
            </header>
            <AnimatePresence>
                {open ? (
                    <motion.nav
                        aria-label="Chapters"
                        className="fixed inset-0 z-50 overflow-y-auto px-4 pb-8 pt-[52px] backdrop-blur-xl"
                        style={{ background: "color-mix(in srgb, var(--theme-window) 94%, transparent)" }}
                        initial={{ opacity: 0 }}
                        animate={{ opacity: 1 }}
                        exit={{ opacity: 0 }}
                        transition={{ duration: 0.16 }}
                    >
                        <button type="button" onClick={() => setOpen(false)} className={`${button} absolute right-4 top-[10px] !h-8 !px-3 !text-[12.5px] text-[var(--theme-text)]`} style={quietButton}>
                            Close
                        </button>
                        <ol className="mx-auto mt-4 max-w-[420px]">
                            {chapters.map((chapter, at) => (
                                <li key={chapter.id}>
                                    <button
                                        type="button"
                                        onClick={() => {
                                            setOpen(false);
                                            jumpTo(chapter.id);
                                        }}
                                        aria-current={at === index ? "step" : undefined}
                                        className={`flex h-11 w-full items-center gap-4 text-left text-[16px] ${focusRing}`}
                                        style={{ color: at === index ? "var(--theme-text)" : "var(--theme-soft)", boxShadow: "inset 0 -1px var(--theme-line)" }}
                                    >
                                        <span className="w-6 text-[12px] tabular-nums" style={{ color: at === index ? "var(--theme-accent)" : tone.quiet }}>
                                            {String(at + 1).padStart(2, "0")}
                                        </span>
                                        {chapter.nav}
                                    </button>
                                </li>
                            ))}
                        </ol>
                    </motion.nav>
                ) : null}
            </AnimatePresence>
        </>
    );
}

/** The visitor drives: the stamp, the hint and the way back, on one quiet line over the plate. */
function FreeBar() {
    const { free, setFree } = useTour();
    return (
        <AnimatePresence>
            {free ? (
                <motion.div className="fixed inset-x-0 top-0 z-40 flex h-[72px] items-center gap-4 px-6" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.2 }}>
                    <AgentMark seed={brand.mark} size={32} working />
                    <p className="min-w-0 flex-1 text-[14px] leading-[1.35] text-[var(--theme-soft)]">{brand.freeHint}</p>
                    <button type="button" onClick={() => setFree(false)} className={`${button} !h-9 !text-[13px] hover:brightness-110`} style={{ background: "var(--theme-text)", color: "var(--theme-window)", borderRadius: "var(--theme-button-radius)" }}>
                        {brand.giveBack}
                    </button>
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

export default function Blueprint() {
    useTourLayout(layout);
    const { free } = useTour();
    const sheet = useSheet();
    const fit = useFaceFit();
    const look = useMemo(() => ({ sheet, fit }), [sheet, fit]);
    const opening = chapters[0];
    const closing = chapters[chapters.length - 1];
    const middle = chapters.slice(1, -1);
    return (
        <LookContext.Provider value={look}>
            <div className="relative font-[family-name:var(--theme-font-body)]" style={{ background: "var(--theme-window)", color: "var(--theme-text)" }}>
                <Grid />
                {/* First in the page, so the keyboard reaches the index before the words. */}
                {sheet.rail ? <Rail /> : <TopBar />}
                <main>
                    {chapters.map((chapter) => (
                        <ChapterSection key={chapter.id} chapter={chapter} className="relative">
                            {chapter === closing ? (
                                // The foot of the page: the maker signs the sheet.
                                <footer className="absolute z-30 flex items-center gap-3 text-[13px] leading-[1.4] text-[var(--theme-soft)] transition-opacity duration-300" style={{ left: sheet.left, right: sheet.vw - sheet.right, bottom: sheet.narrow ? 18 : 30, opacity: free ? 0 : 1 }}>
                                    <AgentMark seed={brand.mark} size={26} working />
                                    <span>{brand.footer}</span>
                                </footer>
                            ) : null}
                        </ChapterSection>
                    ))}
                </main>
                {/* The words step back when the visitor takes the controls. */}
                <div className="transition-opacity duration-300" style={{ opacity: free ? 0 : 1 }} inert={free}>
                    <Opening chapter={opening} />
                    {middle.map((chapter) => (
                        <Words key={chapter.id} chapter={chapter} />
                    ))}
                    <Closing chapter={closing} />
                    {middle
                        .filter((chapter) => chapter.block)
                        .map((chapter) => (
                            <Inset key={chapter.id} chapter={chapter} />
                        ))}
                    <Label />
                </div>
                <Annotations />
                <FreeBar />
            </div>
        </LookContext.Provider>
    );
}
