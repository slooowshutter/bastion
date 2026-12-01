"use client";

// What the tour draws over the real window: the pointer that does each step's one thing, the caption card,
// the keys of a shortcut, and the "Get started" tab of the setup as it closes into the chat.
// Every color is a variable of the theme in front; the pointer is the Mac's own arrow, black and white.

import { AnimatePresence, motion, useReducedMotion, useTransform, type MotionValue } from "framer-motion";
import { Check, Plus, X } from "lucide-react";
import { useEffect, useRef, type CSSProperties } from "react";
import { AgentMark } from "../../landing/parts";
import { copy as setupCopy, repos, steps as setupSteps, tools } from "../content";
import { useFlow } from "../flow";
import { Button, ChosenProject, Spinner, TourLine, o } from "../parts";
import { chapterName, copy, type Step } from "./content";

/** The dock's own ease (v11-graphite-dock.tsx), for every travel of the tour. */
export const ease: [number, number, number, number] = [0.2, 0, 0, 1];
export const easeCss = "cubic-bezier(0.2, 0, 0, 1)";
const clamp = (value: number, low = 0, high = 1) => Math.min(high, Math.max(low, value));
const inOut = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);

export type Box = { x: number; y: number; w: number; h: number };
export const boxOf = (element: Element): Box => {
    const rect = element.getBoundingClientRect();
    return { x: rect.left, y: rect.top, w: rect.width, h: rect.height };
};

// The pointer ----------------------------------------------------------------------------------------------

/**
 * The tour's pointer, outside React: it travels to a thing of the window in time, on a slight arc, presses it,
 * and rings it in the theme's accent while it is the thing being done. With reduced motion it jumps.
 */
export class PointerRig {
    arrow: HTMLDivElement | null = null;
    ripple: HTMLDivElement | null = null;
    ring: HTMLDivElement | null = null;
    reduce = false;
    private x = 0;
    private y = 0;
    private alpha = 0;
    private shown = false;
    private pressAt = -1;
    private raf = 0;
    private last = 0;
    private move: { fromX: number; fromY: number; target: HTMLElement; at: [number, number]; ring: boolean; start: number; duration: number; done: () => void } | null = null;
    private ringOn: { target: HTMLElement; until: number } | null = null;

    start() {
        const tick = (time: number) => {
            this.raf = requestAnimationFrame(tick);
            const dt = Math.min(64, time - (this.last || time));
            this.last = time;
            this.frame(time, dt);
        };
        this.raf = requestAnimationFrame(tick);
    }

    stop() {
        cancelAnimationFrame(this.raf);
    }

    /** Where the pointer lands on a thing: a little right of and below its middle, as a hand lands. */
    private spot(target: HTMLElement, at: [number, number]) {
        const box = boxOf(target);
        return { x: box.x + box.w * at[0], y: box.y + Math.min(box.h * at[1], box.h - 4) };
    }

    /** Shows the pointer where it is, or at a place, fading in. */
    show(x?: number, y?: number) {
        if (x !== undefined && y !== undefined) {
            this.x = x;
            this.y = y;
        }
        this.shown = true;
    }

    hide() {
        this.shown = false;
        this.move?.done();
        this.move = null;
        this.ringOn = null;
    }

    /** Travels to a thing; resolves on arrival. A button the step is about is ringed while the pointer rests on it. */
    moveTo(target: HTMLElement, at: [number, number] = [0.6, 0.62], ring = false): Promise<void> {
        return new Promise((resolve) => {
            this.move?.done();
            const to = this.spot(target, at);
            if (!this.shown) {
                // It comes in from a little below and to the right of where it goes, never from a corner.
                this.x = to.x + 150;
                this.y = to.y + 110;
                this.alpha = 0;
                this.shown = true;
            }
            const distance = Math.hypot(to.x - this.x, to.y - this.y);
            if (this.reduce || distance < 2) {
                this.x = to.x;
                this.y = to.y;
                this.alpha = 1;
                this.ringOn = ring ? { target, until: Infinity } : null;
                return resolve();
            }
            this.ringOn = null;
            this.move = { fromX: this.x, fromY: this.y, target, at, ring, start: performance.now(), duration: clamp(distance * 0.9, 420, 900), done: resolve };
        });
    }

    /** A click: the arrow dips, a ripple opens, and the ring fades over a second. */
    press() {
        this.pressAt = performance.now();
        if (this.ringOn) this.ringOn.until = performance.now() + 900;
        const dot = this.ripple;
        if (dot && !this.reduce) {
            dot.classList.remove("tour-ripple");
            void dot.offsetWidth;
            dot.classList.add("tour-ripple");
        }
    }

    private frame(time: number, dt: number) {
        const move = this.move;
        if (move) {
            const u = clamp((time - move.start) / move.duration);
            const e = inOut(u);
            const to = this.spot(move.target, move.at);
            const arc = Math.sin(e * Math.PI) * Math.min(42, Math.hypot(to.x - move.fromX, to.y - move.fromY) * 0.12);
            this.x = move.fromX + (to.x - move.fromX) * e;
            this.y = move.fromY + (to.y - move.fromY) * e - arc;
            if (u >= 1) {
                this.move = null;
                if (move.ring) this.ringOn = { target: move.target, until: Infinity };
                move.done();
            }
        }
        const want = this.shown ? 1 : 0;
        this.alpha = this.reduce ? want : this.alpha + (want - this.alpha) * (1 - Math.exp(-dt / 110));
        if (this.arrow) {
            const pressed = time - this.pressAt < 170 ? 0.86 : 1;
            this.arrow.style.transform = `translate3d(${this.x}px, ${this.y}px, 0) scale(${pressed})`;
            this.arrow.style.opacity = String(this.alpha);
        }
        if (this.ripple) this.ripple.style.transform = `translate3d(${this.x}px, ${this.y}px, 0)`;
        if (this.ring) {
            const on = this.ringOn;
            const target = on && on.target.isConnected && time < on.until ? on.target : null;
            if (target && this.shown) {
                const box = boxOf(target);
                const grow = 3;
                const radius = parseFloat(getComputedStyle(target).borderTopLeftRadius) || 8;
                const style = this.ring.style;
                style.transform = `translate3d(${box.x - grow}px, ${box.y - grow}px, 0)`;
                style.width = `${box.w + grow * 2}px`;
                style.height = `${box.h + grow * 2}px`;
                style.borderRadius = `${radius + grow}px`;
                style.opacity = String(on!.until === Infinity ? 1 : clamp((on!.until - time) / 450));
            } else {
                this.ring.style.opacity = "0";
            }
        }
    }
}

/** The Mac's arrow, as the landing page draws it. */
function Arrow() {
    return (
        <svg width="22" height="26" viewBox="0 0 22 26" fill="none" style={{ filter: "drop-shadow(0 3px 5px rgba(0,0,0,0.45))", marginLeft: -3, marginTop: -2 }} aria-hidden>
            <path d="M3 2.2v19.1l5.1-4.6 3.2 7.3 3.3-1.4-3.2-7.2 6.9-.5L3 2.2Z" fill="#000" stroke="#fff" strokeWidth="1.4" strokeLinejoin="round" />
        </svg>
    );
}

export function PointerLayer({ rig }: { rig: PointerRig }) {
    const reduce = useReducedMotion();
    useEffect(() => {
        rig.reduce = !!reduce;
    }, [rig, reduce]);
    useEffect(() => {
        rig.start();
        return () => rig.stop();
    }, [rig]);
    return (
        <div className="pointer-events-none fixed inset-0 z-[90] overflow-clip" aria-hidden>
            <div ref={(element) => void (rig.ring = element)} className="absolute left-0 top-0 opacity-0" style={{ boxShadow: "0 0 0 1.5px color-mix(in srgb, var(--theme-accent) 85%, transparent), 0 0 0 5px color-mix(in srgb, var(--theme-accent) 16%, transparent)" }} />
            <div ref={(element) => void (rig.ripple = element)} className="absolute left-0 top-0 size-0">
                <span className="tour-ripple-dot" />
            </div>
            <div ref={(element) => void (rig.arrow = element)} className="absolute left-0 top-0 origin-top-left opacity-0" style={{ willChange: "transform" }}>
                <Arrow />
            </div>
        </div>
    );
}

// The caption card ------------------------------------------------------------------------------------------

export type CardState = {
    step: Step;
    index: number;
    count: number;
    /** "run": the step's thing is under way; "wait": it waits on something, named by `wait`; "done": Next is there. */
    status: "run" | "wait" | "done";
    /** 0 to 1: the time left before the tour goes on by itself, when it plays. */
    countdown: MotionValue<number>;
    playing: boolean;
};

export const CARD_WIDTH = 344;

/**
 * One quiet card: the chapter as the landing names it, the step's title, one sentence, where the tour is,
 * and the way on. It is placed by the stage where it covers nothing being done, and travels when it moves.
 */
export function CaptionCard({ state, at, visible, onSkip, onNext, onStart, onAgain, cardRef }: { state: CardState; at: { x: number; y: number; w: number }; visible: boolean; onSkip: () => void; onNext: () => void; onStart: () => void; onAgain: () => void; cardRef: React.Ref<HTMLDivElement> }) {
    const reduce = useReducedMotion();
    const { step, index, count, status, countdown, playing } = state;
    const end = index === count - 1;
    const fill = useTransform(countdown, (value) => `scaleX(${value})`);
    return (
        <AnimatePresence>
            {visible ? (
                <motion.section
                    ref={cardRef}
                    key="card"
                    role="dialog"
                    aria-label={`Tour, step ${index + 1} of ${count}: ${step.title}`}
                    data-tour-card
                    initial={{ opacity: 0, x: at.x, y: at.y + (reduce ? 0 : 8), scale: reduce ? 1 : 0.985, width: at.w }}
                    animate={{ opacity: 1, x: at.x, y: at.y, scale: 1, width: at.w }}
                    exit={{ opacity: 0, y: at.y + (reduce ? 0 : 6), transition: { duration: reduce ? 0 : 0.16 } }}
                    transition={{ duration: reduce ? 0 : 0.5, ease, opacity: { duration: reduce ? 0 : 0.22 } }}
                    className="pointer-events-auto fixed left-0 top-0 z-[80] overflow-hidden"
                    style={{
                        borderRadius: "max(12px, var(--theme-panel-radius, 14px))",
                        background: o.raised,
                        color: o.text,
                        boxShadow: "0 0 0 1px color-mix(in srgb, var(--theme-text) 10%, transparent), 0 30px 60px -18px rgba(0,0,0,0.72), 0 8px 18px -8px rgba(0,0,0,0.5)",
                    }}
                >
                    <AnimatePresence mode="wait" initial={false}>
                        <motion.div key={step.id} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: reduce ? 0 : 0.14 }} className={end ? "px-5 pb-[18px] pt-4" : "px-[18px] pb-4 pt-[15px]"}>
                            <div className="flex items-center gap-2 text-[12.5px]" style={{ color: o.soft }}>
                                <AgentMark seed="bastion" size={14} tile={false} />
                                <span>{chapterName(step)}</span>
                                <span className="ml-auto">
                                    <Progress index={index} count={count} />
                                </span>
                            </div>
                            <h2 className={`text-balance font-medium tracking-[-0.01em] ${end ? "mt-2.5 text-[18px] leading-6" : "mt-2 text-[15.5px] leading-[21px]"}`} style={{ color: o.text }}>
                                {step.title}
                            </h2>
                            <p className={`text-pretty ${end ? "mt-1.5 max-w-[600px] text-[13.5px] leading-5" : "mt-1.5 text-[13px] leading-[19px]"}`} style={{ color: o.soft }}>
                                {step.body}
                            </p>
                            {end ? (
                                // Where the first agent starts sits beside the buttons when the card is wide, and under them when it is not.
                                <div className={`mt-[18px] flex ${at.w >= 600 ? "items-center gap-2" : "flex-col items-start gap-2.5"}`}>
                                    <span className="flex items-center gap-2">
                                        <Button kind="primary" onClick={onStart}>
                                            {copy.start}
                                        </Button>
                                        <Button kind="quiet" onClick={onAgain}>
                                            {copy.again}
                                        </Button>
                                    </span>
                                    <span className={`text-[12.5px] ${at.w >= 600 ? "ml-auto pl-4" : ""}`} style={{ color: o.mute }}>
                                        {copy.where}
                                    </span>
                                </div>
                            ) : (
                                <div className="mt-4 flex h-[30px] items-center gap-3 whitespace-nowrap">
                                    <button type="button" onClick={onSkip} className="-ml-2 h-[30px] rounded-[var(--theme-button-radius,8px)] px-2 text-[13px] transition-colors duration-150 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)]" style={{ color: o.mute }}>
                                        {copy.skip}
                                    </button>
                                    <span className="ml-auto" />
                                    {status === "wait" && step.wait ? (
                                        <span className="flex h-[30px] items-center gap-2 text-[12.5px]" style={{ color: o.soft }} role="status">
                                            <Spinner size={12} />
                                            {step.wait}
                                        </span>
                                    ) : (
                                        <button
                                            type="button"
                                            onClick={onNext}
                                            data-tour-next
                                            className="relative h-[30px] overflow-hidden px-3.5 text-[13px] font-medium transition-[filter,background-color,color] duration-200 hover:brightness-[1.08]"
                                            style={{ borderRadius: o.button, ...(status === "done" ? { background: o.text, color: o.ink } : { background: "color-mix(in srgb, var(--theme-text) 9%, transparent)", color: o.text }) }}
                                        >
                                            {/* The time before the tour goes on by itself, as a shade that fills the button. */}
                                            {status === "done" && playing ? <motion.span aria-hidden className="absolute inset-0 origin-left" style={{ transform: fill, background: "color-mix(in srgb, var(--theme-ink) 13%, transparent)" }} /> : null}
                                            <span className="relative">{copy.next}</span>
                                        </button>
                                    )}
                                </div>
                            )}
                        </motion.div>
                    </AnimatePresence>
                </motion.section>
            ) : null}
        </AnimatePresence>
    );
}

/** Where the tour is: a dot for each step, the one in front drawn long, then "2 of 6". */
function Progress({ index, count }: { index: number; count: number }) {
    return (
        <span className="flex items-center gap-2.5">
            <span className="flex items-center gap-1" aria-hidden>
                {Array.from({ length: count }, (_, at) => (
                    <span
                        key={at}
                        className="h-[5px] rounded-full transition-[background-color,width] duration-300"
                        style={{ width: at === index ? 16 : 5, background: at === index ? o.text : at < index ? "color-mix(in srgb, var(--theme-text) 45%, transparent)" : "color-mix(in srgb, var(--theme-text) 16%, transparent)" }}
                    />
                ))}
            </span>
            <span className="text-[12.5px] tabular-nums" style={{ color: o.mute }}>
                {copy.of(index + 1, count)}
            </span>
        </span>
    );
}

// The light on the step's panel -------------------------------------------------------------------------------

/** The rest of the window steps back a little around the panel of the step, so the eye goes where the thing happens. */
export function Spotlight({ box }: { box: Box | null }) {
    const reduce = useReducedMotion();
    const last = useRef<Box | null>(null);
    if (box) last.current = box;
    const at = box ?? last.current;
    const moving = reduce ? "opacity 200ms ease" : `opacity 360ms ease, left 520ms ${easeCss}, top 520ms ${easeCss}, width 520ms ${easeCss}, height 520ms ${easeCss}`;
    return (
        <div className="pointer-events-none fixed inset-0 z-[65] overflow-hidden" aria-hidden>
            <div
                className="absolute"
                style={{
                    left: at?.x ?? 0,
                    top: at?.y ?? 0,
                    width: at?.w ?? 0,
                    height: at?.h ?? 0,
                    opacity: box ? 1 : 0,
                    borderRadius: "max(10px, var(--theme-panel-radius, 14px))",
                    boxShadow: "0 0 0 200vmax color-mix(in srgb, var(--theme-window) 46%, transparent)",
                    transition: moving,
                }}
            />
        </div>
    );
}

// The keys of a shortcut --------------------------------------------------------------------------------------

/** The keys the tour presses, shown large for a moment where the eye already is, as a screen recording shows them. */
export function KeyCaps({ keys, at }: { keys: string[] | null; at: { x: number; y: number } }) {
    const reduce = useReducedMotion();
    return (
        <AnimatePresence>
            {keys ? (
                <motion.div
                    key={keys.join("")}
                    initial={{ opacity: 0, y: reduce ? 0 : 6, scale: reduce ? 1 : 0.96 }}
                    animate={{ opacity: 1, y: 0, scale: 1 }}
                    exit={{ opacity: 0, transition: { duration: reduce ? 0 : 0.22 } }}
                    transition={{ duration: reduce ? 0 : 0.2, ease }}
                    className="pointer-events-none fixed z-[85] flex -translate-x-1/2 items-center gap-2"
                    style={{ left: at.x, top: at.y }}
                    aria-hidden
                >
                    {keys.map((key, index) => (
                        <motion.kbd
                            key={key}
                            initial={{ y: 0 }}
                            animate={{ y: reduce ? 0 : [0, 2, 0] }}
                            transition={{ duration: 0.22, delay: 0.16 + index * 0.06, ease }}
                            className="flex h-[52px] min-w-[52px] items-center justify-center px-3.5 font-system text-[22px] font-medium"
                            style={{
                                borderRadius: 12,
                                background: o.raised,
                                color: o.text,
                                boxShadow: "inset 0 -2px 0 color-mix(in srgb, var(--theme-window) 55%, transparent), 0 0 0 1px color-mix(in srgb, var(--theme-text) 10%, transparent), 0 18px 40px -14px rgba(0,0,0,0.7)",
                            }}
                        >
                            {key}
                        </motion.kbd>
                    ))}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

// The hand-off: the "Get started" tab of the setup closes into the chat -----------------------------------------

/** "open": the setup's tab, done, as the person left it. "joined": the chat tab has joined it. "closing": it closes into the chat. */
export type HandOff = "open" | "joined" | "closing" | "gone";

/** The real group and tab the layer stands on, measured in the window, so the chat tab lands exactly on the real one. */
export type Ground = { group: Box; bar: number; tab: Box; radius: string; shadow: string; chatTitle: string };

const tabFace = (active: boolean): CSSProperties => ({
    height: "100%",
    borderRadius: "var(--theme-tab-radius, 8px)",
    background: active ? "var(--theme-tab-active, var(--theme-press))" : "transparent",
    boxShadow: active ? "var(--theme-tab-shadow, none)" : "none",
    color: active ? o.text : o.soft,
});

export function GetStartedLayer({ phase, ground }: { phase: HandOff; ground: Ground | null }) {
    const reduce = useReducedMotion();
    const travel = { duration: reduce ? 0 : 0.42, ease };
    const closing = phase === "closing";
    return (
        <AnimatePresence>
            {ground && phase !== "gone" ? <HandOffLayer key="hand-off" ground={ground} closing={closing} joined={phase !== "open"} travel={travel} fade={reduce ? 0 : 0.22} /> : null}
        </AnimatePresence>
    );
}

/** First the setup fades to an empty panel, then the layer lifts off the real chat: never the two pages at once. */
function HandOffLayer({ ground, closing, joined, travel, fade }: { ground: Ground; closing: boolean; joined: boolean; travel: { duration: number; ease: typeof ease }; fade: number }) {
    const { group, bar, tab } = ground;
    return (
        <motion.div
            className="pointer-events-none fixed z-[70] overflow-hidden"
            style={{ left: group.x, top: group.y, width: group.w, height: group.h, borderRadius: ground.radius, boxShadow: ground.shadow }}
            initial={false}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0, transition: { duration: fade, ease } }}
            aria-hidden
        >
            {/* The tab bar, drawn with the theme's own tab: its height, corners, fill and edge, as the dock draws it. */}
            <div className="absolute inset-x-0 top-0" style={{ height: bar, background: "var(--theme-frame)", boxShadow: "inset 0 -1px var(--theme-tab-line, var(--theme-line))" }}>
                <div className="absolute flex items-stretch" style={{ left: tab.x - group.x, top: tab.y - group.y, height: tab.h }}>
                    <motion.div className="flex overflow-hidden" initial={false} animate={{ width: closing ? 0 : "auto", opacity: closing ? 0 : 1, marginRight: closing ? 0 : 2 }} transition={travel}>
                        <span className="flex items-center gap-2 whitespace-nowrap pl-2.5 pr-1 text-[13px]" style={tabFace(!closing)}>
                            <AgentMark seed="bastion" size={15} tile={false} />
                            {copy.getStarted}
                            <span className="flex size-5 items-center justify-center rounded-md" style={{ color: o.mute }}>
                                <X size={13} strokeWidth={1.6} />
                            </span>
                        </span>
                    </motion.div>
                    <motion.div className="flex overflow-hidden" initial={{ width: 0, opacity: 0 }} animate={{ width: joined ? "auto" : 0, opacity: joined ? 1 : 0 }} transition={travel}>
                        <span className="flex items-center gap-2 whitespace-nowrap px-2.5 text-[13px]" style={tabFace(closing)}>
                            {ground.chatTitle}
                            <span className="size-[10px] shrink-0 animate-spin rounded-full border-[1.5px] [animation-duration:1.6s] motion-reduce:animate-none" style={{ borderColor: "color-mix(in srgb, var(--theme-soft) 28%, transparent)", borderTopColor: o.soft }} />
                            <span className="-mr-1.5 flex size-5 items-center justify-center rounded-md" style={{ color: o.mute, opacity: closing ? 1 : 0 }}>
                                <X size={13} strokeWidth={1.6} />
                            </span>
                        </span>
                    </motion.div>
                    <span className="flex items-center pl-2 pr-1" style={{ color: o.mute }}>
                        <span className="flex size-7 items-center justify-center">
                            <Plus size={15} strokeWidth={1.6} />
                        </span>
                    </span>
                </div>
            </div>
            {/* The setup, done: what the person saw when they chose Start the tour. It fades into the chat underneath. */}
            <div className="absolute inset-x-0 bottom-0" style={{ top: bar, background: "var(--theme-work)" }}>
                <motion.div className="h-full" initial={false} animate={{ opacity: closing ? 0 : 1, scale: closing ? 0.995 : 1 }} transition={{ duration: fade, ease }}>
                    <SetupDone />
                </motion.div>
            </div>
        </motion.div>
    );
}

/** The Get started tab at its last moment, as onboarding/v2-checklist.tsx draws it: every step ticked, the tour chosen. */
function SetupDone() {
    const { flow, act } = useFlow("chosen");
    const summaries: Record<string, string> = { where: "Home Mac", tools: `${tools.length} of ${tools.length} ready`, project: repos[0].name };
    return (
        <div className="grid h-full grid-cols-[minmax(380px,420px)_1fr]">
            <div className="flex min-h-0 flex-col px-8 pb-7 pt-9" style={{ boxShadow: `inset -1px 0 0 ${o.line}` }}>
                <h2 className="text-[22px] font-semibold leading-7 tracking-[-0.015em]" style={{ color: o.text }}>
                    {copy.setUp}
                </h2>
                <p className="mt-1 text-[13.5px]" style={{ color: o.mute }}>
                    {setupCopy.welcome.length}
                </p>
                <div className="mt-5 flex items-center gap-3">
                    <span className="relative h-[4px] flex-1 overflow-hidden rounded-full" style={{ background: o.accent }} />
                    <span className="text-[12px] tabular-nums" style={{ color: o.mute }}>
                        {setupSteps.length} of {setupSteps.length} done
                    </span>
                </div>
                <ol className="mt-6 flex flex-col gap-1">
                    {setupSteps.map((item) => (
                        <li key={item.id} className="flex h-11 items-center gap-3 rounded-[10px] px-3.5 text-[14px]" style={{ color: o.soft }}>
                            <span className="flex size-[18px] shrink-0 items-center justify-center rounded-full" style={{ background: "color-mix(in srgb, var(--theme-text) 14%, transparent)", color: o.text }}>
                                <Check size={11} strokeWidth={2.6} />
                            </span>
                            <span className="flex-1">{item.label}</span>
                            {summaries[item.id] ? (
                                <span className="text-[12.5px]" style={{ color: o.mute }}>
                                    {summaries[item.id]}
                                </span>
                            ) : null}
                        </li>
                    ))}
                </ol>
                <div className="mt-3 rounded-[12px] px-3.5 pb-4 pt-3.5" style={{ background: o.tint }}>
                    <TourLine framed={false} />
                    <div className="mt-4 flex items-center gap-2 pl-[48px]">
                        <Button kind="primary" style={{ filter: "brightness(0.9)" }}>
                            {setupCopy.tour.start}
                        </Button>
                        <Button kind="quiet">{setupCopy.tour.skip}</Button>
                    </div>
                </div>
            </div>
            <div className="min-h-0 overflow-hidden">
                <div className="mx-auto w-full max-w-[700px] px-12 pb-12 pt-10">
                    <h3 className="mb-6 text-[17px] font-medium tracking-[-0.01em]" style={{ color: o.text }}>
                        {setupCopy.project.chosenTitle}
                    </h3>
                    <ChosenProject flow={flow} act={act} />
                </div>
            </div>
        </div>
    );
}
