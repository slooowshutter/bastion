"use client";

// E, Discover: the shape of the results first. The dates and every facet are drawn as charts across the top, as
// Kibana's Discover does; the hits are cards below, each with its score bar; a hit's reasons open in a sheet.

import { useState } from "react";
import { Button, Segmented, Sheet, fmt, g, mono } from "../../kit";
import { BarLegend, CompareBoard, ConnectionMenu, Facet, FilterChips, HitMeta, HitSnippet, HitTitle, IndexesView, LoadMore, MonthBars, NoHits, Reading, ScoreBar, SearchBox, SettingsView, SortMenu, ViewSwitch, WhyDetail, scoreText, useWidth } from "./parts";
import { titleOf, type Hit } from "./logic";
import type { SearchPage } from "./use-search";

export function VariantE({ page }: { page: SearchPage }) {
    const [ref, width] = useWidth<HTMLDivElement>();
    const [sheet, setSheet] = useState(page.state === "why" || page.state === "elastic-why");
    const open = (hit: Hit) => {
        page.select(hit);
        setSheet(true);
    };
    const tabs = page.indexes.filter((index) => index.kind && !index.hidden);
    const facets = width < 1100 ? page.index.facets.slice(0, 2) : page.index.facets;
    const hit = page.selected;
    return (
        <div ref={ref} className="flex h-full min-h-0 flex-col">
            <header className="flex h-12 shrink-0 items-center gap-2 pl-3 pr-3">
                <ConnectionMenu page={page} />
                <Segmented
                    label="Index"
                    size="sm"
                    options={tabs.map((index) => ({ id: index.uid, label: <span className={mono}>{index.uid}</span> }))}
                    value={page.view === "indexes" ? "" : page.index.uid}
                    onChange={page.openIndex}
                />
                <span className="flex-1" />
                <ViewSwitch page={page} withIndexes size="sm" />
            </header>
            {page.view === "search" ? (
                <div className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    <div className="sticky top-0 z-10 px-5 pb-2 pt-1" style={{ background: g.sheet }}>
                        <SearchBox page={page} />
                    </div>
                    {!page.ready ? (
                        <Reading page={page} />
                    ) : (
                        <>
                            <section aria-label="The shape of the results" className="mx-5 mt-1 grid gap-x-6 rounded-[12px] px-4 pb-3 pt-3.5" style={{ background: "rgba(255,255,255,0.03)", gridTemplateColumns: `minmax(220px,1.5fr) repeat(${facets.length}, minmax(0,1fr))` }}>
                                <div className="flex min-w-0 flex-col">
                                    <div className="flex items-baseline gap-2">
                                        <span data-result-count className="text-[22px] font-semibold tabular-nums tracking-[-0.02em]" style={{ color: g.text }}>
                                            {fmt.int(page.result.total)}
                                        </span>
                                        <span className="text-[12.5px]" style={{ color: g.mute }}>
                                            {page.result.total === 1 ? "hit" : "hits"} in {page.result.ms} ms
                                        </span>
                                    </div>
                                    <MonthBars page={page} height={58} className="mt-auto pt-3" />
                                </div>
                                {facets.map((field) => (
                                    <Facet key={field} page={page} field={field} limit={4} dense />
                                ))}
                            </section>
                            <div className="flex min-h-10 flex-wrap items-center gap-3 px-5 py-2">
                                <FilterChips page={page} />
                                <span className="flex-1" />
                                {width >= 1000 ? <BarLegend page={page} /> : null}
                                <SortMenu page={page} />
                            </div>
                            {page.result.total ? (
                                <div className="px-5 pb-6">
                                    <ul data-hits className="grid gap-3" style={{ gridTemplateColumns: "repeat(auto-fill, minmax(330px, 1fr))" }}>
                                        {page.shown.map((item) => {
                                            const on = sheet && item === hit;
                                            return (
                                                <li key={item.doc.id} data-hit aria-current={on || undefined}>
                                                    <div onClick={() => open(item)} className="group flex h-full cursor-default flex-col rounded-[12px] px-3.5 pb-3 pt-3 transition-colors duration-150 hover:bg-white/[0.055]" style={{ background: on ? "rgba(255,255,255,0.07)" : "rgba(255,255,255,0.035)" }}>
                                                        <div className="flex items-baseline gap-2">
                                                            <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                                                {page.rankOf(item)}
                                                            </span>
                                                            <span className="min-w-0 flex-1">
                                                                <HitTitle page={page} hit={item} />
                                                            </span>
                                                            <span className="shrink-0 text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                                                                {scoreText(item)}
                                                            </span>
                                                        </div>
                                                        <HitMeta page={page} hit={item} className="mt-0.5" />
                                                        <HitSnippet page={page} hit={item} words={20} className="mt-1.5 line-clamp-2" />
                                                        <div className="mt-auto flex items-center gap-3 pt-3">
                                                            <span className="min-w-0 flex-1">
                                                                <ScoreBar page={page} hit={item} width="100%" height={5} />
                                                            </span>
                                                            <button type="button" onClick={(event) => (event.stopPropagation(), open(item))} className="-mr-1.5 h-6 shrink-0 rounded-[7px] px-1.5 text-[12.5px] hover:bg-[var(--press)]" style={{ color: g.soft }}>
                                                                Why this hit
                                                            </button>
                                                        </div>
                                                    </div>
                                                </li>
                                            );
                                        })}
                                    </ul>
                                    <LoadMore page={page} className="mt-4 px-1" />
                                </div>
                            ) : (
                                <NoHits page={page} />
                            )}
                        </>
                    )}
                </div>
            ) : (
                <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-6 pt-2 [scrollbar-width:thin]">
                    {page.view === "compare" ? (
                        <div className="flex h-full flex-col">
                            <SearchBox page={page} className="mb-3 shrink-0" />
                            <CompareBoard page={page} />
                        </div>
                    ) : page.view === "settings" ? (
                        <SettingsView page={page} />
                    ) : (
                        <IndexesView page={page} />
                    )}
                </div>
            )}
            {sheet && hit && page.view === "search" && page.ready ? (
                <Sheet
                    title={`#${page.rankOf(hit)} ${titleOf(hit.doc)}`}
                    detail={
                        <span className="flex items-center gap-3">
                            <HitMeta page={page} hit={hit} />
                            <span className="shrink-0 tabular-nums" style={{ color: g.text }}>
                                {page.engine === "meili" ? "Ranking score" : "BM25 score"} {scoreText(hit)}
                            </span>
                        </span>
                    }
                    width={640}
                    onClose={() => setSheet(false)}
                    actions={
                        <Button tone="quiet" onClick={() => setSheet(false)}>
                            Done
                        </Button>
                    }
                >
                    <div className="pb-2 pt-1">
                        <WhyDetail page={page} hit={hit} header={false} columns />
                    </div>
                </Sheet>
            ) : null}
        </div>
    );
}
