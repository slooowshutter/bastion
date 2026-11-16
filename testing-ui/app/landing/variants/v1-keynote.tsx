"use client";

// Keynote: the page of a product launch. One centered column of very large type over the app, which fills the width and
// runs off the bottom of the screen. A headline word that is a piece of the app starts huge in the middle of the screen,
// then the camera pulls back out of it. Quiet everywhere else: one glow of the theme's accent, no boxes.

import { AnimatePresence, motion, useReducedMotion, useTransform } from "framer-motion";
import { useEffect, useState } from "react";
import { brand, chapters } from "../content";
import { ChapterBlock } from "../blocks";
import { AgentMark, ThemeSwatches, useThemeName } from "../parts";
import { APP, ChapterSection, ChapterTitle, useTour, useTourLayout, type Chapter, type TourLayout } from "../tour";

const NAV = 56;
const display = "font-[family-name:var(--theme-font-display)]";
const ratio = APP.h / APP.w;

/** Where the text ends and the app begins, from the top of the screen. */
const zoneTop = (vh: number, narrow: boolean) => (narrow ? Math.round(vh * 0.47) : Math.max(338, Math.round(vh * 0.4)));

const layout: TourLayout = {
    shadow: "0 60px 140px -40px rgba(0,0,0,0.8), 0 0 0 1px var(--theme-line)",
    spotlight: 0.55,
    frame: ({ chapter, beatIndex, part, focused, vw, vh, narrow }) => {
        const side = narrow ? 14 : Math.max(44, vw * 0.06);
        const top = zoneTop(vh, narrow);
        const zone = { x: side, y: top, w: vw - side * 2, h: vh - top };
        if (chapter.id === "hero") {
            if (beatIndex === 0) {
                // Under the headline, wide, rising from the bottom edge.
                const w = narrow ? vw * 1.9 : Math.min(vw * 0.84, 1420);
                return { rect: { x: (vw - w) / 2, y: narrow ? vh * 0.66 : vh * 0.62, w, h: w * ratio }, radius: 14 };
            }
            // Then alone, as large as the screen lets it be.
            const w = narrow ? vw * 2.3 : Math.min(vw - 56, (vh - NAV - 44) / ratio);
            return { rect: { x: (vw - w) / 2, y: NAV + (vh - NAV - w * ratio) / 2, w, h: w * ratio }, anchor: narrow ? [0.32, 0.5] : [0.5, 0.5], radius: 14 };
        }
        if (chapter.id === "finale") {
            const w = narrow ? vw * 1.5 : Math.min(vw * 0.6, 980);
            return { rect: { x: (vw - w) / 2, y: narrow ? vh * 0.6 : vh * 0.56, w, h: w * ratio }, radius: 14 };
        }
        // From here on the app shows through one rounded opening under the text, open at the bottom of the screen.
        const clip = { x: zone.x, y: zone.y, w: zone.w, h: zone.h + 60 };
        if (!focused) {
            // The whole window at the width of the opening: its text stays readable, its foot runs under the fold.
            // On a phone the window cannot be read whole: it shows its middle, the chat, at a size that reads.
            const scale = narrow ? 0.8 : zone.w / APP.w;
            return { rect: zone, scale, anchor: narrow ? [0.42, 0] : [0.5, 0], clip, radius: 16 };
        }
        // A part of the window: as large as it fits, never so small that it cannot be read. A tall part hangs from the top.
        const fit = Math.min(zone.w / part.w, (zone.h - 28) / part.h);
        const scale = Math.min(narrow ? 1.25 : 1.6, Math.max(narrow ? 0.85 : 1, fit));
        const tall = part.h * scale > zone.h - 28;
        return { rect: { ...zone, h: zone.h - 28 }, scale, anchor: [0.5, tall ? 0 : 0.5], cover: true, clip, radius: 16 };
    },
    free: ({ vw, vh, narrow }) => {
        const w = narrow ? vw * 2.2 : Math.min(vw - 48, (vh - NAV - 96) / ratio);
        return { rect: { x: (vw - w) / 2, y: NAV + 16, w, h: w * ratio }, anchor: narrow ? [0, 0] : [0.5, 0.5], radius: 14 };
    },
};

/** A phone or a narrow window: the same test the engine uses for `narrow`. */
function useNarrow() {
    const [narrow, setNarrow] = useState(false);
    useEffect(() => {
        const query = window.matchMedia("(max-width: 819px)");
        const read = () => setNarrow(query.matches);
        read();
        query.addEventListener("change", read);
        return () => query.removeEventListener("change", read);
    }, []);
    return narrow;
}

const button = "inline-flex h-11 items-center rounded-full px-5 text-[15px] font-medium transition-[background-color,transform] duration-150 active:scale-[0.98] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--theme-accent)]";

function Primary({ small = false }: { small?: boolean }) {
    return (
        <a href="#finale" className={`${button} ${small ? "!h-8 !px-3.5 !text-[13px]" : ""} hover:brightness-110`} style={{ background: "var(--theme-text)", color: "var(--theme-window)" }}>
            {brand.primary}
        </a>
    );
}

function Nav() {
    const { jumpTo, page, free, setFree } = useTour();
    const scaleX = useTransform(page, [0, 1], [0, 1]);
    return (
        <header className="fixed inset-x-0 top-0 z-40 flex items-center gap-6 px-5 md:px-8" style={{ height: NAV, background: "linear-gradient(var(--theme-window) 30%, color-mix(in srgb, var(--theme-window) 0%, transparent))" }}>
            <button type="button" onClick={() => jumpTo("hero")} className="flex items-center gap-2.5 rounded-lg focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-[var(--theme-accent)]" aria-label={`${brand.name}, back to the top`}>
                <AgentMark seed={brand.mark} size={26} />
                <span className={`${display} text-[16px] font-semibold tracking-[-0.02em]`}>{brand.name}</span>
            </button>
            <nav className="mx-auto hidden items-center gap-1 md:flex" aria-label="Chapters">
                {brand.nav.map((item) => (
                    <button key={item.chapter} type="button" onClick={() => jumpTo(item.chapter)} className="h-8 rounded-full px-3 text-[13.5px] text-[var(--theme-soft)] transition-colors duration-150 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)] focus-visible:outline-2 focus-visible:outline-[var(--theme-accent)]">
                        {item.label}
                    </button>
                ))}
            </nav>
            <div className="ml-auto flex items-center gap-2 md:ml-0">
                <button type="button" onClick={() => setFree(!free)} aria-pressed={free} className="hidden h-8 rounded-full px-3.5 text-[13px] text-[var(--theme-text)] transition-colors duration-150 hover:bg-[var(--theme-press)] focus-visible:outline-2 focus-visible:outline-[var(--theme-accent)] sm:block" style={{ background: "var(--theme-tint)", boxShadow: "inset 0 0 0 1px var(--theme-line)" }}>
                    {free ? brand.giveBack : brand.takeControls}
                </button>
                <Primary small />
            </div>
            <motion.span aria-hidden className="absolute inset-x-0 bottom-0 h-px origin-left" style={{ scaleX, background: "var(--theme-accent)", opacity: 0.7 }} />
        </header>
    );
}

/** The opening: the mark, the two lines, the buttons. It leaves as the window rises. */
function Hero({ chapter }: { chapter: Chapter }) {
    const { p, jumpTo, free } = useTour();
    const progress = p(chapter.id);
    const opacity = useTransform(progress, [0.08, 0.4], [1, 0]);
    const y = useTransform(progress, [0, 0.4], [0, -70]);
    const visibility = useTransform(opacity, (value) => (value < 0.01 ? "hidden" : "visible"));
    return (
        <motion.div className="fixed inset-x-0 z-10 flex flex-col items-center px-6 text-center" style={{ top: "clamp(84px, 11.5vh, 150px)", opacity: free ? 0 : opacity, y, visibility }}>
            <AgentMark seed={brand.mark} size={52} working />
            <h1 className={`${display} mt-7 text-[clamp(46px,8.3vw,132px)] font-semibold leading-[0.96] tracking-[-0.045em]`} style={{ textWrap: "balance" }}>
                <ChapterTitle chapter={chapter} />
            </h1>
            <p className="mt-6 max-w-[660px] text-[clamp(16px,1.35vw,20px)] leading-[1.5] text-[var(--theme-soft)]" style={{ textWrap: "pretty" }}>
                {chapter.body}
            </p>
            <div className="pointer-events-auto mt-7 flex flex-wrap items-center justify-center gap-3">
                <Primary />
                <button type="button" onClick={() => jumpTo("workspaces")} className={`${button} text-[var(--theme-text)] hover:bg-[var(--theme-press)]`} style={{ background: "var(--theme-tint)", boxShadow: "inset 0 0 0 1px var(--theme-line)" }}>
                    {brand.secondary}
                </button>
            </div>
        </motion.div>
    );
}

/** A chapter's words, pinned over the app's zone. With a word of the app in its headline it starts huge, mid screen, then settles. */
function Words({ chapter }: { chapter: Chapter }) {
    const { t, p, free } = useTour();
    const themeName = useThemeName();
    const pinned = chapter.screens - 1;
    const time = t(chapter.id);
    const progress = p(chapter.id);
    const opacity = useTransform(time, [-0.5, -0.12, pinned - 0.04, pinned + 0.28], [0, 1, 1, 0]);
    const y = useTransform(time, [-0.5, -0.12, pinned - 0.04, pinned + 0.28], [44, 0, 0, -44]);
    const visibility = useTransform(opacity, (value) => (value < 0.01 ? "hidden" : "visible"));

    // The word: while the camera rests on it, the headline is alone, large and lower. It settles as the camera pulls back.
    const worded = chapter.beats[0]?.word === true;
    const second = chapter.beats[1]?.at ?? 0.4;
    const from = second * (chapter.beats[0]?.hold ?? 0.32) * 0.9;
    const to = second * 0.82;
    const narrow = useNarrow();
    const scale = useTransform(progress, [from, to], worded ? [narrow ? 1.1 : 1.72, 1] : [1, 1], { clamp: true });
    const drop = useTransform(progress, [from, to], worded ? [1, 0] : [0, 0], { clamp: true });
    const lower = useTransform(drop, (value) => `calc(${value} * (36vh - ${NAV + 34}px))`);
    // The body waits until the headline has settled, so the two never cross.
    const rest = useTransform(progress, [from + (to - from) * 0.86, to + 0.03], worded ? [0, 1] : [1, 1], { clamp: true });
    const lines = chapter.title.split("\n").length;

    return (
        <motion.div className="fixed inset-x-0 z-10 flex flex-col items-center px-6 text-center" style={{ top: NAV + 34, opacity: free ? 0 : opacity, y, visibility }}>
            <motion.h2
                className={`${display} origin-top font-semibold leading-[1.02] tracking-[-0.04em] ${lines > 2 ? "text-[clamp(28px,3.5vw,52px)]" : "text-[clamp(32px,4.2vw,64px)]"}`}
                style={{ scale, y: lower, textWrap: "balance" }}
            >
                <ChapterTitle chapter={chapter} />
            </motion.h2>
            <motion.div className="flex flex-col items-center" style={{ opacity: rest }}>
                <p className="mt-4 max-w-[680px] text-[clamp(15px,1.2vw,18px)] leading-[1.5] text-[var(--theme-soft)]" style={{ textWrap: "pretty" }}>
                    {chapter.body}
                </p>
                {chapter.id === "themes" ? (
                    <div className="pointer-events-auto mt-5 flex flex-col items-center gap-2.5">
                        <ThemeSwatches size={26} className="max-w-[760px] justify-center" />
                        <span className="text-[13px] text-[var(--theme-soft)]">{themeName}</span>
                    </div>
                ) : chapter.points && lines < 3 ? (
                    <ul className="mt-4 hidden items-center text-[13px] text-[var(--theme-soft)] xl:flex">
                        {chapter.points.map((point, index) => (
                            <li key={point} className="flex items-center">
                                {index > 0 ? <span aria-hidden className="mx-4 h-3 w-px" style={{ background: "var(--theme-line)" }} /> : null}
                                {point}
                            </li>
                        ))}
                    </ul>
                ) : null}
                {chapter.id === "finale" ? (
                    <div className="pointer-events-auto mt-6 flex flex-col items-center gap-3">
                        <Primary />
                        <span className="text-[13px] text-[var(--theme-soft)]">{brand.requirement}</span>
                    </div>
                ) : null}
            </motion.div>
        </motion.div>
    );
}

/** What the tour is doing right now, in one line at the foot of the screen. */
function Caption() {
    const { active, free, setFree } = useTour();
    const reduce = useReducedMotion();
    const chapter = chapters.find((item) => item.id === active.chapter);
    const note = free ? brand.freeHint : chapter?.beats[active.beat]?.note;
    const index = chapter ? chapters.indexOf(chapter) : 0;
    return (
        <div className="pointer-events-none fixed inset-x-0 bottom-6 z-30 flex justify-center px-4">
            <AnimatePresence mode="wait">
                {note ? (
                    <motion.div
                        key={free ? "free" : `${active.chapter}-${active.beat}`}
                        initial={reduce ? false : { opacity: 0, y: 8 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={reduce ? { opacity: 0 } : { opacity: 0, y: -6 }}
                        transition={{ duration: 0.18 }}
                        className="pointer-events-auto flex h-10 items-center gap-3 rounded-full pl-4 pr-4 text-[13.5px] backdrop-blur-xl"
                        style={{ background: "color-mix(in srgb, var(--theme-raised) 82%, transparent)", boxShadow: "inset 0 0 0 1px var(--theme-line), 0 18px 40px -18px rgba(0,0,0,0.7)" }}
                    >
                        {free ? null : (
                            <span className="tabular-nums text-[12px] text-[var(--theme-soft)]">
                                {String(index + 1).padStart(2, "0")}
                            </span>
                        )}
                        <span>{note}</span>
                        {free ? (
                            <button type="button" onClick={() => setFree(false)} className="-mr-2 h-7 rounded-full px-3 text-[12.5px] font-medium focus-visible:outline-2 focus-visible:outline-[var(--theme-accent)]" style={{ background: "var(--theme-text)", color: "var(--theme-window)" }}>
                                {brand.giveBack}
                            </button>
                        ) : null}
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

/** The affectUI block of a chapter, live, in the free band at the right of the headline. Very wide screens only: elsewhere the band is the text's. */
function Block({ chapter }: { chapter: Chapter }) {
    const { t, free } = useTour();
    const pinned = chapter.screens - 1;
    const time = t(chapter.id);
    const opacity = useTransform(time, [0.15, 0.5, pinned - 0.1, pinned + 0.2], [0, 1, 1, 0]);
    const y = useTransform(time, [0.15, 0.5], [18, 0]);
    const visibility = useTransform(opacity, (value) => (value < 0.01 ? "hidden" : "visible"));
    return (
        <motion.aside aria-label="Live, from the Dashboard" className="pointer-events-auto fixed z-30 hidden w-[350px] min-[1680px]:block" style={{ top: NAV + 40, right: "max(24px, 2.4vw)", opacity: free ? 0 : opacity, y, visibility }}>
            <ChapterBlock id={chapter.block} />
        </motion.aside>
    );
}

export default function Keynote() {
    useTourLayout(layout);
    const { free } = useTour();
    const [hero, ...rest] = chapters;
    return (
        <div className="relative font-[family-name:var(--theme-font-body)]" style={{ background: "var(--theme-window)", color: "var(--theme-text)" }}>
            {/* One glow of the accent behind the top of the screen. It follows the theme. */}
            <div aria-hidden className="pointer-events-none fixed inset-0 z-0" style={{ background: "radial-gradient(1100px 520px at 50% -8%, color-mix(in srgb, var(--theme-accent) 13%, transparent), transparent 70%)" }} />
            <Nav />
            <main>
                {chapters.map((chapter) => (
                    <ChapterSection key={chapter.id} chapter={chapter} />
                ))}
            </main>
            <Hero chapter={hero} />
            {rest.map((chapter) => (
                <Words key={chapter.id} chapter={chapter} />
            ))}
            {rest.filter((chapter) => chapter.block).map((chapter) => (
                <Block key={chapter.id} chapter={chapter} />
            ))}
            <Caption />
            {/* The foot of the page, under the last chapter's app. */}
            <footer className="relative z-30 -mt-24 flex h-24 items-end justify-center px-6 pb-7 text-center text-[13px] text-[var(--theme-soft)]" style={{ opacity: free ? 0 : 1 }}>
                {brand.footer}
            </footer>
        </div>
    );
}
