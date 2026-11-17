"use client";

// D, "On the map": every finding drawn where it sits among the 20,000 sampled notes. Pick a check on the right and its
// points light up on the map, with their list beside it; a click on the map picks the same thing in the list.

import { Boxes } from "lucide-react";
import { useEffect, useMemo } from "react";
import { ProductionFrame, Segmented, g, mono } from "../../kit";
import { BrokenView, DuplicatesActions, DuplicatesList, DuplicatesVerdict, QualityView, QueriesList, QueriesVerdict, QueryHits, ReadOnlyNote } from "./checks";
import { GraphCanvas, HopList, MiniMap, SampleLine, WalkTrail, type Project } from "./graph";
import { askedQueries, brokenPoints, collection, duplicatePairs, foundCounts, qualitySamples, sampleDetail } from "./logic";
import { CollectionView, ConnectionLine, PointDetail, PointsBar, PointsTable, StatusGlyph, checkSummaries, groupHue, useChecks, tone, type Area, type Checks } from "./parts";
import { noteGroups } from "../../data";
import { PgvectorView } from "./pgvector";

type Mode = "map" | "graph" | "points" | "pgvector";
const modeOf = (area: Area): Mode => (area === "explore" ? "graph" : area === "points" ? "points" : area === "pgvector" ? "pgvector" : "map");
type Layer = "collection" | "duplicates" | "broken" | "quality" | "queries";
const layerOf = (area: Area): Layer => (area === "duplicates" || area === "broken" || area === "quality" || area === "queries" ? area : "collection");

const halo = { paintOrder: "stroke", stroke: g.sheet, strokeWidth: 4, strokeLinejoin: "round" } as const;

/** What the chosen check draws on the map. */
function Marks({ checks, layer, project }: { checks: Checks; layer: Layer; project: Project }) {
    const counts = useMemo(() => foundCounts(checks.ef), [checks.ef]);
    if (layer === "collection") {
        return (
            <>
                {noteGroups.map((group, index) => {
                    const [x, y] = project(group.center[0], group.center[1] + group.spread[1] * 1.9);
                    return (
                        <text key={group.id} x={x} y={y} textAnchor="middle" fontSize={12.5} fontWeight={500} fill={groupHue(index)} style={halo} pointerEvents="none">
                            {group.name}
                        </text>
                    );
                })}
            </>
        );
    }
    if (layer === "duplicates") {
        const pairs = duplicatePairs();
        const chosen = checks.pair === null ? null : pairs[checks.pair];
        return (
            <>
                {pairs.map((pair, index) => {
                    const [x, y] = project(pair.copy.x, pair.copy.y);
                    return <circle key={pair.copy.id} cx={x} cy={y} r={4} fill="none" stroke={tone.look} strokeOpacity={0.85} strokeWidth={1.3} onClick={() => checks.setPair(index)} style={{ cursor: "pointer" }} />;
                })}
                {chosen ? (
                    <g transform={`translate(${project(chosen.copy.x, chosen.copy.y).join(",")})`} pointerEvents="none">
                        <circle r={10} fill="rgba(242,166,90,0.14)" stroke={tone.look} strokeWidth={1.6} />
                        <text y={-17} textAnchor="middle" fontSize={12} fill={g.text} style={halo}>
                            {chosen.original.id} and {chosen.copy.id}
                        </text>
                    </g>
                ) : null}
            </>
        );
    }
    if (layer === "broken") {
        const [cx, cy] = project(0.004, -0.002);
        return (
            <>
                {brokenPoints("empty-text").map((point) => {
                    const [x, y] = project(point.x, point.y);
                    return <circle key={point.id} cx={x} cy={y} r={5} fill="none" stroke={tone.look} strokeWidth={1.5} />;
                })}
                {brokenPoints("no-source").map((point) => {
                    const [x, y] = project(point.x, point.y);
                    return <rect key={point.id} x={x - 4} y={y - 4} width={8} height={8} rx={1.5} fill="none" stroke={tone.look} strokeWidth={1.5} />;
                })}
                <g transform={`translate(${cx},${cy})`}>
                    <circle r={7} fill="rgba(242,166,90,0.25)" stroke={tone.look} strokeWidth={1.6} />
                    <text y={-14} textAnchor="middle" fontSize={12} fill={g.text} style={halo}>
                        3 vectors of zeros
                    </text>
                </g>
            </>
        );
    }
    if (layer === "quality") {
        const samples = qualitySamples();
        const chosen = samples.find((sample) => sample.point.id === checks.sample);
        const detail = chosen ? sampleDetail(chosen, checks.ef) : null;
        const missed = new Set(detail?.missed.map((item) => item.point.id));
        return (
            <>
                {detail && chosen
                    ? detail.exact.map((item) => {
                          const [x1, y1] = project(chosen.point.x, chosen.point.y);
                          const [x2, y2] = project(item.point.x, item.point.y);
                          return <line key={item.point.id} x1={x1} y1={y1} x2={x2} y2={y2} stroke={missed.has(item.point.id) ? tone.look : "rgba(237,236,234,0.55)"} strokeWidth={1.1} />;
                      })
                    : null}
                {samples.map((sample) => {
                    const [x, y] = project(sample.point.x, sample.point.y);
                    const found = counts.get(sample.point.id) ?? 10;
                    const on = sample.point.id === checks.sample;
                    return <rect key={sample.point.id} x={x - (on ? 5 : 3.5)} y={y - (on ? 5 : 3.5)} width={on ? 10 : 7} height={on ? 10 : 7} rx={1.5} fill={found >= 10 ? g.green : found === 9 ? "rgba(123,197,143,0.45)" : tone.look} stroke={on ? g.text : g.sheet} strokeWidth={on ? 1.5 : 1} onClick={() => checks.setSample(sample.point.id)} style={{ cursor: "pointer" }} />;
                })}
            </>
        );
    }
    const queries = askedQueries();
    return (
        <>
            {queries.map((query) => {
                const [x, y] = project(query.x, query.y);
                const r = 5 + Math.sqrt(query.count) * 1.6;
                const on = checks.query === query.text;
                const color = query.hole ? tone.look : g.text;
                return (
                    <g key={query.text} transform={`translate(${x},${y})`} onClick={() => checks.setQuery(on ? null : query.text)} style={{ cursor: "pointer" }}>
                        {query.hole ? <circle r={r + 18} fill="rgba(242,166,90,0.07)" stroke="rgba(242,166,90,0.45)" strokeDasharray="3 4" /> : null}
                        <circle r={r} fill={query.hole ? "rgba(242,166,90,0.16)" : "rgba(237,236,234,0.1)"} stroke={color} strokeOpacity={on ? 1 : 0.75} strokeWidth={on ? 2 : 1.3} />
                        <text y={-r - (query.hole ? 24 : 8)} textAnchor="middle" fontSize={12} fill={on ? g.text : query.hole ? tone.look : g.soft} style={halo}>
                            {query.text}
                        </text>
                    </g>
                );
            })}
        </>
    );
}

function Legend({ layer }: { layer: Layer }) {
    const items: Record<Layer, string> = {
        collection: "The nine groups, named by the agent from ten notes each.",
        duplicates: "Each ring is a copy, on top of its original.",
        broken: "Rings: empty text. Squares: no activity_id. In the middle: the vectors of zeros.",
        quality: "Each square is a sample. Lines go to its exact top 10; orange ones were missed.",
        queries: "Rings sized by searches this week. Dashed orange: a hole, no note near.",
    };
    return (
        <p className="text-[12px] leading-[1.5]" style={{ color: g.soft }}>
            {items[layer]}
        </p>
    );
}

function LayerList({ checks }: { checks: Checks }) {
    const summaries = checkSummaries(checks.ef);
    const layer = layerOf(checks.area);
    const rows: { id: Layer; title: string; result: string; glyph: React.ReactNode }[] = [
        { id: "collection", title: "The collection", result: `${(collection.points / 1000).toFixed(0)},000 points`, glyph: <Boxes size={14} strokeWidth={1.6} style={{ color: g.mute }} aria-hidden /> },
        ...summaries.map((summary) => ({ id: summary.id, title: summary.title, result: summary.result, glyph: <StatusGlyph value={summary.tone} size={13} /> })),
    ];
    return (
        <ul role="tablist" aria-label="What the map shows" className="space-y-0.5">
            {rows.map((row) => {
                const on = layer === row.id;
                return (
                    <li key={row.id}>
                        <button type="button" role="tab" aria-selected={on} onClick={() => checks.go(row.id === "collection" ? "overview" : row.id)} className="flex h-9 w-full items-center gap-3 rounded-[9px] px-3 text-left text-[13px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ background: on ? g.press : undefined, color: on ? g.text : g.soft }}>
                            <span className="flex w-4 justify-center">{row.glyph}</span>
                            <span className="min-w-0 flex-1 truncate">{row.title}</span>
                            <span className="shrink-0 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                {row.result}
                            </span>
                        </button>
                    </li>
                );
            })}
        </ul>
    );
}

function LayerDetail({ checks, layer }: { checks: Checks; layer: Layer }) {
    if (layer === "collection") return <CollectionView dense columns={1} />;
    if (layer === "duplicates")
        return (
            <div className="space-y-4">
                <DuplicatesVerdict dense />
                <div className="flex items-center gap-1.5">
                    <DuplicatesActions />
                </div>
                <DuplicatesList checks={checks} dense />
                <ReadOnlyNote />
            </div>
        );
    if (layer === "broken") return <BrokenView dense />;
    if (layer === "quality") return <QualityView checks={checks} dense />;
    return (
        <div className="space-y-4">
            <QueriesVerdict dense />
            <QueriesList checks={checks} dense />
            <QueryHits checks={checks} />
        </div>
    );
}

export function VariantD({ state }: { state: string | null }) {
    const checks = useChecks(state, "overview");
    const mode = modeOf(checks.area);
    const layer = layerOf(checks.area);
    const { area, pair, setPair, query, setQuery } = checks;
    useEffect(() => {
        if (area === "duplicates" && pair === null) setPair(0);
        if (area === "queries" && query === null) setQuery(askedQueries().find((item) => item.hole)?.text ?? null);
    }, [area, pair, setPair, query, setQuery]);
    return (
        <ProductionFrame on={mode === "pgvector"} className="@container">
            <div className="flex h-full min-h-0 flex-col">
                <header className="flex h-[58px] shrink-0 items-center gap-5 px-5">
                    {mode === "pgvector" ? (
                        <span className="text-[13px]" style={{ color: g.soft }}>
                            The same checks on a Postgres column
                        </span>
                    ) : (
                        <>
                            <h1 className={`${mono} shrink-0 text-[14px] font-medium`} style={{ color: g.text }}>
                                {collection.name}
                            </h1>
                            <ConnectionLine className="hidden @[820px]:flex" />
                        </>
                    )}
                    <div className="ml-auto">
                        <Segmented<Mode>
                            label="View"
                            value={mode}
                            onChange={(next) => checks.go(next === "graph" ? "explore" : next === "map" ? (layer === "collection" ? "overview" : layer) : next)}
                            options={[
                                { id: "map", label: "Map" },
                                { id: "graph", label: "Graph" },
                                { id: "points", label: "Points" },
                                { id: "pgvector", label: "pgvector" },
                            ]}
                        />
                    </div>
                </header>
                {mode === "pgvector" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto">
                        <div className="mx-auto max-w-[1080px] px-6 pb-16 pt-3">
                            <PgvectorView />
                        </div>
                    </div>
                ) : (
                    <div className="flex min-h-0 flex-1 gap-2 px-2 pb-2">
                        <div className="relative flex min-w-0 flex-1 flex-col overflow-hidden rounded-[12px]" style={{ background: "rgba(0,0,0,0.16)" }}>
                            {mode === "map" ? (
                                <>
                                    <MiniMap className="min-h-0 flex-1" fade={layer === "collection" ? 1 : 0.5} pad={48} label="The map of activity_notes, with the findings of the chosen check" overlay={(project) => <Marks checks={checks} layer={layer} project={project} />} />
                                    <div className="pointer-events-none absolute inset-x-0 bottom-0 flex items-end justify-between gap-6 px-4 pb-3">
                                        <div className="max-w-[440px]">
                                            <Legend layer={layer} />
                                        </div>
                                        <SampleLine className="max-w-[360px] text-right" />
                                    </div>
                                </>
                            ) : null}
                            {mode === "graph" ? (
                                <>
                                    <div className="shrink-0 px-4 pt-3">
                                        <WalkTrail checks={checks} />
                                    </div>
                                    <GraphCanvas checks={checks} className="min-h-0 flex-1" />
                                </>
                            ) : null}
                            {mode === "points" ? (
                                <>
                                    <div className="flex h-12 shrink-0 items-center px-4">
                                        <PointsBar checks={checks} />
                                    </div>
                                    <PointsTable checks={checks} dense className="min-h-0 flex-1" />
                                </>
                            ) : null}
                        </div>
                        <aside aria-label="The checks" className="flex w-[400px] shrink-0 flex-col overflow-hidden rounded-[12px] @max-[980px]:w-[340px]" style={{ background: "rgba(255,255,255,0.025)" }}>
                            {mode === "map" ? (
                                <>
                                    <div className="shrink-0 p-2">
                                        <LayerList checks={checks} />
                                    </div>
                                    <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-6 pt-3" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                                        <LayerDetail checks={checks} layer={layer} />
                                    </div>
                                </>
                            ) : null}
                            {mode === "graph" ? (
                                <div className="flex min-h-0 flex-1 flex-col px-4 pb-4 pt-3">
                                    <HopList checks={checks} dense />
                                </div>
                            ) : null}
                            {mode === "points" ? (
                                <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-6 pt-3">
                                    {checks.pointId !== null ? (
                                        <PointDetail id={checks.pointId} checks={checks} dense />
                                    ) : (
                                        <div className="pt-1">
                                            <p className="text-[13px] font-semibold" style={{ color: g.text }}>
                                                Choose a point
                                            </p>
                                            <p className="mt-1.5 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                                                Its text in full, its payload, its two vectors and its 10 nearest neighbors show here. A dot before the ID marks a point that a check found.
                                            </p>
                                        </div>
                                    )}
                                </div>
                            ) : null}
                        </aside>
                    </div>
                )}
            </div>
        </ProductionFrame>
    );
}
