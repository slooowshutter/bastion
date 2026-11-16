"use client";

// B, Spotlight: one calm column that reads like the app's own search. The index is a breadcrumb, the filters wait in a
// menu, the score bar stays quiet until the hit is pointed at, and a hit opens its reasons right under itself.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { SlidersHorizontal } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { MenuButton, ease, g, stroke } from "../../kit";
import { Avatar, BarLegend, CompareBoard, ConnectionMenu, Facet, FilterChips, HitMeta, HitSnippet, HitTitle, IndexMenu, IndexesView, KeyNote, LoadMore, NoHits, Reading, ResultCount, ScoreBar, SearchBox, SettingsView, SortMenu, ViewSwitch, WhyDetail, scoreText } from "./parts";
import type { SearchPage } from "./use-search";
import { titleOf, type Hit } from "./logic";

export function VariantB({ page }: { page: SearchPage }) {
    const reduced = useReducedMotion();
    const opened = useRef<HTMLLIElement>(null);
    // The hit open on arrival is brought into view once, with its reasons.
    useEffect(() => {
        opened.current?.scrollIntoView({ block: "start" });
    }, []);
    const [closed, setClosed] = useState(false);
    const open = closed ? undefined : page.selected;
    const toggle = (hit: Hit) => {
        if (hit === open) setClosed(true);
        else {
            setClosed(false);
            page.select(hit);
        }
    };
    const wide = page.view === "compare" || page.view === "settings" || page.view === "indexes";
    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="flex h-12 shrink-0 items-center gap-0.5 px-3">
                <ConnectionMenu page={page} />
                <span aria-hidden className="px-1 text-[14px]" style={{ color: g.faint }}>
                    /
                </span>
                <IndexMenu page={page} />
                <span className="flex-1" />
                <ViewSwitch page={page} size="sm" />
            </header>
            <div className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                <div className={`mx-auto w-full px-6 pb-12 ${wide ? "max-w-[1120px] pt-4" : "max-w-[800px]"}`}>
                    {page.view === "search" ? (
                        <>
                            <div className="sticky top-0 z-10 -mx-2 px-2 pb-2 pt-7" style={{ background: g.sheet }}>
                            <SearchBox page={page} size="lg" />
                            <div className="mt-3 flex h-7 items-center gap-2 px-1 text-[12.5px]" style={{ color: g.mute }}>
                                <ResultCount page={page} noun />
                                <KeyNote page={page} className="ml-2 hidden min-[1100px]:inline" />
                                <span className="flex-1" />
                                <MenuButton
                                    label="Filters"
                                    width={320}
                                    align="right"
                                    className="h-7 px-2 text-[12.5px]"
                                    menu={() => (
                                        <div className="space-y-4 p-1.5">
                                            {page.index.facets.map((field) => (
                                                <Facet key={field} page={page} field={field} />
                                            ))}
                                        </div>
                                    )}
                                >
                                    <SlidersHorizontal size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                                    <span style={{ color: g.text }}>Filters</span>
                                    {page.filterCount ? (
                                        <span className="flex h-[18px] min-w-[18px] items-center justify-center rounded-full px-1 text-[11px] font-semibold tabular-nums" style={{ background: g.text, color: g.ink }}>
                                            {page.filterCount}
                                        </span>
                                    ) : null}
                                </MenuButton>
                                <SortMenu page={page} />
                            </div>
                            <FilterChips page={page} className="mt-1.5 px-1" />
                            </div>
                            {!page.ready ? (
                                <Reading page={page} />
                            ) : page.result.total ? (
                                <>
                                    <ol data-hits className="mt-2">
                                        {page.shown.map((hit) => {
                                            const on = hit === open;
                                            return (
                                                <li key={hit.doc.id} data-hit ref={on ? opened : undefined} aria-current={on || undefined} className="scroll-mt-[150px]">
                                                    <div className={`group rounded-[14px] px-3 py-3 transition-colors duration-150 ${on ? "bg-white/[0.035]" : "hover:bg-[var(--tint)]"}`}>
                                                        <div className="flex gap-3.5">
                                                            {hit.doc.kind === "fighter" ? <Avatar name={titleOf(hit.doc)} size={34} /> : null}
                                                            <div className="min-w-0 flex-1">
                                                                <HitTitle page={page} hit={hit} size={14.5} />
                                                                <HitMeta page={page} hit={hit} className="mt-0.5" />
                                                                <HitSnippet page={page} hit={hit} words={24} className="mt-1.5 line-clamp-2 text-[13px]" />
                                                            </div>
                                                            <div className="flex w-[118px] shrink-0 flex-col items-end gap-2 pt-1">
                                                                <span className={`flex items-center gap-2 transition-opacity duration-150 ${on ? "opacity-100" : "opacity-45 group-hover:opacity-100"}`}>
                                                                    <span className="text-[12px] tabular-nums" style={{ color: g.soft }}>
                                                                        {scoreText(hit)}
                                                                    </span>
                                                                </span>
                                                                <span className={`transition-opacity duration-150 ${on ? "opacity-100" : "opacity-45 group-hover:opacity-100"}`}>
                                                                    <ScoreBar page={page} hit={hit} width={96} height={5} />
                                                                </span>
                                                                <button
                                                                    type="button"
                                                                    aria-expanded={on}
                                                                    onClick={() => toggle(hit)}
                                                                    className={`-mr-1.5 h-6 rounded-[7px] px-1.5 text-[12.5px] transition-opacity duration-150 hover:bg-[var(--press)] focus-visible:opacity-100 ${on ? "opacity-100" : "opacity-0 group-hover:opacity-100"}`}
                                                                    style={{ color: g.soft }}
                                                                >
                                                                    {on ? "Close" : "Why this hit"}
                                                                </button>
                                                            </div>
                                                        </div>
                                                        <AnimatePresence initial={false}>
                                                            {on ? (
                                                                <motion.div key="why" initial={reduced ? false : { height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={reduced ? undefined : { height: 0, opacity: 0 }} transition={{ duration: 0.18, ease }} className="overflow-hidden">
                                                                    <div className={`${hit.doc.kind === "fighter" ? "ml-[48px]" : ""} mt-4 rounded-[12px] px-4 pb-3.5 pt-4`} style={{ background: "rgba(255,255,255,0.035)" }}>
                                                                        <WhyDetail page={page} hit={hit} header={false} columns />
                                                                    </div>
                                                                </motion.div>
                                                            ) : null}
                                                        </AnimatePresence>
                                                    </div>
                                                </li>
                                            );
                                        })}
                                    </ol>
                                    <div className="mt-5 flex items-center justify-between gap-4 px-3">
                                        <LoadMore page={page} />
                                        <BarLegend page={page} />
                                    </div>
                                </>
                            ) : (
                                <NoHits page={page} />
                            )}
                        </>
                    ) : page.view === "compare" ? (
                        <div className="flex flex-col">
                            <SearchBox page={page} size="md" className="mb-4" />
                            <CompareBoard page={page} />
                        </div>
                    ) : page.view === "settings" ? (
                        <SettingsView page={page} />
                    ) : (
                        <IndexesView page={page} />
                    )}
                </div>
            </div>
        </div>
    );
}
