"use client";

// B, "Source list": the collection and its checks as a tree on the left, like a source list in a Mac app. The middle is
// a dense working pane; what is chosen in it (a point, a pair, a hop) reads in full in the inspector on the right.

import { Boxes, Compass, Database, Rows3, SlidersHorizontal, Table2, type LucideIcon } from "lucide-react";
import { useEffect } from "react";
import { ProductionFrame, Source, TagMark, g, mono, stroke } from "../../kit";
import { BrokenView, DuplicatesActions, DuplicatesList, DuplicatesVerdict, PairDetail, QualityView, QueriesView, ReadOnlyNote } from "./checks";
import { GraphCanvas, HopList, WalkTrail } from "./graph";
import { collection, pgProd, qdrant } from "./logic";
import { CollectionView, PointDetail, PointsBar, PointsTable, StatusGlyph, checkSummaries, checkedAt, useChecks, type Area, type Checks } from "./parts";
import { PgvectorView } from "./pgvector";

function Row({ icon: Icon, label, aside, on, onClick, depth = 1, glyph }: { icon?: LucideIcon; label: React.ReactNode; aside?: React.ReactNode; on: boolean; onClick: () => void; depth?: number; glyph?: React.ReactNode }) {
    return (
        <button
            type="button"
            onClick={onClick}
            aria-current={on || undefined}
            className="flex h-[30px] w-full items-center gap-2 rounded-[7px] pr-2.5 text-left text-[13px] transition-colors duration-150 hover:bg-[var(--tint)]"
            style={{ paddingLeft: 8 + depth * 14, background: on ? g.press : undefined, color: on ? g.text : g.soft }}
        >
            <span className="flex w-4 shrink-0 justify-center">{glyph ?? (Icon ? <Icon size={14} strokeWidth={stroke} style={{ color: on ? g.text : g.mute }} aria-hidden /> : null)}</span>
            <span className="min-w-0 flex-1 truncate">{label}</span>
            {aside !== undefined ? (
                <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {aside}
                </span>
            ) : null}
        </button>
    );
}

function Group({ children }: { children: React.ReactNode }) {
    return (
        <p className="px-2.5 pb-1 pt-4 text-[12px]" style={{ color: g.mute }}>
            {children}
        </p>
    );
}

function Sidebar({ checks }: { checks: Checks }) {
    const summaries = checkSummaries(checks.ef);
    const go = (area: Area) => checks.go(area);
    return (
        <nav aria-label="The collection and its checks" className="flex w-[244px] shrink-0 flex-col overflow-y-auto px-2 pb-4 pt-3" style={{ background: "rgba(0,0,0,0.14)" }}>
            <div className="px-2.5 pb-2">
                <div className="flex items-center gap-2">
                    <span className="truncate text-[13px] font-medium" style={{ color: g.text }}>
                        {qdrant.name}
                    </span>
                    <TagMark tag={qdrant.tag} size="sm" />
                </div>
                <Source connection={qdrant} className="mt-0.5 block truncate" />
            </div>
            <Row depth={0} icon={Boxes} label={<span className={mono}>{collection.name}</span>} on={checks.area === "collection"} onClick={() => go("collection")} aside={collection.status === "green" ? "Green" : "Yellow"} />
            <Row icon={Rows3} label="Points" aside={collection.points.toLocaleString("en-US")} on={checks.area === "points"} onClick={() => go("points")} />
            <Row icon={Compass} label="Explore from a point" on={checks.area === "explore"} onClick={() => go("explore")} />
            <Group>Checks</Group>
            {summaries.map((summary) => (
                <Row key={summary.id} depth={0} glyph={<StatusGlyph value={summary.tone} size={13} />} label={summary.title} aside={summary.count} on={checks.area === summary.id} onClick={() => go(summary.id)} />
            ))}
            <p className="px-2.5 pt-2 text-[12px]" style={{ color: g.mute }}>
                Checked {checkedAt.toLowerCase()}
            </p>
            <Group>Postgres</Group>
            <div className="flex items-center gap-2 px-2.5 pb-1 text-[12.5px]">
                <span className="truncate" style={{ color: g.soft }}>
                    {pgProd.name}
                </span>
                <TagMark tag={pgProd.tag} size="sm" />
            </div>
            <div className="flex h-[30px] items-center gap-2 px-2.5 text-[13px]" style={{ color: g.soft }}>
                <Table2 size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                <span className={mono}>strava_activities</span>
            </div>
            <Row icon={Database} label={<span className={mono}>embedding</span>} aside="vector" on={checks.area === "pgvector"} onClick={() => go("pgvector")} />
        </nav>
    );
}

function Inspector({ children, label }: { children: React.ReactNode; label: string }) {
    return (
        <aside aria-label={label} className="hidden w-[360px] shrink-0 flex-col overflow-y-auto px-5 pb-6 pt-4 @[1100px]:flex" style={{ boxShadow: `inset 1px 0 0 ${g.line}` }}>
            {children}
        </aside>
    );
}

function Scroll({ children }: { children: React.ReactNode }) {
    return (
        <div className="min-h-0 flex-1 overflow-y-auto">
            <div className="px-6 pb-16 pt-5">{children}</div>
        </div>
    );
}

export function VariantB({ state }: { state: string | null }) {
    const checks = useChecks(state, "duplicates");
    const { area, setPair, pair } = checks;
    useEffect(() => {
        if (area === "duplicates" && pair === null) setPair(0);
    }, [area, pair, setPair]);
    return (
        <ProductionFrame on={area === "pgvector"} className="@container">
            <div className="flex h-full min-h-0">
                <Sidebar checks={checks} />
                <main className="flex min-w-0 flex-1 flex-col">
                    {area === "collection" || area === "overview" ? (
                        <Scroll>
                            <CollectionView dense />
                        </Scroll>
                    ) : null}
                    {area === "points" ? (
                        <>
                            <div className="flex h-12 shrink-0 items-center px-5">
                                <PointsBar checks={checks} />
                            </div>
                            <PointsTable checks={checks} dense className="min-h-0 flex-1" />
                        </>
                    ) : null}
                    {area === "duplicates" ? (
                        <Scroll>
                            <DuplicatesVerdict dense />
                            <div className="mt-3 flex items-center gap-1.5">
                                <DuplicatesActions />
                            </div>
                            <div className="mt-4">
                                <DuplicatesList checks={checks} dense />
                            </div>
                            <div className="mt-4">
                                <ReadOnlyNote />
                            </div>
                        </Scroll>
                    ) : null}
                    {area === "broken" ? (
                        <Scroll>
                            <BrokenView dense columns />
                        </Scroll>
                    ) : null}
                    {area === "quality" ? (
                        <Scroll>
                            <QualityView checks={checks} dense />
                        </Scroll>
                    ) : null}
                    {area === "queries" ? (
                        <Scroll>
                            <QueriesView checks={checks} dense mapClass="h-[360px]" />
                        </Scroll>
                    ) : null}
                    {area === "explore" ? (
                        <>
                            <div className="flex min-h-12 shrink-0 items-center px-5 py-2">
                                <WalkTrail checks={checks} />
                            </div>
                            <GraphCanvas checks={checks} className="min-h-0 flex-1" />
                        </>
                    ) : null}
                    {area === "pgvector" ? (
                        <Scroll>
                            <PgvectorView dense />
                        </Scroll>
                    ) : null}
                </main>
                {area === "points" && checks.pointId !== null ? (
                    <Inspector label="The chosen point">
                        <PointDetail id={checks.pointId} checks={checks} onClose={() => checks.openPoint(null)} dense />
                    </Inspector>
                ) : null}
                {area === "duplicates" && pair !== null ? (
                    <Inspector label="The chosen pair">
                        <PairDetail index={pair} dense />
                    </Inspector>
                ) : null}
                {area === "explore" ? (
                    <Inspector label="The current hop">
                        <HopList checks={checks} dense />
                    </Inspector>
                ) : null}
                {area === "points" && checks.pointId === null ? (
                    <Inspector label="Filter">
                        <div className="flex items-center gap-2 text-[13px] font-semibold" style={{ color: g.text }}>
                            <SlidersHorizontal size={14} strokeWidth={stroke} aria-hidden style={{ color: g.mute }} />
                            Choose a point
                        </div>
                        <p className="mt-1.5 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                            Its text in full, its payload, its two vectors and its 10 nearest neighbors show here, with Explore from here.
                        </p>
                    </Inspector>
                ) : null}
            </div>
        </ProductionFrame>
    );
}
