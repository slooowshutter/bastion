"use client";

// D, Tuning bench: relevance is tuned, not browsed. Every search runs twice, now and with a draft setting, side by
// side, so what moves shows while the words are typed. The draft sits on the right, with the reasons of the hit picked.

import { SlidersHorizontal } from "lucide-react";
import { useEffect } from "react";
import { MenuButton, Segmented, Source, g, stroke } from "../../kit";
import { BarLegend, CompareBoard, ConnectionMenu, DraftEditor, Facet, FilterChips, IndexMenu, IndexesView, Reading, SearchBox, SettingsView, WhyDetail, useWidth } from "./parts";
import type { SearchPage, View } from "./use-search";

export function VariantD({ page }: { page: SearchPage }) {
    const [ref, width] = useWidth<HTMLDivElement>();
    const wide = width >= 1240;
    // The bench is the search: this variant has no single list, so it asks for the second search while it is shown.
    const { setBench } = page;
    useEffect(() => {
        setBench(true);
        return () => setBench(false);
    }, [setBench]);
    const bench = page.view === "search" || page.view === "compare";
    const filters = (
        <div className="space-y-5">
            {page.index.facets.map((field) => (
                <Facet key={field} page={page} field={field} />
            ))}
        </div>
    );
    return (
        <div ref={ref} className="flex h-full min-h-0">
            {wide && bench ? (
                <aside aria-label="Filters" className="flex w-[228px] shrink-0 flex-col overflow-y-auto px-2.5 pb-4 pt-3 [scrollbar-width:thin]">
                    <ConnectionMenu page={page} />
                    <Source connection={page.connection} className="mt-0.5 block truncate px-2" />
                    <p className="mb-3 mt-6 px-2 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                        Filters apply to both sides.
                    </p>
                    {page.ready ? filters : null}
                </aside>
            ) : null}
            <main className="flex min-w-0 flex-1 flex-col" style={{ boxShadow: wide && bench ? `inset 1px 0 0 ${g.line}` : undefined }}>
                <header className="flex h-12 shrink-0 items-center gap-2 pl-3 pr-3">
                    {!wide || !bench ? <ConnectionMenu page={page} compact /> : null}
                    <IndexMenu page={page} />
                    {bench ? <SearchBox page={page} size="sm" className="min-w-[160px] max-w-[440px] flex-1" /> : null}
                    {bench && !wide ? (
                        <MenuButton label="Filters" width={300} className="h-7 px-2 text-[12.5px]" menu={() => <div className="p-1">{filters}</div>}>
                            <SlidersHorizontal size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                            <span style={{ color: g.text }}>Filters{page.filterCount ? ` (${page.filterCount})` : ""}</span>
                        </MenuButton>
                    ) : null}
                    <span className="flex-1" />
                    <Segmented<View>
                        label="View"
                        size="sm"
                        options={[
                            { id: "compare", label: "Bench" },
                            { id: "settings", label: "Settings" },
                            { id: "indexes", label: "Indexes" },
                        ]}
                        value={bench ? "compare" : page.view}
                        onChange={page.setView}
                    />
                </header>
                {bench ? (
                    <div className="flex min-h-0 flex-1 flex-col px-3 pb-3">
                        {page.filterCount ? <FilterChips page={page} className="mb-2 px-1" /> : null}
                        {!page.ready ? <Reading page={page} /> : <CompareBoard page={page} editor="none" dense={!wide} onPick={page.select} picked={page.selected} />}
                    </div>
                ) : (
                    <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-6 pt-2 [scrollbar-width:thin]">{page.view === "settings" ? <SettingsView page={page} /> : <IndexesView page={page} />}</div>
                )}
            </main>
            {bench && page.ready ? (
                <aside aria-label="The draft and the reasons" className="flex w-[316px] shrink-0 flex-col overflow-y-auto px-4 pb-5 pt-4 [scrollbar-width:thin]" style={{ background: "rgba(255,255,255,0.022)", boxShadow: `inset 1px 0 0 ${g.line}` }}>
                    {page.compareMode === "setting" ? (
                        <>
                            <DraftEditor page={page} />
                            <p className="mt-2.5 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                                The draft runs only here. To keep it, send the comparison to the agent: it changes the code that sets up the index.
                            </p>
                        </>
                    ) : (
                        <p className="text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                            Two phrasings with the same settings and filters. Type the other one at the top of the right column.
                        </p>
                    )}
                    <div className="my-5 h-px shrink-0" style={{ background: g.line }} />
                    {page.selected ? <WhyDetail page={page} hit={page.selected} dense /> : null}
                    <BarLegend page={page} className="mt-5" />
                </aside>
            ) : null}
        </div>
    );
}
