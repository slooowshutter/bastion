"use client";

// Relief: the map read like a relief map. The piling up of notes is drawn as contour lines, the groups are named like
// places with their size, and the points stay small until you come closer. On the right, an index of the places:
// point at one and it lights on the map, click and the map flies there. What you pick drills into the same column.

import { ArrowLeft } from "lucide-react";
import { useMemo } from "react";
import { fmt, g, SplitBar } from "../../kit";
import { noteGroups, sportsOf, sportTypes, sportWord } from "./logic";
import { MapCanvas, sportColor, useVectorMap, type VectorMap } from "./map";
import {
    CollectionTitle,
    ColorBySegmented,
    ColorLegend,
    DateStrip,
    FilterLine,
    FindSimilar,
    glass,
    HonestLine,
    LassoButton,
    LassoHint,
    LassoPanel,
    namedText,
    PointPanel,
    SearchPanel,
    useWidth,
    ZoomButtons,
} from "./parts";

function Places({ vm }: { vm: VectorMap }) {
    const places = useMemo(() => {
        const members: number[][] = noteGroups.map(() => []);
        for (let i = 0; i < vm.ix.n; i++) members[vm.ix.group[i]].push(i);
        return noteGroups.map((group, index) => ({ group, index, count: members[index].length, sports: sportsOf(vm.ix, members[index]) })).sort((a, b) => b.count - a.count);
    }, [vm.ix]);
    return (
        <ul className="space-y-0.5" aria-label="Places of the map">
            {places.map(({ group, index, count, sports }) => (
                <li key={group.id}>
                    <button
                        type="button"
                        onClick={() => vm.api.current?.flyTo(group.center[0], group.center[1], 2.6)}
                        onPointerEnter={() => vm.setPeekGroup(index)}
                        onPointerLeave={() => vm.setPeekGroup(null)}
                        onFocus={() => vm.setPeekGroup(index)}
                        onBlur={() => vm.setPeekGroup(null)}
                        className="w-full rounded-[10px] px-2.5 py-2 text-left transition-colors duration-150 hover:bg-[var(--tint)]"
                    >
                        <span className="flex items-baseline gap-2">
                            <span className="min-w-0 flex-1 truncate text-[13.5px] font-medium" style={{ color: g.text }}>
                                {group.name}
                            </span>
                            <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                {fmt.int(count)} notes
                            </span>
                        </span>
                        <span className="mt-1.5 block">
                            <SplitBar height={5} label={`Sports of ${group.name}`} parts={sports.map((part) => ({ label: sportWord[sportTypes[part.sport]], share: part.count / count, color: sportColor(part.sport) }))} />
                        </span>
                    </button>
                </li>
            ))}
        </ul>
    );
}

function Index({ vm }: { vm: VectorMap }) {
    return (
        <div className="px-3 pb-6 pt-5">
            <div className="px-2.5">
                <CollectionTitle />
                <HonestLine className="mt-2.5" />
            </div>
            <section className="mt-6">
                <div className="mb-1 flex items-baseline gap-2 px-2.5">
                    <h3 className="text-[13px] font-semibold" style={{ color: g.text }}>
                        Places
                    </h3>
                    <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                        {noteGroups.length} groups
                    </span>
                </div>
                <p className="mb-2 px-2.5 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                    {namedText}
                </p>
                <Places vm={vm} />
            </section>
            <section className="mt-6 px-2.5">
                <div className="mb-2.5 flex items-center gap-2">
                    <h3 className="text-[13px] font-semibold" style={{ color: g.text }}>
                        Color
                    </h3>
                    <span className="ml-auto">
                        <ColorBySegmented vm={vm} size="sm" />
                    </span>
                </div>
                <div className="-mx-2">
                    {vm.colorBy === "sport_type" ? (
                        <ColorLegend vm={vm} sportLayout="grid" />
                    ) : (
                        <div className="px-2">
                            {vm.colorBy === "distance_km" ? (
                                <ColorLegend vm={vm} />
                            ) : (
                                <p className="text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                                    The dates below carry the gradient: the oldest notes deep, the newest pale.
                                </p>
                            )}
                        </div>
                    )}
                </div>
            </section>
            <section className="mt-6 px-2.5">
                <h3 className="mb-2.5 text-[13px] font-semibold" style={{ color: g.text }}>
                    Dates
                </h3>
                <DateStrip vm={vm} colored={vm.colorBy === "date"} height={40} presetsMenu />
            </section>
        </div>
    );
}

export function VariantE({ state }: { state: string | null }) {
    const vm = useVectorMap(state);
    const [root, width] = useWidth<HTMLDivElement>();
    const column = width < 980 ? 290 : 336;
    const back = () => (vm.panel === "point" ? vm.select(null) : vm.panel === "lasso" ? vm.drawLasso(null) : vm.clearSearch());
    return (
        <div ref={root} className="flex h-full min-h-0">
            <div className="relative min-w-0 flex-1 overflow-hidden" style={{ background: "radial-gradient(110% 90% at 48% 46%, #1F1F1E 0%, #1A1A19 55%, #171716 100%)" }}>
                <MapCanvas vm={vm} look={{ density: "contours", pointScale: 0.82, pointAlpha: 0.62 }} labels="places" insets={{ top: 72, right: 32, bottom: 48, left: 32 }} />
                <div className="pointer-events-none absolute inset-x-3 top-3 flex items-start gap-2">
                    <div className="pointer-events-auto flex w-[380px] min-w-0 flex-col gap-2">
                        <FindSimilar vm={vm} tone="glass" />
                        <FilterLine vm={vm} tone="glass" className="self-start" />
                    </div>
                    <div className="ml-auto flex flex-col items-end gap-2">
                        <div className="pointer-events-auto flex h-9 items-center gap-0.5 rounded-[10px] px-1" style={glass}>
                            <LassoButton vm={vm} size={28} />
                            <span className="mx-0.5 h-4 w-px" style={{ background: g.line }} />
                            <ZoomButtons vm={vm} size={28} />
                        </div>
                        <LassoHint vm={vm} className="pointer-events-auto" />
                    </div>
                </div>
            </div>
            <aside className="min-h-0 shrink-0 overflow-y-auto [scrollbar-width:thin]" style={{ width: column, boxShadow: `inset 1px 0 0 ${g.line}` }} aria-label={vm.panel ? "Details" : "Index of the map"}>
                {vm.panel ? (
                    <div className={`px-5 pb-5 pt-4 ${vm.panel === "lasso" ? "flex h-full flex-col" : ""}`}>
                        {vm.panel === "point" && (vm.search || vm.lasso) ? null : (
                            <button
                                type="button"
                                onClick={back}
                                className="-ml-1.5 mb-3 inline-flex h-7 items-center gap-1.5 rounded-[7px] px-1.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
                                style={{ color: g.soft }}
                            >
                                <ArrowLeft size={14} strokeWidth={1.6} aria-hidden />
                                All places
                            </button>
                        )}
                        {vm.panel === "point" ? <PointPanel vm={vm} /> : vm.panel === "lasso" ? <LassoPanel vm={vm} /> : <SearchPanel vm={vm} />}
                    </div>
                ) : (
                    <Index vm={vm} />
                )}
            </aside>
        </div>
    );
}
