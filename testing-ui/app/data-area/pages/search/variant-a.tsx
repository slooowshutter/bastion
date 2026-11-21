"use client";

// A, Inspector: the indexes and the facets in a rail on the left, the hits in the middle, and why the selected hit
// ranks where it does in a panel on the right. The working layout of an IDE: everything in view, nothing in a menu.

import { SlidersHorizontal } from "lucide-react";
import { MenuButton, Source, fmt, g, mono, stroke } from "../../kit";
import { BarLegend, CompareBoard, ConnectionMenu, Facet, FilterChips, HitMeta, HitSnippet, HitTitle, IndexMenu, IndexesView, KeyNote, LoadMore, MonthBars, NoHits, Reading, ResultCount, ScoreBar, SearchBox, SettingsView, SortMenu, ViewSwitch, WhyDetail, healthColor, scoreText, useScrollToSelected, useWidth } from "./parts";
import type { SearchPage } from "./use-search";

export function VariantA({ page }: { page: SearchPage }) {
    const [ref, width] = useWidth<HTMLDivElement>();
    const wide = width >= 1160;
    const list = useScrollToSelected(page.selected);
    const searching = page.view === "search";
    return (
        <div ref={ref} className="flex h-full min-h-0">
            {wide ? (
                <aside aria-label="Indexes and facets" className="flex w-[236px] shrink-0 flex-col overflow-y-auto px-2.5 pb-4 pt-3 [scrollbar-width:thin]">
                    <ConnectionMenu page={page} />
                    <Source connection={page.connection} className="mt-0.5 block truncate px-2" />
                    <nav aria-label="Indexes" className="mt-5">
                        <button type="button" onClick={() => page.setView("indexes")} className={`flex h-7 w-full items-center rounded-[7px] px-2 text-left text-[12.5px] font-medium transition-colors duration-100 ${page.view === "indexes" ? "bg-[var(--press)] text-[var(--text)]" : "text-[var(--soft)] hover:bg-[var(--tint)]"}`}>
                            Indexes
                            <span className="ml-auto font-normal tabular-nums" style={{ color: g.mute }}>
                                {page.indexes.length}
                            </span>
                        </button>
                        <ul className="mt-0.5">
                            {page.indexes
                                .filter((index) => index.kind)
                                .map((index) => {
                                    const on = index.uid === page.index.uid && page.view !== "indexes";
                                    return (
                                        <li key={index.uid}>
                                            <button type="button" aria-current={on || undefined} onClick={() => page.openIndex(index.uid)} className={`flex h-8 w-full items-center gap-2 rounded-[8px] px-2 text-left transition-colors duration-100 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                                {index.health ? <span aria-label={`Health ${index.health}`} className="size-[6px] shrink-0 rounded-full" style={{ background: healthColor[index.health] }} /> : null}
                                                <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`} style={{ color: on ? g.text : g.soft }}>
                                                    {index.uid}
                                                </span>
                                                <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                                    {fmt.compact(index.documents)}
                                                </span>
                                            </button>
                                        </li>
                                    );
                                })}
                        </ul>
                    </nav>
                    {searching && page.ready ? (
                        <div className="mt-6 space-y-5">
                            {page.index.facets.map((field) => (
                                <Facet key={field} page={page} field={field} />
                            ))}
                        </div>
                    ) : null}
                </aside>
            ) : null}
            <main className="flex min-w-0 flex-1 flex-col" style={{ boxShadow: wide ? `inset 1px 0 0 ${g.line}` : undefined }}>
                <header className="flex h-12 shrink-0 items-center gap-2 pl-4 pr-3">
                    {wide ? (
                        <h2 className="flex min-w-0 items-baseline gap-2.5">
                            <span className={`${mono} truncate text-[14px] font-medium`} style={{ color: g.text }}>
                                {page.view === "indexes" ? page.connection.product : page.index.uid}
                            </span>
                            <span className="shrink-0 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                {page.view === "indexes" ? `${page.indexes.length} indexes` : `${fmt.int(page.index.documents)} documents, ${fmt.bytes(page.index.bytes)}`}
                            </span>
                        </h2>
                    ) : (
                        <>
                            <ConnectionMenu page={page} compact />
                            <IndexMenu page={page} />
                        </>
                    )}
                    <span className="flex-1" />
                    <ViewSwitch page={page} withIndexes={!wide} size="sm" />
                </header>
                {page.view === "search" ? (
                    <>
                        <div className="shrink-0 px-4 pb-2">
                            <SearchBox page={page} />
                            <div className="mt-2.5 flex h-7 items-center gap-3 text-[12.5px]" style={{ color: g.mute }}>
                                <ResultCount page={page} />
                                {width >= 1240 ? <KeyNote page={page} /> : null}
                                <span className="flex-1" />
                                {width >= 1380 ? <BarLegend page={page} /> : null}
                                {!wide ? (
                                    <MenuButton label="Filters" width={300} align="right" className="h-7 px-2 text-[12.5px]" menu={() => <div className="space-y-4 p-1">{page.index.facets.map((field) => <Facet key={field} page={page} field={field} />)}</div>}>
                                        <SlidersHorizontal size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                                        <span style={{ color: g.text }}>Filters{page.filterCount ? ` (${page.filterCount})` : ""}</span>
                                    </MenuButton>
                                ) : null}
                                <SortMenu page={page} />
                            </div>
                            <FilterChips page={page} className="mt-1.5" />
                            {wide && page.ready && page.result.total ? <MonthBars page={page} height={26} className="mt-3" /> : null}
                        </div>
                        <div ref={list} className="min-h-0 flex-1 overflow-y-auto px-2 pb-4 [scrollbar-width:thin]">
                            {!page.ready ? (
                                <Reading page={page} />
                            ) : page.result.total ? (
                                <>
                                    <ol data-hits>
                                        {page.shown.map((hit) => {
                                            const on = hit === page.selected;
                                            return (
                                                <li key={hit.doc.id} data-hit aria-current={on || undefined}>
                                                    <div onClick={() => page.select(hit)} className={`flex cursor-default gap-3 rounded-[10px] px-3 py-2.5 transition-colors duration-100 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                                        <span className="w-6 shrink-0 pt-px text-right text-[12px] tabular-nums" style={{ color: g.mute }}>
                                                            {page.rankOf(hit)}
                                                        </span>
                                                        <div className="min-w-0 flex-1">
                                                            <button type="button" aria-pressed={on} onClick={() => page.select(hit)} className="block w-full min-w-0 text-left">
                                                                <HitTitle page={page} hit={hit} />
                                                            </button>
                                                            <HitMeta page={page} hit={hit} className="mt-0.5" />
                                                            <HitSnippet page={page} hit={hit} words={16} className="mt-1 line-clamp-1" />
                                                        </div>
                                                        <div className="flex w-[148px] shrink-0 flex-col items-end gap-1.5 pt-0.5">
                                                            <span className="text-[12.5px] tabular-nums" style={{ color: on ? g.text : g.soft }}>
                                                                {scoreText(hit)}
                                                            </span>
                                                            <ScoreBar page={page} hit={hit} width={136} />
                                                        </div>
                                                    </div>
                                                </li>
                                            );
                                        })}
                                    </ol>
                                    <LoadMore page={page} className="px-3 pt-3" />
                                </>
                            ) : (
                                <NoHits page={page} />
                            )}
                        </div>
                    </>
                ) : (
                    <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-6 pt-1 [scrollbar-width:thin]">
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
            </main>
            {page.view === "search" && page.selected && page.ready ? (
                <aside aria-label="Why this hit" className="w-[336px] shrink-0 overflow-y-auto px-5 pb-5 pt-4 [scrollbar-width:thin]" style={{ background: "rgba(255,255,255,0.022)", boxShadow: `inset 1px 0 0 ${g.line}` }}>
                    <WhyDetail page={page} hit={page.selected} />
                </aside>
            ) : null}
        </div>
    );
}
