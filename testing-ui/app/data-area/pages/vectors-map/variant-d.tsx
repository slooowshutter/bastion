"use client";

// Sheet: the map keeps the whole width, which the narrow dock needs most. Under it, the timeline of the notes is always
// there, as the date filter and the legend of the date gradient. What you pick rises in a sheet between the two,
// laid out wide (the chart or the payload on the left, the list on the right), and the sheet can be pulled taller.

import { X } from "lucide-react";
import { useStored, Sash } from "../../../shared/kit";
import { fmt, g, IconButton, Segmented } from "../../kit";
import { HITS } from "./logic";
import { MapCanvas, useVectorMap, type Panel } from "./map";
import {
    CollectionTitle,
    ColorByMenu,
    ColorBySegmented,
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
    SearchPanel,
    useWidth,
    ZoomButtons,
} from "./parts";

export function VariantD({ state }: { state: string | null }) {
    const vm = useVectorMap(state);
    const [root, width] = useWidth<HTMLDivElement>();
    const [height, setHeight] = useStored<number>("vectors-map.d.sheet", 300);
    const narrow = width < 1060;
    const tabs: { id: Exclude<Panel, null>; label: string }[] = [];
    if (vm.selected !== null) tabs.push({ id: "point", label: "Point" });
    if (vm.lasso) tabs.push({ id: "lasso", label: `Lasso ${fmt.int(vm.lasso.indices.length)}` });
    if (vm.search || vm.searching) tabs.push({ id: "search", label: `Search ${HITS}` });
    const current = vm.panel && tabs.some((tab) => tab.id === vm.panel) ? vm.panel : null;
    const close = () => (current === "point" ? vm.select(null) : current === "lasso" ? vm.drawLasso(null) : vm.clearSearch());
    return (
        <div ref={root} className="flex h-full min-h-0 flex-col">
            <header className="flex h-[60px] shrink-0 items-center gap-3 pl-5 pr-3">
                <div className="min-w-0 shrink">
                    <CollectionTitle source={!narrow} />
                </div>
                <div className="ml-auto flex min-w-0 items-center gap-2">
                    <FindSimilar vm={vm} className={narrow ? "w-[260px] min-w-0" : "w-[360px]"} />
                    {narrow ? <ColorByMenu vm={vm} /> : <ColorBySegmented vm={vm} />}
                    <span className="mx-0.5 h-4 w-px" style={{ background: g.line }} />
                    <LassoButton vm={vm} size={30} />
                    <ZoomButtons vm={vm} size={30} />
                </div>
            </header>

            <div className="relative min-h-0 flex-1 overflow-hidden" style={{ background: "radial-gradient(120% 100% at 50% 40%, #21211F 0%, #1C1C1B 60%, #191918 100%)" }}>
                <MapCanvas vm={vm} look={{ density: "glow" }} insets={{ top: 56, right: 28, bottom: 40, left: 28 }} />
                <div className="pointer-events-none absolute inset-x-3 top-3 flex items-start gap-2">
                    {vm.colorBy === "sport_type" ? (
                        <div className="pointer-events-auto max-w-[min(560px,60%)] rounded-[12px] px-1.5 py-1" style={glass}>
                            <ColorLegend vm={vm} sportLayout="chips" />
                        </div>
                    ) : vm.colorBy === "distance_km" ? (
                        <div className="pointer-events-auto w-[300px] rounded-[12px] px-3 pb-1.5 pt-2.5" style={glass}>
                            <ColorLegend vm={vm} />
                        </div>
                    ) : null}
                    <div className="ml-auto flex flex-col items-end gap-2">
                        <FilterLine vm={vm} tone="glass" className="pointer-events-auto" />
                        <LassoHint vm={vm} className="pointer-events-auto" />
                    </div>
                </div>
                <HonestLine className="pointer-events-none absolute bottom-3 left-5 max-w-[560px] text-[12px]" style={{ textShadow: "0 0 8px rgba(22,22,21,0.95), 0 0 2px rgba(22,22,21,0.95)" }} />
            </div>

            {current ? (
                <section className="relative shrink-0" style={{ height }} aria-label="Details">
                    <Sash axis="y" value={height} set={setHeight} min={200} max={560} invert className="-top-[1px] left-0 right-0 z-10" color="rgba(237,236,234,0.25)" />
                    <div className="flex h-full flex-col rounded-t-[14px]" style={{ background: "#232322", boxShadow: "0 -1px 0 rgba(255,255,255,0.06), 0 -18px 36px -24px rgba(8,8,6,0.9)" }}>
                        <div className="mx-auto mt-[3px] h-[4px] w-9 shrink-0 rounded-full" style={{ background: "rgba(237,236,234,0.16)" }} aria-hidden />
                        <div className="flex h-11 shrink-0 items-center gap-2 px-5">
                            {tabs.length > 1 ? <Segmented label="Details" size="sm" value={current} onChange={(id) => vm.setPanel(id)} options={tabs} /> : null}
                            <IconButton label="Close" icon={X} size={28} onClick={close} className="ml-auto" />
                        </div>
                        <div className="min-h-0 flex-1 px-5 pb-4">
                            {current === "point" ? (
                                <PointPanel vm={vm} layout="wide" />
                            ) : current === "search" ? (
                                <SearchPanel vm={vm} layout="wide" />
                            ) : (
                                <div className="grid h-full min-h-0 grid-cols-[minmax(260px,0.85fr)_minmax(0,1.3fr)] gap-7">
                                    <div className="min-h-0 overflow-y-auto pr-1">
                                        <LassoSummary vm={vm} />
                                        <div className="mt-4">
                                            <LassoActions vm={vm} />
                                        </div>
                                    </div>
                                    <LassoList vm={vm} rowHeight={58} lines={1} className="-mr-2" />
                                </div>
                            )}
                        </div>
                    </div>
                </section>
            ) : null}

            <footer className="shrink-0 px-5 pb-3 pt-2.5" style={{ background: current ? "#232322" : undefined }}>
                <DateStrip vm={vm} colored={vm.colorBy === "date"} height={30} presetsMenu />
            </footer>
        </div>
    );
}
