"use client";

// Workbench: everything in view at once, for a working session. The left column holds what shapes the map (the color
// field and its legend, the dates, the groups); the map sits in the middle under its search; the inspector on the right
// always shows the point, the lasso or the search, and says what each does before there is one.

import { SlidersHorizontal, X } from "lucide-react";
import { useState } from "react";
import { fmt, g, IconButton, Segmented } from "../../kit";
import { MapCanvas, rampCss, useVectorMap, type Panel, type VectorMap } from "./map";
import { HITS } from "./logic";
import {
    CollectionTitle,
    ColorBySegmented,
    DateStrip,
    DistanceScale,
    FilterLine,
    FindSimilar,
    GroupList,
    HonestLine,
    LassoButton,
    LassoHint,
    LassoPanel,
    namedText,
    PanelIntro,
    placedText,
    PointPanel,
    SearchPanel,
    SportLegend,
    useWidth,
    ZoomButtons,
} from "./parts";

function Block({ title, aside, children }: { title: string; aside?: React.ReactNode; children: React.ReactNode }) {
    return (
        <section className="pt-5">
            <div className="mb-2 flex items-baseline gap-2 px-2">
                <h3 className="text-[13px] font-semibold" style={{ color: g.text }}>
                    {title}
                </h3>
                {aside ? (
                    <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                        {aside}
                    </span>
                ) : null}
            </div>
            {children}
        </section>
    );
}

function Shapers({ vm }: { vm: VectorMap }) {
    return (
        <>
            <div className="px-2">
                <CollectionTitle />
                <HonestLine className="mt-3" />
                <p className="mt-1.5 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                    {placedText}
                </p>
            </div>
            <Block title="Color by">
                <div className="px-2">
                    <ColorBySegmented vm={vm} size="sm" />
                </div>
                <div className="mt-3">
                    {vm.colorBy === "sport_type" ? (
                        <SportLegend vm={vm} />
                    ) : vm.colorBy === "date" ? (
                        <div className="px-2">
                            <div className="h-[8px] rounded-full" style={{ background: rampCss }} />
                            <div className="mt-1.5 flex justify-between text-[11.5px]" style={{ color: g.mute }}>
                                <span>Oldest</span>
                                <span>Newest</span>
                            </div>
                        </div>
                    ) : (
                        <div className="px-2">
                            <DistanceScale vm={vm} />
                        </div>
                    )}
                </div>
            </Block>
            <Block title="Dates">
                <div className="px-2">
                    <DateStrip vm={vm} colored={vm.colorBy === "date"} height={44} presetsMenu />
                </div>
            </Block>
            <Block title="Groups" aside={`${vm.ix.groupCount.length} found`}>
                <GroupList vm={vm} dense />
                <p className="mt-2 px-2 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                    {namedText}
                </p>
            </Block>
        </>
    );
}

function Inspector({ vm }: { vm: VectorMap }) {
    const tabs: { id: Exclude<Panel, null>; label: string }[] = [];
    if (vm.selected !== null) tabs.push({ id: "point", label: "Point" });
    if (vm.lasso) tabs.push({ id: "lasso", label: `Lasso ${fmt.int(vm.lasso.indices.length)}` });
    if (vm.search || vm.searching) tabs.push({ id: "search", label: `Search ${HITS}` });
    const current = vm.panel && tabs.some((tab) => tab.id === vm.panel) ? vm.panel : (tabs[0]?.id ?? null);
    return (
        <div className="flex h-full min-h-0 flex-col">
            <div className="flex h-[52px] shrink-0 items-center gap-2 px-4">
                {tabs.length > 1 ? (
                    <Segmented label="Inspector" size="sm" value={current ?? "point"} onChange={(id) => vm.setPanel(id)} options={tabs} />
                ) : (
                    <h3 className="text-[13px] font-semibold" style={{ color: g.text }}>
                        {current === "point" ? "Point" : current === "lasso" ? "Lasso" : current === "search" ? "Find similar" : "Inspector"}
                    </h3>
                )}
            </div>
            <div className={`min-h-0 flex-1 px-4 pb-4 ${current === "lasso" ? "flex flex-col" : "overflow-y-auto"}`}>
                {current === "point" ? <PointPanel vm={vm} onClose={() => vm.select(null)} /> : current === "lasso" ? <LassoPanel vm={vm} /> : current === "search" ? <SearchPanel vm={vm} /> : <PanelIntro vm={vm} />}
            </div>
        </div>
    );
}

export function VariantB({ state }: { state: string | null }) {
    const vm = useVectorMap(state);
    const [root, width] = useWidth<HTMLDivElement>();
    const [drawer, setDrawer] = useState(false);
    const folded = width < 1120;
    const inspector = width < 900 ? 300 : 348;
    return (
        <div ref={root} className="flex h-full min-h-0">
            {!folded ? (
                <aside className="w-[268px] shrink-0 overflow-y-auto px-3 pb-5 pt-4 [scrollbar-width:thin]" aria-label="Color, dates and groups">
                    <Shapers vm={vm} />
                </aside>
            ) : null}
            <main className="relative flex min-w-0 flex-1 flex-col">
                <div className="flex h-[52px] shrink-0 items-center gap-2 pl-1 pr-1">
                    {folded ? <IconButton label="Color, dates and groups" icon={SlidersHorizontal} size={32} active={drawer} onClick={() => setDrawer(!drawer)} /> : null}
                    <FindSimilar vm={vm} className="min-w-0 max-w-[520px] flex-1" />
                    <div className="ml-auto flex items-center gap-0.5">
                        <LassoButton vm={vm} size={32} />
                        <span className="mx-1 h-4 w-px" style={{ background: g.line }} />
                        <ZoomButtons vm={vm} size={32} />
                    </div>
                </div>
                {vm.filtered ? (
                    <div className="flex shrink-0 pb-2 pl-1 pr-1">
                        <FilterLine vm={vm} className="max-w-full" />
                    </div>
                ) : null}
                <div className="relative mb-2 min-h-0 flex-1 overflow-hidden rounded-[12px]" style={{ background: "#1A1A19", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.04)" }}>
                    <MapCanvas vm={vm} look={{ density: "glow", pointScale: 0.95 }} insets={{ top: 20, right: 20, bottom: 20, left: 20 }} labels="names" />
                    <div className="pointer-events-none absolute inset-x-0 top-3 flex justify-center">
                        <LassoHint vm={vm} className="pointer-events-auto" />
                    </div>
                    {folded && drawer ? (
                        <aside
                            className="absolute inset-y-2 left-2 z-10 w-[268px] overflow-y-auto rounded-[12px] px-3 pb-5 pt-3 [scrollbar-width:thin]"
                            style={{ background: "#252524", boxShadow: "0 0 0 1px rgba(255,255,255,0.07), 0 24px 48px -20px rgba(8,8,6,0.9)" }}
                            aria-label="Color, dates and groups"
                        >
                            <div className="absolute right-2 top-2">
                                <IconButton label="Close" icon={X} size={26} onClick={() => setDrawer(false)} />
                            </div>
                            <Shapers vm={vm} />
                        </aside>
                    ) : null}
                </div>
            </main>
            <aside className="shrink-0" style={{ width: inspector }} aria-label="Inspector">
                <Inspector vm={vm} />
            </aside>
        </div>
    );
}
