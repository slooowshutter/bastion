"use client";

// Atlas: the map is the page. The title sits on it like a map's own, the controls float at its edges on glass, and
// what you pick opens in one card at the right, so the map is never cut into panels.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { floatShadow, g, ease } from "../../kit";
import { MapCanvas, useVectorMap } from "./map";
import { CollectionTitle, ColorByMenu, ColorLegend, DateStrip, FilterLine, FindSimilar, glass, HonestLine, LassoButton, LassoHint, LassoPanel, PointPanel, SearchPanel, useWidth, ZoomButtons } from "./parts";

export function VariantA({ state }: { state: string | null }) {
    const vm = useVectorMap(state);
    const reduced = useReducedMotion();
    const [root, width] = useWidth<HTMLDivElement>();
    const narrow = width < 980;
    const card = vm.panel !== null;
    const cardWidth = narrow ? 340 : 392;
    return (
        <div ref={root} className="relative h-full overflow-hidden" style={{ background: "radial-gradient(120% 90% at 46% 46%, #232322 0%, #1E1E1D 52%, #191918 100%)" }}>
            <MapCanvas vm={vm} look={{ density: "glow" }} insets={{ top: narrow ? 124 : 92, right: card ? cardWidth + 32 : 28, bottom: vm.colorBy === "sport_type" ? 128 : 112, left: 28 }} />

            {/* Top: the title on the map, then the search and the tools. */}
            <div className="pointer-events-none absolute inset-x-0 top-0 h-[150px]" style={{ background: "linear-gradient(to bottom, rgba(26,26,25,0.85), rgba(26,26,25,0))" }} />
            <div className={`pointer-events-none absolute inset-x-0 top-0 flex gap-3 px-5 pt-4 ${narrow ? "flex-col" : "items-start"}`}>
                <div className="pointer-events-auto min-w-0 max-w-[400px] flex-1">
                    <CollectionTitle size="lg" />
                    {!narrow ? <HonestLine className="mt-2 max-w-[380px]" /> : null}
                </div>
                <div className="pointer-events-auto flex min-w-0 items-center gap-2">
                    <div className={`flex min-w-0 flex-col gap-2 ${narrow ? "flex-1" : "w-[360px]"}`}>
                        <FindSimilar vm={vm} tone="glass" />
                    </div>
                    <div className="flex h-9 shrink-0 items-center gap-0.5 rounded-[10px] px-1" style={glass}>
                        <ColorByMenu vm={vm} className="h-7" />
                        <span className="mx-0.5 h-4 w-px" style={{ background: g.line }} />
                        <LassoButton vm={vm} size={28} />
                    </div>
                </div>
            </div>

            {/* Bottom left: what the color means, and the dates, which also filter. */}
            <div className="pointer-events-none absolute bottom-4 left-4 flex max-w-[calc(100%-120px)] flex-col items-start gap-2">
                <FilterLine vm={vm} tone="glass" className="pointer-events-auto max-w-full" />
                <div className="pointer-events-auto w-[440px] max-w-full rounded-[14px] px-3 pb-2.5 pt-2.5" style={glass}>
                    {vm.colorBy === "sport_type" ? (
                        <>
                            <ColorLegend vm={vm} sportLayout="chips" />
                            <div className="mx-2 mt-2.5">
                                <DateStrip vm={vm} height={22} />
                            </div>
                        </>
                    ) : (
                        <div className="px-1 pt-0.5">
                            <ColorLegend vm={vm} />
                        </div>
                    )}
                </div>
            </div>
            {narrow ? <HonestLine className="pointer-events-none absolute bottom-[18px] right-[72px] max-w-[220px] text-right text-[12px]" /> : null}

            {/* Bottom right: zoom. */}
            <div className="absolute bottom-4 rounded-[12px] p-1" style={{ ...glass, right: card && !narrow ? cardWidth + 28 : 16 }}>
                <ZoomButtons vm={vm} direction="column" size={28} />
            </div>

            <div className="pointer-events-none absolute inset-x-0 top-[96px] flex justify-center">
                <LassoHint vm={vm} className="pointer-events-auto" />
            </div>

            {/* The card of what is picked. */}
            <AnimatePresence>
                {card ? (
                    <motion.aside
                        key="card"
                        initial={reduced ? false : { opacity: 0, x: 12 }}
                        animate={{ opacity: 1, x: 0 }}
                        exit={reduced ? { opacity: 0 } : { opacity: 0, x: 12 }}
                        transition={{ duration: 0.18, ease }}
                        className="absolute bottom-3 right-3 flex flex-col overflow-hidden rounded-[14px]"
                        style={{ top: narrow ? 112 : 72, width: cardWidth, background: "#252524", boxShadow: floatShadow }}
                        aria-label={vm.panel === "point" ? "The point" : vm.panel === "lasso" ? "The lasso" : "Find similar"}
                    >
                        <div className={`min-h-0 flex-1 px-4 pb-4 pt-4 ${vm.panel === "lasso" ? "flex flex-col" : "overflow-y-auto"}`}>
                            {vm.panel === "point" ? <PointPanel vm={vm} onClose={() => vm.select(null)} /> : vm.panel === "lasso" ? <LassoPanel vm={vm} /> : <SearchPanel vm={vm} />}
                        </div>
                    </motion.aside>
                ) : null}
            </AnimatePresence>
        </div>
    );
}
