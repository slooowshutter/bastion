"use client";

// The tour's director. It plays on the real dock of Graphite Dock (v11-graphite-dock.tsx), through the same handle
// the landing page uses (window.__dock) and the shared state (useIde): it never draws a panel of its own.
// Each step adds one panel where the default layout puts it, with a travel in the dock's own ease, then does one
// real thing in it with the pointer: the click on Allow is the approval's own button, the diff line is the diff's own
// button, the command bar is the real one. What a panel cannot do by itself for a show (a turn that streams, a command
// typed in a terminal) is staged on the real panel with CSS and the Custom Highlight API, so the DOM stays React's.
//
// A step can be skipped (Next, →), played again (←), or the whole tour skipped (Skip the tour, Esc). Every jump first
// puts the window in the state the steps before it leave, at once, then plays the step. With reduced motion the panels
// appear with no travel and the pointer jumps.

import { AnimatePresence, motion, useMotionValue, useReducedMotion, type MotionValue } from "framer-motion";
import type { DockviewApi } from "dockview-react";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useIde, type Ide } from "../../shared/ide-state";
import { VariantSwitcher } from "../../shared/variant-switcher";
import { setTheme, themes, useTheme } from "../../variants/theme-explorer";
import { closeOverlays, openPalette } from "../../variants/v11-palette";
import { chapterName, copy, steps } from "./content";
import { CARD_WIDTH, CaptionCard, GetStartedLayer, KeyCaps, PointerLayer, PointerRig, Spotlight, boxOf, easeCss, type Box, type CardState, type Ground, type HandOff } from "./frame";

// The sample: the landing page's workspace, chat and files ------------------------------------------------------

const SAMPLE = "tie-break";
const CHAT = "chat:tie-rule";
const FIX = "web/lib/scoring/score-fight.ts";
const FIX_LINE = 16;
const ROUTE = "web/app/api/v1/fights/[id]/standings/route.ts";
/** The default layout's sizes (buildDefault in v11-graphite-dock.tsx). */
const SIZES = { workspaces: 272, tools: 470, terminal: 250 };
/** How long a panel travels into its place, with the dock's ease. */
const TRAVEL = 520;
/** How long a finished step stays before the tour goes on by itself. */
const READ = 3600;
/** The room the chat makes above its message box for the card: as tall as the tallest card, so it never changes under it. */
const ROOM = 180;

type Dock = { api: DockviewApi; reset: () => void };
const dockHandle = () => (window as unknown as { __dock?: Dock }).__dock;

type Def = { id: string; component: string; title: string; params: { kind: string; id?: string } };
const tool = (id: "workspaces" | "changes" | "files" | "checks" | "search", title: string): Def => ({ id, component: id, title, params: { kind: id } });
const chatDef = (ide: Ide, id: string): Def => ({ id: `chat:${id}`, component: "chat", title: ide.chats.find((chat) => chat.id === id)?.title ?? id, params: { kind: "chat", id } });
const termDef = (ide: Ide, id: string): Def => ({ id: `term:${id}`, component: "terminal", title: ide.terminals.find((terminal) => terminal.id === id)?.title ?? id, params: { kind: "terminal", id } });

// What CSS stages on the real panels ---------------------------------------------------------------------------

type Scene = {
    /** The asking turn of the chat: "think" shows only the agent at work, "stream" its words, "ask" the approval rising. */
    chat: "plain" | "think" | "stream" | "ask";
    /** "list": the Changes tab shows its files with no diff yet; "open": the diff opens under them. */
    changes: "plain" | "list" | "open";
    /** "idle": a prompt; "typing": the command as typed so far (--tour-typed); "running": the first `lines` lines. */
    term: "plain" | "idle" | "typing" | "running";
    lines: number;
    /** The chat makes room above its message box for the card (ROOM tall), so the card covers none of its words. */
    room: boolean;
    /** The end card stands in the message box's place: the box steps aside and the chat makes room above it. */
    end: boolean;
};
const plain: Scene = { chat: "plain", changes: "plain", term: "plain", lines: 0, room: false, end: false };

const chatPanel = `[data-demo='panel-${CHAT}']`;
const asking = `${chatPanel} .space-y-6 > :has([data-demo='approval'])`;
const changesPanel = "[data-demo='panel-changes']";
const termBox = "[data-demo='panel-term:tests'] > div";

function sceneCss(scene: Scene, model: string) {
    const rules: string[] = [];
    if (scene.chat === "think" || scene.chat === "stream") {
        // The agent at work, as the chat draws it: its face twinkling and "<model> is working". The time line becomes it.
        rules.push(
            `${asking} > p:last-child { gap: 0 !important; font-size: 0 !important; }`,
            `${asking} > p:last-child::after { content: "${model} is working"; font-size: 13px; margin-left: 10px; color: var(--theme-soft); }`,
            `${asking} > p:last-child .ui-avt__mark i { animation: ui-avt-pixel 1.2s ease-in-out infinite both; }`,
            `${asking} > p:last-child .ui-avt__mark i:not([data-on]) { opacity: 0.16; }`,
            `[data-demo='tab-${CHAT}'] [aria-label='Needs you'] { width: 10px !important; height: 10px !important; background: transparent !important; box-shadow: none !important; border: 1.5px solid color-mix(in srgb, var(--theme-soft) 28%, transparent); border-top-color: var(--theme-soft); animation: tour-spin 1.6s linear infinite; }`,
        );
    }
    if (scene.chat === "think") rules.push(`${asking} > :not(:last-child) { display: none !important; }`);
    if (scene.chat === "stream") rules.push(`${asking} [data-demo='approval'] { display: none !important; }`);
    if (scene.chat === "ask") rules.push(`${asking} [data-demo='approval'] { animation: tour-rise 480ms ${easeCss} both; }`, `${asking} > p:last-child { animation: tour-fade 320ms ease both; }`);
    if (scene.changes === "list") rules.push(`${changesPanel} > div > :nth-child(2) { visibility: hidden; }`, `${changesPanel} [aria-current='true'] { background: transparent !important; }`);
    if (scene.changes === "open") rules.push(`${changesPanel} > div > :nth-child(2) { animation: tour-open 420ms ${easeCss} both; }`);
    if (scene.term === "idle" || scene.term === "typing") rules.push(`${termBox} > div:not(:last-child) { display: none !important; }`, `${termBox} > div:last-child { margin-top: 0 !important; }`);
    if (scene.term === "typing")
        rules.push(`${termBox} > div:last-child > span:nth-child(2)::after { content: var(--tour-typed, ""); color: var(--theme-text); }`, `${termBox} > div:last-child > span:last-child { animation: none !important; opacity: 1 !important; }`);
    if (scene.term === "running")
        rules.push(`${termBox} > div:nth-child(n + ${scene.lines + 1}):not(:last-child) { display: none !important; }`, `${termBox} > div:last-child { margin-top: 0 !important; }`, `${termBox} > div:last-child > span:not(:last-child) { display: none !important; }`);
    // The room under the chat's last turn grows by --tour-align, so its top edge falls where a block starts (chatToEnd).
    if (scene.end) rules.push(`${chatPanel} textarea, ${chatPanel} .relative:has(> textarea) { visibility: hidden; }`, `${chatPanel} .overflow-y-auto > div { padding-bottom: calc(104px + var(--tour-align, 0px)) !important; }`);
    else if (scene.room) rules.push(`${chatPanel} .overflow-y-auto > div { padding-bottom: calc(${ROOM + 36}px + var(--tour-align, 0px)) !important; }`);
    return rules.join("\n");
}

const tourCss = `
/* A first run has no pull request, no update waiting and no data found yet: the sample's own are left out of the window. */
#v11-root header button:has(> .lucide-git-pull-request), #v11-root header button[aria-label^='Data,'], #v11-root [data-status-item='update'] { display: none !important; }
::highlight(tour-unsaid) { color: transparent; }
::highlight(tour-arriving) { color: var(--theme-mute); }
@keyframes tour-spin { to { transform: rotate(360deg); } }
@keyframes tour-rise { from { opacity: 0; transform: translateY(10px) scale(0.99); } to { opacity: 1; transform: none; } }
@keyframes tour-fade { from { opacity: 0; } to { opacity: 1; } }
@keyframes tour-open { from { opacity: 0; transform: translateY(-6px); } to { opacity: 1; transform: none; } }
.tour-ripple-dot { position: absolute; left: -22px; top: -22px; width: 44px; height: 44px; border-radius: 999px; opacity: 0; background: color-mix(in srgb, var(--theme-accent) 30%, transparent); box-shadow: 0 0 0 1.5px color-mix(in srgb, var(--theme-accent) 70%, transparent); }
.tour-ripple .tour-ripple-dot { animation: tour-ripple 620ms cubic-bezier(0.2, 0, 0, 1); }
@keyframes tour-ripple { from { opacity: 0.9; transform: scale(0.25); } to { opacity: 0; transform: scale(1.5); } }
@media (prefers-reduced-motion: reduce) {
    .tour-ripple .tour-ripple-dot { animation: none; }
    ${asking} [data-demo='approval'], ${asking} > p:last-child, ${changesPanel} > div > :nth-child(2) { animation: none !important; }
}
`;

// The run of a step ----------------------------------------------------------------------------------------------

/** Thrown into a step that is no longer the one in front: a jump, a skip, a replay. */
class Stop extends Error {}

const nextFrame = () => new Promise<void>((resolve) => requestAnimationFrame(() => resolve()));
const same = (a: Box, b: Box) => Math.abs(a.x - b.x) + Math.abs(a.y - b.y) + Math.abs(a.w - b.w) + Math.abs(a.h - b.h) < 1;
const highlights = () => (typeof CSS !== "undefined" && "highlights" in CSS ? CSS.highlights : null);

type Ctx = {
    /** Stops the step if it is no longer the one in front. */
    check: () => void;
    /** At once: no travel, no waits, no pointer (a skip to the end). */
    fast: boolean;
    reduce: boolean;
    wait: (ms: number, progress?: MotionValue<number>) => Promise<void>;
    frames: (count: number) => Promise<void>;
    find: <T extends Element = HTMLElement>(selector: string, test?: (element: T) => boolean) => Promise<T>;
    dock: () => Promise<DockviewApi>;
    ide: () => Ide;
};

export default function Stage({ start, mark, paused: startPaused, bare }: { start: number; mark: string | null; paused: boolean; bare: boolean }) {
    const ide = useIde();
    const ideRef = useRef(ide);
    ideRef.current = ide;
    const reduce = !!useReducedMotion();
    const theme = useTheme();

    const [at, setAt] = useState(start);
    const [nonce, setNonce] = useState(0);
    const [scene, setScene] = useState<Scene>(plain);
    const [status, setStatus] = useState<CardState["status"]>("run");
    const [cardShown, setCardShown] = useState(false);
    const [cardAt, setCardAt] = useState({ x: 0, y: 0, w: CARD_WIDTH });
    const [spot, setSpot] = useState<Box | null>(null);
    const [handOff, setHandOff] = useState<HandOff>("gone");
    const [ground, setGround] = useState<Ground | null>(null);
    const [keys, setKeys] = useState<{ keys: string[]; at: { x: number; y: number } } | null>(null);
    const [paused, setPaused] = useState(startPaused);
    const [dismissed, setDismissed] = useState(false);
    const countdown = useMotionValue(0);

    const rig = useMemo(() => new PointerRig(), []);
    const card = useRef<HTMLDivElement>(null);
    const token = useRef(0);
    const pausedRef = useRef(paused);
    pausedRef.current = paused;
    const fastNext = useRef(false);
    /** True once the person has pressed something in the window during this step: the keys are then theirs. */
    const touched = useRef(false);
    /** The step whose end the window shows now, or -1: the next step then goes on from it with no rebuild. */
    const warm = useRef(-1);
    const firstRun = useRef(true);
    const handedOff = useRef(false);
    /** True while the command bar in front is the one the tour opened (step 5), not one the person opened. */
    const tourPalette = useRef(false);
    const [veil, setVeil] = useState(true);

    // Where the card goes, and what the soft light falls on. The light is on the panel of the step (Figma's coach marks
    // dim the rest the same way). The card covers no word of the panel shown nor of the chat's last turn: in the steps of
    // the chat, Changes and the terminal, it sits in the room the chat makes above its message box, at the right, next to
    // the panels that arrive; in the steps of the editor and the command bar, at the foot of the column at the right, on
    // the dimmed terminal; at the end, in the message box's own place.
    const place = useCallback(() => {
        const center = centerGroup();
        if (!center) return;
        const box = boxOf(center);
        const height = card.current?.offsetHeight || 176;
        const composer = document.querySelector(`${chatPanel} textarea`)?.closest(".relative");
        const slot = composer && composer.getBoundingClientRect().height > 0 ? boxOf(composer) : null;
        const column = groupOf("term:tests") ?? groupOf("changes");
        let next: { x: number; y: number; w: number };
        if (at === steps.length - 1 && slot) {
            // The end takes the message box's own place and width: what comes next is the first message.
            next = { x: slot.x, y: slot.y + slot.h - height, w: slot.w };
        } else if (at <= 2 && slot) {
            next = { x: Math.max(16, box.x + box.w - 24 - CARD_WIDTH), y: slot.y - 16 - height, w: CARD_WIDTH };
        } else {
            const foot = column ? boxOf(column) : box;
            next = { x: foot.x + foot.w - 16 - CARD_WIDTH, y: foot.y + foot.h - 16 - height, w: CARD_WIDTH };
        }
        next = { x: Math.round(next.x), y: Math.round(next.y), w: Math.round(next.w) };
        setCardAt((now) => (Math.abs(now.x - next.x) + Math.abs(now.y - next.y) + Math.abs(now.w - next.w) < 2 ? now : next));
        const spot = focusOf(at);
        setSpot((now) => (now === spot || (now && spot && same(now, spot)) ? now : spot));
    }, [at]);

    // The card follows what it sits beside: it is placed again, once a frame at most, when a group, the message box or the
    // card itself changes size, when the window's content changes (a panel, the command bar), and when anything scrolls.
    useEffect(() => {
        if (!cardShown) return;
        let frame = 0;
        const watched = new Set<Element>();
        const sizes = new ResizeObserver(() => schedule());
        const watch = () => {
            const things = [card.current, document.querySelector(".dv-graphite"), document.querySelector(`${chatPanel} textarea`)?.closest(".relative"), ...document.querySelectorAll(".dv-graphite .dv-groupview")];
            for (const thing of things) {
                if (thing && !watched.has(thing)) {
                    watched.add(thing);
                    sizes.observe(thing);
                }
            }
        };
        const schedule = () => {
            if (frame) return;
            frame = requestAnimationFrame(() => {
                frame = 0;
                place();
                watch();
            });
        };
        const changes = new MutationObserver(schedule);
        changes.observe(document.getElementById("v11-root") ?? document.body, { childList: true, subtree: true });
        window.addEventListener("resize", schedule);
        document.addEventListener("scroll", schedule, true);
        place();
        watch();
        return () => {
            cancelAnimationFrame(frame);
            sizes.disconnect();
            changes.disconnect();
            window.removeEventListener("resize", schedule);
            document.removeEventListener("scroll", schedule, true);
        };
    }, [cardShown, place, at, status]);

    // The run of the step in front. A jump starts a new run; the old one stops at its next wait.
    useEffect(() => {
        const mine = ++token.current;
        const fast = fastNext.current;
        fastNext.current = false;
        const continuing = !fast && at > 0 && warm.current === at - 1 && !touched.current;
        warm.current = -1;
        touched.current = false;
        const check = () => {
            if (token.current !== mine) throw new Stop();
        };
        const frames = async (count: number) => {
            for (let index = 0; index < count; index++) await nextFrame();
            check();
        };
        const ctx: Ctx = {
            check,
            fast,
            reduce,
            frames,
            wait: async (ms, progress) => {
                if (fast) return check();
                let left = ms;
                let last = performance.now();
                while (left > 0) {
                    await nextFrame();
                    check();
                    const now = performance.now();
                    // Paused, the tour still plays the step's own thing, then waits for Next: only the time to go on stops.
                    if (!(progress && pausedRef.current)) left -= now - last;
                    last = now;
                    progress?.set(1 - Math.max(0, left) / ms);
                }
            },
            find: async <T extends Element>(selector: string, test?: (element: T) => boolean) => {
                for (let tries = 0; tries < 240; tries++) {
                    const found = [...document.querySelectorAll<T>(selector)].find((element) => element.getClientRects().length > 0 && (!test || test(element)));
                    if (found) return found;
                    await frames(1);
                }
                throw new Error(`The tour did not find ${selector} in the window.`);
            },
            dock: async () => {
                for (let tries = 0; tries < 300; tries++) {
                    const handle = dockHandle();
                    if (handle) return handle.api;
                    await frames(1);
                }
                throw new Error("The dock did not start.");
            },
            ide: () => ideRef.current,
        };
        /** The picture moment of a step. `settle`: how long the picture waits after it, for what still moves (the card). */
        const hold = async (name: string, settle = 700) => {
            if (mark !== name) return;
            await frames(8);
            document.documentElement.dataset.tourSettle = String(settle);
            document.documentElement.dataset.tourShot = "ready";
            // The picture is taken here: the run waits until the next jump.
            await new Promise<void>(() => undefined);
        };

        // The card is placed before it shows, so it rises where it belongs instead of flying in from a corner.
        const showCard = (shown: boolean) => {
            if (shown) {
                place();
                // The last turn moves up above the room the chat made for the card.
                requestAnimationFrame(() => chatToEnd(reduce ? "instant" : "smooth"));
            }
            setCardShown(shown);
            if (!shown) setSpot(null);
        };
        const unveil = () => setVeil(false);
        tourPalette.current = false;
        // The Get started tab closes into the chat once, the first time the tour plays; a replay starts from the chat.
        const stage: Stage = { ctx, rig, hold, setScene, setStatus, setCardShown: showCard, setHandOff, setGround, setKeys, unveil, ownPalette: () => void (tourPalette.current = true), handOff: !handedOff.current && !fast };
        (async () => {
            try {
                delete document.documentElement.dataset.tourShot;
                countdown.set(0);
                setStatus("run");
                if (continuing) {
                    // The step before ended here and nothing else moved: the window goes on as it is.
                    closeOverlays();
                    setKeys(null);
                    showCard(false);
                    highlights()?.clear();
                    // The chat keeps the room it made for the card while it stays in front (steps 1 to 4), so it never jumps.
                    setScene({ ...plain, room: at <= 3 });
                    await ctx.wait(200);
                } else {
                    // A jump: the window dips for a moment while it takes the state the steps before leave.
                    if (!firstRun.current) {
                        setVeil(true);
                        await ctx.wait(150);
                    }
                    await prepare(stage, at);
                    if (at !== 0 || !stage.handOff) unveil();
                }
                firstRun.current = false;
                if (at === 0) handedOff.current = true;
                await scripts[at](stage);
                check();
                warm.current = at;
                setStatus("done");
                if (at < steps.length - 1) {
                    await ctx.wait(READ, countdown);
                    setAt(at + 1);
                }
            } catch (error) {
                if (!(error instanceof Stop)) console.error("The tour stopped on an error.", error);
            }
        })();
        return () => {
            token.current++;
        };
        // The run restarts only on a jump (at) or a replay (nonce); the rest is read through refs.
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [at, nonce]);

    /** To a step: it plays from its start, and plays again if it is the one in front. */
    const go = useCallback(
        (index: number) => {
            setDismissed(false);
            if (index === at) setNonce((value) => value + 1);
            else setAt(index);
        },
        [at],
    );
    const next = useCallback(() => setAt((now) => Math.min(steps.length - 1, now + 1)), []);
    const back = useCallback(() => go(Math.max(0, at - 1)), [at, go]);
    const skip = useCallback(() => {
        fastNext.current = true;
        go(steps.length - 1);
    }, [go]);

    // ← and → move between steps, Esc skips to the end. They are the dock's while one of its own windows is open that the
    // tour did not open (the command bar, Settings, a menu), or while the person types in a field: Esc then closes what
    // is open and nothing else, and an arrow moves the caret. On the last step Esc does nothing.
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (event.metaKey || event.ctrlKey || event.altKey || dismissed) return;
            if (!["ArrowRight", "ArrowLeft", "Escape"].includes(event.key)) return;
            const target = event.target as HTMLElement | null;
            if (target?.closest("[data-tour-picker]")) return;
            const palette = document.querySelector("[role='dialog'][aria-label='Command palette']");
            const theirs = (palette && !tourPalette.current) || document.querySelector("dialog.v11-dialog[open], #v11-root [role='menu']");
            const field = target?.closest("input, textarea, select, [contenteditable='true'], [role='dialog']:not([data-tour-card])");
            const ours = !!palette && tourPalette.current && !touched.current && !!field && palette.contains(field);
            if (theirs || (field && !ours)) return;
            if (event.key === "Escape" && at === steps.length - 1) return;
            if (event.key === "ArrowRight") next();
            else if (event.key === "ArrowLeft") back();
            else skip();
            event.preventDefault();
            event.stopPropagation();
        };
        const onPress = (event: PointerEvent) => {
            if (event.isTrusted && !(event.target as HTMLElement | null)?.closest("[data-tour-card], [data-tour-picker]")) touched.current = true;
        };
        // Capture: the tour hears a key before the dock's own handlers close what is open, so it knows what was open.
        window.addEventListener("keydown", onKey, { capture: true });
        window.addEventListener("pointerdown", onPress, { capture: true });
        return () => {
            window.removeEventListener("keydown", onKey, { capture: true });
            window.removeEventListener("pointerdown", onPress, { capture: true });
        };
    }, [next, back, skip, dismissed, at]);

    // A reply that lands scrolls the chat to its end by itself: the edge is set between two blocks again.
    const turns = ide.chats.find((chat) => chat.id === CHAT.slice(5))?.messages.length ?? 0;
    useEffect(() => {
        if (!scene.room && !scene.end) return;
        let frame = requestAnimationFrame(() => (frame = requestAnimationFrame(() => chatToEnd(reduce ? "instant" : "smooth"))));
        return () => cancelAnimationFrame(frame);
    }, [turns, scene.room, scene.end, reduce]);

    const step = steps[at];
    const css = useMemo(() => sceneCss(scene, ide.chats.find((chat) => chat.id === CHAT.slice(5))?.model ?? ide.model.name), [scene, ide.chats, ide.model.name]);
    const ordered = useMemo(() => [...themes.filter((item) => item.id === "graphite"), ...themes.filter((item) => item.id !== "graphite")], []);

    return (
        <div className="contents">
            <style>{tourCss}</style>
            <style>{css}</style>
            <AnimatePresence initial={false}>
                {veil ? <motion.div key="veil" aria-hidden className="pointer-events-none fixed inset-x-0 bottom-0 top-11 z-[75]" style={{ background: "var(--theme-window)" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: reduce ? 0 : 0.18, ease: "easeOut" }} /> : null}
            </AnimatePresence>
            <Spotlight box={cardShown && !dismissed ? spot : null} />
            <GetStartedLayer phase={handOff} ground={ground} />
            <CaptionCard
                cardRef={card}
                state={{ step, index: at, count: steps.length, status, countdown, playing: !paused }}
                at={cardAt}
                visible={cardShown && !dismissed}
                onSkip={skip}
                onNext={next}
                onStart={() => {
                    // In the app this opens the person's own project. Here the window stays, and the message box is theirs.
                    setDismissed(true);
                    rig.hide();
                    setScene((now) => ({ ...now, end: false, room: false }));
                    requestAnimationFrame(() => document.querySelector<HTMLTextAreaElement>(`${chatPanel} textarea`)?.focus());
                }}
                onAgain={() => go(0)}
            />
            <KeyCaps keys={keys?.keys ?? null} at={keys?.at ?? { x: 0, y: 0 }} />
            <PointerLayer rig={rig} />
            {bare ? null : (
                <div data-tour-picker>
                    <VariantSwitcher feature="tour-theme" items={ordered.map((item) => ({ ...item, swatches: [item.colors[1], item.colors[2], item.colors[5]] }))} activeId={theme} onSelect={(id) => setTheme(id)} placement="beside" label="Theme" />
                    <VariantSwitcher feature="tour-step" items={steps.map((item, index) => ({ id: String(index + 1), name: `${index + 1}. ${chapterName(item)}`, note: item.title }))} activeId={String(at + 1)} onSelect={(id) => go(Number(id) - 1)} placement="third" label="Step" />
                    <VariantSwitcher
                        feature="tour-play"
                        items={[
                            { id: "play", name: "Playing", note: "Each step goes on by itself, a moment after its thing is done." },
                            { id: "pause", name: "Paused", note: "Each step plays, then waits for Next or the arrow keys." },
                        ]}
                        activeId={paused ? "pause" : "play"}
                        onSelect={(id) => setPaused(id === "pause")}
                        label="Tour"
                    />
                </div>
            )}
        </div>
    );
}

// The steps -----------------------------------------------------------------------------------------------------

type Stage = {
    ctx: Ctx;
    rig: PointerRig;
    hold: (name: string, settle?: number) => Promise<void>;
    setScene: React.Dispatch<React.SetStateAction<Scene>>;
    setStatus: (status: CardState["status"]) => void;
    setCardShown: (shown: boolean) => void;
    setHandOff: (phase: HandOff) => void;
    setGround: (ground: Ground | null) => void;
    setKeys: (keys: { keys: string[]; at: { x: number; y: number } } | null) => void;
    /** Lifts the cover the window wears while it takes a step's state. */
    unveil: () => void;
    /** This run plays the hand-off from the Get started tab. */
    handOff: boolean;
    /** The command bar about to open is the tour's: the arrows and Esc stay the tour's while it is open. */
    ownPalette: () => void;
};

/** The window as the steps before `index` leave it, at once: the chat alone, then each panel in its place. */
async function prepare({ ctx, rig, setScene, setCardShown, setHandOff, setKeys }: Stage, index: number) {
    const api = await ctx.dock();
    closeOverlays();
    rig.hide();
    setKeys(null);
    setHandOff("gone");
    setCardShown(false);
    highlights()?.clear();
    setScene({ ...plain, chat: index === 0 ? "think" : "plain", room: index <= 3 });
    if (api.hasMaximizedGroup()) api.exitMaximizedGroup();
    if (ctx.ide().workspace.id !== SAMPLE) {
        ctx.ide().selectWorkspace(SAMPLE);
        await ctx.frames(3);
    }
    // The sample as it was on load: the agent asks again, and no file is open.
    ctx.ide().resetWorkspace(SAMPLE);
    await ctx.frames(2);
    for (const path of ctx.ide().openFiles) ctx.ide().closeFile(path);
    await ctx.frames(2);
    api.clear();
    api.addPanel(chatDef(ctx.ide(), "tie-rule"));
    await ctx.frames(2);
    if (index >= 1) ctx.ide().answerApproval("allowed");
    if (index >= 2) api.addPanel({ ...tool("changes", "Changes"), position: { referencePanel: CHAT, direction: "right" }, initialWidth: SIZES.tools });
    if (index >= 3) api.addPanel({ ...termDef(ctx.ide(), "tests"), position: { referencePanel: "changes", direction: "below" }, initialHeight: SIZES.terminal });
    if (index >= 4) {
        ctx.ide().openFile(FIX, FIX_LINE);
        await ctx.find(`[data-demo='tab-file:${FIX}']`);
    }
    if (index >= 5) {
        ctx.ide().openFile(ROUTE);
        await ctx.find(`[data-demo='tab-file:${ROUTE}']`);
    }
    await ctx.frames(2);
    chatToEnd("instant");
}

/** The workspaces at the left. The space they take comes from the chat, so every group keeps the default layout's size. */
function addWorkspaces(api: DockviewApi) {
    api.addPanel({ ...tool("workspaces", "Workspaces"), position: { referencePanel: CHAT, direction: "left" }, initialWidth: SIZES.workspaces });
    api.getPanel("changes")?.group.api.setSize({ width: SIZES.tools });
    api.getPanel("workspaces")?.group.api.setSize({ width: SIZES.workspaces });
}

const chatScroller = () => document.querySelector<HTMLElement>(`${chatPanel} .overflow-y-auto`);

/**
 * The chat shows its newest turn, and its top edge falls in a gap between two blocks of it (messages, paragraphs, list
 * items, tool lines, the approval), never across a line. The nearest gap under the edge is chosen and the room under the
 * last turn grows by the few pixels that takes (--tour-align); a gap just above the edge is taken instead when the room
 * has that much to spare.
 */
function chatToEnd(behavior: ScrollBehavior) {
    const scroller = chatScroller();
    const style = document.documentElement.style;
    style.setProperty("--tour-align", "0px");
    if (!scroller) return;
    const end = scroller.scrollHeight - scroller.clientHeight;
    if (end <= 0) return;
    const origin = scroller.getBoundingClientRect().top - scroller.scrollTop;
    const all = [...scroller.querySelectorAll(".space-y-6 > *, .space-y-6 > * > *, .space-y-6 p, .space-y-6 li")];
    // Only the innermost blocks hold lines: a message spans the gaps between its own paragraphs.
    const blocks = all.filter((block) => !all.some((other) => other !== block && block.contains(other))).map((block) => {
        const box = block.getBoundingClientRect();
        return { top: box.top - origin, bottom: box.bottom - origin };
    });
    const cuts = blocks.map((block) => block.bottom + 2).filter((cut) => blocks.every((block) => block.bottom <= cut || block.top >= cut));
    const under = Math.min(...cuts.filter((cut) => cut >= end));
    const over = Math.max(...cuts.filter((cut) => cut < end && end - cut <= 16));
    let top = end;
    if (Number.isFinite(over)) top = over;
    else if (Number.isFinite(under)) {
        style.setProperty("--tour-align", `${Math.ceil(under - end)}px`);
        top = under;
    }
    scroller.scrollTo({ top: Math.round(top), behavior });
}

/**
 * A change of the dock that moves panels, played as a travel: the panels already there slide and resize to their new
 * places (their old geometry is played back to the new one), the one that arrives slides in from its side, and a tab
 * that joins a group fades in where it lands.
 */
async function travel({ ctx }: Stage, change: () => void | Promise<void>, arriving?: { panel: string; from: "left" | "right" | "below" }) {
    const scope = document.querySelector(".dv-graphite");
    const before = new Map<Element, Box>();
    scope?.querySelectorAll(".dv-view, .dv-groupview, .dv-tab").forEach((element) => before.set(element, boxOf(element)));
    await change();
    await ctx.frames(1);
    if (ctx.fast || ctx.reduce || !scope) return;
    const options: KeyframeAnimationOptions = { duration: TRAVEL, easing: easeCss };
    const fresh = arriving ? document.querySelector(`[data-demo='panel-${arriving.panel}']`)?.closest(".dv-groupview") : null;
    for (const view of scope.querySelectorAll<HTMLElement>(".dv-view")) {
        const inner = view.querySelector(":scope > .dv-groupview");
        const old = before.get(view) ?? (inner ? before.get(inner) : undefined);
        if (!old || (fresh && view.contains(fresh) && inner === fresh)) continue;
        const now = boxOf(view);
        if (same(old, now)) continue;
        const parent = (view.offsetParent ?? view.parentElement)?.getBoundingClientRect();
        if (!parent) continue;
        const from: Keyframe = {};
        const to: Keyframe = {};
        // Each view keeps the geometry its split view sets on it: left and width in a row, top and height in a column.
        if (view.style.width) {
            Object.assign(from, { left: `${old.x - parent.left}px`, width: `${old.w}px` });
            Object.assign(to, { left: view.style.left, width: view.style.width });
        }
        if (view.style.height) {
            Object.assign(from, { top: `${old.y - parent.top}px`, height: `${old.h}px` });
            Object.assign(to, { top: view.style.top, height: view.style.height });
        }
        if (Object.keys(from).length) view.animate([from, to], options);
    }
    if (fresh && arriving) {
        const offset = arriving.from === "right" ? "translateX(calc(100% + 24px))" : arriving.from === "left" ? "translateX(calc(-100% - 24px))" : "translateY(calc(100% + 24px))";
        fresh.animate([{ transform: offset, opacity: 0.5 }, { transform: "none", opacity: 1 }], options);
    }
    let order = 0;
    for (const tab of scope.querySelectorAll<HTMLElement>(".dv-tab")) {
        if (fresh?.contains(tab)) continue;
        const old = before.get(tab);
        const now = boxOf(tab);
        if (!old) {
            // Opacity only: a tab moved by a transform reads as overflowing to the dock, which then shows its overflow menu.
            tab.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 320, delay: 70 * order++, easing: easeCss, fill: "backwards" });
        } else if (Math.abs(old.x - now.x) > 0.5 && Math.abs(old.y - now.y) < 4) {
            tab.animate([{ transform: `translateX(${old.x - now.x}px)` }, { transform: "none" }], options);
        }
    }
    await ctx.wait(TRAVEL + 70 * order);
}

/** A tab that joins a group: it fades in where it lands. */
function tabIn({ ctx }: Stage, inner: Element) {
    const tab = inner.closest(".dv-tab");
    if (tab && !ctx.fast && !ctx.reduce) tab.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 320, easing: easeCss });
}

/** The pointer goes to a thing, rests a beat on it, and clicks it for real. */
async function click({ ctx, rig }: Stage, target: HTMLElement, at?: [number, number], ring = false) {
    if (ctx.fast) return target.click();
    await rig.moveTo(target, at, ring);
    ctx.check();
    await ctx.wait(220);
    rig.press();
    await ctx.wait(110);
    target.click();
}

/** The words of an agent's turn arrive a few at a time, as a stream: the rest is there but not yet said. */
async function streamWords({ ctx }: Stage, block: HTMLElement) {
    const registry = highlights();
    if (!registry || ctx.fast || ctx.reduce) return;
    const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT);
    const nodes: Text[] = [];
    while (walker.nextNode()) nodes.push(walker.currentNode as Text);
    if (!nodes.length) return;
    const stops: { node: Text; offset: number }[] = [{ node: nodes[0], offset: 0 }];
    for (const node of nodes) for (const word of node.data.matchAll(/\S+/g)) stops.push({ node, offset: (word.index ?? 0) + word[0].length });
    const end = nodes[nodes.length - 1];
    // Inline code keeps its chip hidden until the stream reaches it.
    const chips = [...block.querySelectorAll<HTMLElement>("code")];
    chips.forEach((chip) => chip.style.setProperty("background", "transparent"));
    try {
        for (let index = 1; index < stops.length; index++) {
            const said = stops[index];
            const unsaid = new Range();
            unsaid.setStart(said.node, said.offset);
            unsaid.setEnd(end, end.data.length);
            const arriving = new Range();
            const from = stops[Math.max(0, index - 3)];
            arriving.setStart(from.node, from.offset);
            arriving.setEnd(said.node, said.offset);
            registry.set("tour-unsaid", new Highlight(unsaid));
            registry.set("tour-arriving", new Highlight(arriving));
            for (const chip of chips) if (chip.contains(said.node) || said.node.compareDocumentPosition(chip) & Node.DOCUMENT_POSITION_PRECEDING) chip.style.removeProperty("background");
            await ctx.wait(34 + ((index * 37) % 5) * 8);
        }
        await ctx.wait(140);
    } finally {
        registry.delete("tour-unsaid");
        registry.delete("tour-arriving");
        chips.forEach((chip) => chip.style.removeProperty("background"));
    }
}

/** Types into an input of the window as a person does, a letter at a time, through the input's own value setter. */
async function typeInto({ ctx }: Stage, input: HTMLInputElement, text: string) {
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
    if (!setter) return;
    const write = (value: string) => {
        setter.call(input, value);
        input.dispatchEvent(new Event("input", { bubbles: true }));
    };
    if (ctx.fast) return write(text);
    for (let index = 1; index <= text.length; index++) {
        write(text.slice(0, index));
        await ctx.wait(58 + ((index * 37) % 5) * 11);
    }
}

const centerGroup = () => document.querySelector(`[data-demo='tab-${CHAT}']`)?.closest(".dv-groupview") ?? null;
const groupOf = (panel: string) => document.querySelector(`[data-demo='panel-${panel}']`)?.closest(".dv-groupview") ?? null;
const visible = (element: Element | null | undefined): element is Element => !!element && element.getClientRects().length > 0;
const grow = (box: Box, by: number): Box => ({ x: box.x - by, y: box.y - by, w: box.w + by * 2, h: box.h + by * 2 });

/** What the light falls on in each step: the panel it adds, or the thing done in it. Nothing at the end: the whole window is theirs. */
function focusOf(index: number): Box | null {
    if (index === 0) {
        const turn = document.querySelector(asking);
        const approval = turn?.querySelector("[data-demo='approval']");
        const group = centerGroup();
        if (turn && visible(approval)) return grow(boxOf(turn), 14);
        return group ? boxOf(group) : null;
    }
    if (index === 1) return visible(groupOf("changes")) ? boxOf(groupOf("changes")!) : null;
    if (index === 2) return visible(groupOf("term:tests")) ? boxOf(groupOf("term:tests")!) : null;
    if (index === 3) {
        const editor = document.querySelector("[data-demo^='panel-file:']");
        const group = visible(editor) ? editor.closest(".dv-groupview") : groupOf("changes");
        return group ? boxOf(group) : null;
    }
    if (index === 4) {
        const palette = document.querySelector("[role='dialog'][aria-label='Command palette']");
        if (visible(palette)) return boxOf(palette);
        const group = centerGroup();
        return group ? boxOf(group) : null;
    }
    return null;
}

const scripts: ((stage: Stage) => Promise<void>)[] = [
    // 1. The chat. The setup's Get started tab closes into it; the agent's turn streams and asks; the pointer clicks Allow.
    async (stage) => {
        const { ctx, rig, hold, setScene, setStatus, setCardShown, setHandOff, setGround, unveil } = stage;
        if (stage.handOff) {
            const tab = await ctx.find(`[data-demo='tab-${CHAT}']`);
            const group = tab.closest(".dv-groupview");
            const bar = group?.querySelector(".dv-tabs-and-actions-container");
            const real = tab.closest(".dv-tab");
            if (group && bar && real) {
                const style = getComputedStyle(group);
                setGround({ group: boxOf(group), bar: bar.getBoundingClientRect().height, tab: boxOf(real), radius: style.borderRadius, shadow: style.boxShadow, chatTitle: ctx.ide().chat.title });
                setHandOff("open");
                await ctx.frames(2);
                unveil();
                await ctx.wait(700);
                setHandOff("joined");
                await hold("handoff");
                await ctx.wait(650);
                setHandOff("closing");
                await ctx.wait(560);
                setHandOff("gone");
            }
            unveil();
        }
        chatToEnd("instant");
        setCardShown(true);
        await ctx.wait(650);
        setScene((now) => ({ ...now, chat: "stream" }));
        await ctx.frames(2);
        chatToEnd(ctx.reduce ? "instant" : "smooth");
        const words = await ctx.find(`${asking} > :first-child`);
        await streamWords(stage, words);
        setScene((now) => ({ ...now, chat: "ask" }));
        await ctx.frames(2);
        chatToEnd(ctx.reduce ? "instant" : "smooth");
        await ctx.wait(800);
        // Raycast's lesson: the person may do it first. A real click on Allow, Always allow or Deny is taken as it is.
        if (ctx.ide().approval === "pending") {
            const allow = await ctx.find("[data-demo='allow']");
            if (!ctx.fast) await rig.moveTo(allow, undefined, true);
            await hold("shot");
            if (ctx.ide().approval === "pending") await click(stage, allow, undefined, true);
        }
        setStatus("wait");
        for (let tries = 0; tries < 60 && !ctx.fast; tries++) {
            const chat = ctx.ide().chats.find((item) => item.id === "tie-rule");
            if (chat && chat.state !== "working" && chat.messages.length > 4) break;
            await ctx.wait(100);
        }
        setStatus("run");
        await ctx.frames(2);
        chatToEnd(ctx.reduce ? "instant" : "smooth");
        await ctx.wait(500);
    },
    // 2. Changes. The tab joins at the right of the chat, as the default layout has it, and a click opens the diff.
    async (stage) => {
        const { ctx, hold, setScene, setCardShown } = stage;
        setScene((now) => ({ ...now, changes: "list" }));
        await ctx.frames(1);
        const api = await ctx.dock();
        await travel(stage, () => void api.addPanel({ ...tool("changes", "Changes"), position: { referencePanel: CHAT, direction: "right" }, initialWidth: SIZES.tools }), { panel: "changes", from: "right" });
        setCardShown(true);
        chatToEnd(ctx.reduce ? "instant" : "smooth");
        await ctx.wait(700);
        const row = await ctx.find(`${changesPanel} button[title='${FIX}']`);
        await click(stage, row, [0.28, 0.55]);
        setScene((now) => ({ ...now, changes: "open" }));
        await ctx.wait(900);
        await hold("shot");
    },
    // 3. The terminal. It joins under Changes; the pointer clicks into it, a command is typed, and the tests run on Home Mac.
    async (stage) => {
        const { ctx, rig, hold, setScene, setStatus, setCardShown } = stage;
        setScene((now) => ({ ...now, term: "idle" }));
        await ctx.frames(1);
        const api = await ctx.dock();
        await travel(stage, () => void api.addPanel({ ...termDef(ctx.ide(), "tests"), position: { referencePanel: "changes", direction: "below" }, initialHeight: SIZES.terminal }), { panel: "term:tests", from: "below" });
        setCardShown(true);
        await ctx.wait(500);
        const prompt = await ctx.find(`${termBox} > div:last-child`);
        if (!ctx.fast) {
            await rig.moveTo(prompt, [0.5, 0.6]);
            await ctx.wait(160);
            rig.press();
            await ctx.wait(240);
            rig.hide();
        }
        const style = document.documentElement.style;
        setScene((now) => ({ ...now, term: "typing" }));
        for (let index = 0; index <= copy.command.length && !ctx.fast; index++) {
            style.setProperty("--tour-typed", JSON.stringify(copy.command.slice(0, index)));
            await ctx.wait(index === 0 ? 260 : 46 + ((index * 37) % 5) * 10);
        }
        await ctx.wait(280);
        setStatus("wait");
        const box = await ctx.find(termBox);
        const lines = ctx.ide().terminals.find((terminal) => terminal.id === "tests")?.lines ?? [];
        for (let shown = 1; shown <= lines.length && !ctx.fast; shown++) {
            setScene((now) => ({ ...now, term: "running", lines: shown }));
            await ctx.frames(1);
            box.scrollTop = box.scrollHeight;
            // The picture: the command typed, its first results arriving, the card waiting on Home Mac.
            if (shown === 7) await hold("shot", 120);
            const kind = lines[shown]?.kind;
            await ctx.wait(shown === 1 ? 420 : kind === "ok" || kind === "head" ? 150 : kind === "out" && !lines[shown]?.text ? 60 : 90);
        }
        style.removeProperty("--tour-typed");
        setScene((now) => ({ ...now, term: "plain" }));
        await ctx.frames(1);
        box.scrollTop = box.scrollHeight;
        setStatus("run");
        await ctx.wait(400);
    },
    // 4. The editor. A click on the line the agent fixed, in the diff, opens the file there, as a tab beside the chat.
    async (stage) => {
        const { ctx, hold, setCardShown, setScene } = stage;
        setCardShown(true);
        await ctx.wait(600);
        const line = await ctx.find(`${changesPanel} button[title='Open at line ${FIX_LINE}']`);
        await click(stage, line, [0.3, 0.55]);
        tabIn(stage, await ctx.find(`[data-demo='tab-file:${FIX}']`));
        // The editor is in front now: the chat behind it gives back its room.
        setScene((now) => ({ ...now, room: false }));
        // The picture is taken while the line the agent fixed still glows.
        await hold("shot", 150);
        await ctx.wait(1400);
    },
    // 5. ⌘P. The command bar opens on its keys, a word is typed, and a row is chosen: the file opens as a tab.
    async (stage) => {
        const { ctx, rig, hold, setKeys, setCardShown } = stage;
        setCardShown(true);
        await ctx.wait(500);
        if (!ctx.fast) {
            // Under the place the command bar opens, centered on the window as the bar is, so the two never overlap.
            setKeys({ keys: ["⌘", "P"], at: { x: window.innerWidth / 2, y: Math.round(window.innerHeight * 0.6) } });
            await ctx.wait(620);
        }
        stage.ownPalette();
        openPalette("");
        await ctx.wait(240);
        setKeys(null);
        const input = await ctx.find<HTMLInputElement>("[role='dialog'] input");
        await ctx.wait(200);
        await typeInto(stage, input, copy.search);
        await ctx.wait(450);
        const row = await ctx.find("[role='dialog'] [role='option']", (option) => option.textContent?.includes("route.ts") ?? false);
        if (!ctx.fast) await rig.moveTo(row, [0.26, 0.58]);
        await hold("shot");
        await click(stage, row, [0.26, 0.58]);
        tabIn(stage, await ctx.find(`[data-demo='tab-file:${ROUTE}']`));
        await ctx.wait(1100);
    },
    // 6. The end. The rest of the default layout arrives: the workspaces at the left, the other tools, chats and
    // terminal as tabs of their groups. The window is the person's own from here, and the card says so.
    async (stage) => {
        const { ctx, rig, hold, setCardShown, setStatus, setScene } = stage;
        rig.hide();
        const api = await ctx.dock();
        await travel(stage, () => addWorkspaces(api), { panel: "workspaces", from: "left" });
        await ctx.wait(160);
        await travel(stage, () => {
            const ide = ctx.ide();
            for (const def of [tool("files", "Files"), tool("checks", "Checks"), tool("search", "Search")]) api.addPanel({ ...def, position: { referencePanel: "changes" }, inactive: true });
            ide.chats.slice(1).forEach((chat, index) => api.addPanel({ ...chatDef(ide, chat.id), position: { referencePanel: CHAT, index: index + 1 }, inactive: true }));
            ide.terminals.slice(1).forEach((terminal) => api.addPanel({ ...termDef(ide, terminal.id), position: { referencePanel: "term:tests" }, inactive: true }));
            api.getPanel(CHAT)?.api.setActive();
        });
        await ctx.wait(240);
        setScene((now) => ({ ...now, room: false, end: true }));
        await ctx.frames(2);
        chatToEnd(ctx.reduce || ctx.fast ? "instant" : "smooth");
        setStatus("done");
        setCardShown(true);
        await ctx.wait(500);
        await hold("shot");
    },
];
