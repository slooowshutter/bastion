"use client";

// Reading list: the notes lead and the map points at them. The column on the left reads like a feed: the notes in view
// (newest first) follow every pan and zoom; a lasso narrows it to its points, a search turns it into the ranked hits
// over their histogram, a click opens the note with its neighbors. The map keeps only its quiet controls.

import { ArrowLeft } from "lucide-react";
import { useMemo, useState } from "react";
import { fmt, g, SendToAgent } from "../../kit";
import { inRect, SAMPLE } from "./logic";
import { MapCanvas, useVectorMap, type VectorMap } from "./map";
import {
    CollectionTitle,
    ColorByMenu,
    ColorLegend,
    DateStrip,
    FilterLine,
    FindSimilar,
    glass,
    HonestLine,
    LassoActions,
    LassoButton,
    LassoHint,
    LassoList,
    LassoSummary,
    PointPanel,
    PointRow,
    ScoreHistogram,
    SearchHead,
    SearchHits,
    searchTag,
    useWidth,
    VirtualList,
    ZoomButtons,
} from "./parts";

function InView({ vm, rect }: { vm: VectorMap; rect: [number, number, number, number] | null }) {
    const indices = useMemo(() => (rect ? inRect(vm.ix, rect[0], rect[1], rect[2], rect[3], vm.keep) : []), [vm.ix, vm.keep, rect]);
    const all = indices.length >= vm.matching;
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex items-baseline gap-2 px-5 pb-2">
                <h3 className="text-[13px] font-semibold" style={{ color: g.text }}>
                    {all ? `All ${fmt.int(indices.length)} notes` : `${fmt.int(indices.length)} notes in view`}
                </h3>
                <span className="text-[12px]" style={{ color: g.mute }}>
                    newest first
                </span>
            </div>
            {indices.length ? (
                <VirtualList label="Notes in view" className="px-2.5 pb-3" count={indices.length} rowHeight={78} render={(at) => <PointRow vm={vm} index={indices[at]} lines={2} size="lg" />} />
            ) : (
                <p className="px-5 text-[13px] leading-[1.55]" style={{ color: g.mute }}>
                    No note in this part of the map{vm.filtered ? " passes the filter" : ""}. Move the map, or zoom out.
                </p>
            )}
        </div>
    );
}

export function VariantC({ state }: { state: string | null }) {
    const vm = useVectorMap(state);
    const [rect, setRect] = useState<[number, number, number, number] | null>(null);
    const [root, width] = useWidth<HTMLDivElement>();
    const column = width < 980 ? 340 : width < 1400 ? 400 : 440;
    const mode = vm.panel;
    return (
        <div ref={root} className="flex h-full min-h-0">
            <section className="flex min-h-0 shrink-0 flex-col" style={{ width: column }} aria-label="Notes">
                <div className="px-5 pb-4 pt-5">
                    <CollectionTitle />
                    <HonestLine className="mt-2.5" />
                    <FindSimilar vm={vm} className="mt-4" />
                    {vm.colorBy !== "date" ? (
                        <div className="mt-3.5">
                            <DateStrip vm={vm} height={24} presetsMenu />
                        </div>
                    ) : null}
                    {vm.filtered ? <FilterLine vm={vm} className="mt-2.5" /> : null}
                </div>
                {mode === "point" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-5">
                        {!vm.search && !vm.lasso ? (
                            <button
                                type="button"
                                onClick={() => vm.select(null)}
                                className="-ml-1 mb-2 inline-flex h-7 items-center gap-1.5 rounded-[7px] px-1.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
                                style={{ color: g.soft }}
                            >
                                <ArrowLeft size={14} strokeWidth={1.6} aria-hidden />
                                Back to the notes in view
                            </button>
                        ) : null}
                        <PointPanel vm={vm} />
                    </div>
                ) : mode === "search" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-5">
                        <SearchHead vm={vm} onClose={vm.clearSearch} />
                        {vm.search && !vm.searching ? (
                            <>
                                <div className="mt-4">
                                    <ScoreHistogram vm={vm} height={72} />
                                </div>
                                <div className="mt-3">
                                    <SendToAgent tagOf={() => searchTag(vm)} />
                                </div>
                                <div className="-mx-2.5 mt-4">
                                    <SearchHits vm={vm} lines={3} size="lg" />
                                </div>
                            </>
                        ) : null}
                    </div>
                ) : mode === "lasso" ? (
                    <div className="flex min-h-0 flex-1 flex-col px-5">
                        <LassoSummary vm={vm} onClose={() => vm.drawLasso(null)} />
                        <div className="mt-3.5">
                            <LassoActions vm={vm} />
                        </div>
                        <LassoList vm={vm} rowHeight={78} className="-mx-2.5 mt-3 flex-1 pb-3" />
                    </div>
                ) : (
                    <InView vm={vm} rect={rect} />
                )}
            </section>
            <div className="relative my-2 mr-2 min-w-0 flex-1 overflow-hidden rounded-[12px]" style={{ background: "radial-gradient(110% 90% at 50% 45%, #21211F 0%, #1B1B1A 60%, #181817 100%)" }}>
                <MapCanvas vm={vm} look={{ density: "glow" }} insets={{ top: 64, right: 24, bottom: vm.colorBy === "sport_type" ? 84 : 92, left: 24 }} onView={setRect} />
                <div className="pointer-events-none absolute inset-x-3 top-3 flex items-start justify-between gap-2">
                    <LassoHint vm={vm} className="pointer-events-auto" />
                    <div className="pointer-events-auto ml-auto flex h-9 items-center gap-0.5 rounded-[10px] px-1" style={glass}>
                        <ColorByMenu vm={vm} className="h-7" />
                        <span className="mx-0.5 h-4 w-px" style={{ background: g.line }} />
                        <LassoButton vm={vm} size={28} />
                    </div>
                </div>
                <div className="absolute bottom-3 left-3 max-w-[calc(100%-80px)] rounded-[12px] px-2 py-1.5" style={glass}>
                    {vm.colorBy === "sport_type" ? (
                        <ColorLegend vm={vm} sportLayout="chips" />
                    ) : (
                        <div className="w-[320px] max-w-full px-1 pt-1">
                            <ColorLegend vm={vm} />
                        </div>
                    )}
                </div>
                <div className="absolute bottom-3 right-3 rounded-[12px] p-1" style={glass}>
                    <ZoomButtons vm={vm} direction="column" size={28} />
                </div>
                <span className="sr-only">{`${fmt.int(SAMPLE)} points on the map`}</span>
            </div>
        </div>
    );
}
