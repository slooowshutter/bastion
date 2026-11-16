"use client";

// C, "Points first": the grid is the page. Each check is a lens on the points: it filters the grid down to what it found
// and brings its own columns (a pair side by side, the found count of a sample). The inspector reads the chosen row.

import { ChevronDown, Compass, X } from "lucide-react";
import { useEffect, useMemo } from "react";
import { Button, Grid, IconButton, MenuButton, MenuItem, MenuLabel, Null, ProductionFrame, SendToAgent, TagMark, fmt, g, mono, type GridColumn } from "../../kit";
import { DuplicatesActions, PairDetail, QualityControls, QualityVerdict, QueriesMap, QueryHits, ReadOnlyNote, SampleDetail, Verdict, Waffle } from "./checks";
import { GraphCanvas, HopList, SampleLine, WalkTrail } from "./graph";
import { askedQueries, brokenKinds, brokenPoints, collection, duplicatePairs, foundCounts, pgProd, qdrant, qualitySamples, type AskedQuery, type Pair, type Sample, type VPoint } from "./logic";
import { CollectionView, Dot, PointDetail, PointsTable, Score, SportFilter, checkSummaries, tags, tone, useChecks, type Area, type Checks } from "./parts";
import { PgvectorView } from "./pgvector";

type Lens = "points" | "duplicates" | "broken" | "quality" | "queries";
const lensOf = (area: Area): Lens => (area === "duplicates" || area === "broken" || area === "quality" || area === "queries" ? area : "points");

const text = (point: VPoint) => (point.text ? <span className="truncate">{point.text}</span> : <span className="italic" style={{ color: g.mute }}>Empty text</span>);
const idCell = (id: number, color: string = g.soft) => (
    <span className={`${mono} text-[12px]`} style={{ color }}>
        {id}
    </span>
);

function StoreMenu({ checks }: { checks: Checks }) {
    const pg = checks.area === "pgvector";
    return (
        <MenuButton
            label="Choose the vectors to check"
            className="h-8 px-2.5"
            width={300}
            menu={(close) => (
                <>
                    <MenuLabel>{qdrant.name}</MenuLabel>
                    <MenuItem
                        selected={!pg}
                        hint="48,000 points"
                        onClick={() => {
                            checks.go("points");
                            close();
                        }}
                    >
                        <span className={mono}>{collection.name}</span>
                    </MenuItem>
                    <MenuLabel>{pgProd.name}, Production</MenuLabel>
                    <MenuItem
                        selected={pg}
                        hint="pgvector"
                        onClick={() => {
                            checks.go("pgvector");
                            close();
                        }}
                    >
                        <span className={mono}>strava_activities.embedding</span>
                    </MenuItem>
                </>
            )}
        >
            <span className={`${mono} text-[13.5px] font-medium`} style={{ color: g.text }}>
                {pg ? "strava_activities.embedding" : collection.name}
            </span>
            <ChevronDown size={14} strokeWidth={1.75} style={{ color: g.mute }} aria-hidden />
        </MenuButton>
    );
}

function Lenses({ checks }: { checks: Checks }) {
    const summaries = checkSummaries(checks.ef);
    const lens = checks.area === "explore" ? null : lensOf(checks.area);
    const items: { id: Lens; label: string; count: string; color?: string }[] = [
        { id: "points", label: "All points", count: fmt.int(collection.points) },
        { id: "duplicates", label: "Near duplicates", count: String(duplicatePairs().length), color: tone.look },
        { id: "broken", label: "Empty and broken", count: summaries[1].count, color: tone.look },
        { id: "quality", label: "Quality samples", count: "100", color: tone.fine },
        { id: "queries", label: "The app's questions", count: String(askedQueries().length), color: tone.look },
    ];
    return (
        <div role="tablist" aria-label="Lenses on the points" className="flex min-w-0 items-center gap-1 overflow-x-auto">
            {items.map((item) => {
                const on = lens === item.id;
                return (
                    <button
                        key={item.id}
                        type="button"
                        role="tab"
                        aria-selected={on}
                        onClick={() => checks.go(item.id)}
                        className="flex h-8 shrink-0 items-center gap-2 rounded-lg px-3 text-[13px] transition-colors duration-150 hover:bg-[var(--tint)]"
                        style={{ background: on ? g.press : undefined, color: on ? g.text : g.soft }}
                    >
                        {item.color ? <Dot color={item.color} size={6} /> : null}
                        {item.label}
                        <span className="tabular-nums" style={{ color: g.mute }}>
                            {item.count}
                        </span>
                    </button>
                );
            })}
            {checks.area === "explore" ? (
                <span className="ml-1 flex h-8 shrink-0 items-center gap-2 rounded-lg px-3 text-[13px]" style={{ background: g.press, color: g.text }}>
                    <Compass size={14} strokeWidth={1.6} aria-hidden />
                    Explore
                </span>
            ) : null}
        </div>
    );
}

/** The inspector: on the right when there is room, over the grid when there is not. */
function Inspector({ children, label, onClose }: { children: React.ReactNode; label: string; onClose?: () => void }) {
    return (
        <aside aria-label={label} className="absolute inset-y-0 right-0 z-20 flex w-[372px] shrink-0 flex-col overflow-y-auto px-5 pb-6 pt-3 @[1080px]:static" style={{ background: g.sheet, boxShadow: `inset 1px 0 0 ${g.line}` }}>
            {onClose ? (
                <div className="-mb-1 flex justify-end">
                    <IconButton label="Close" icon={X} onClick={onClose} />
                </div>
            ) : null}
            {children}
        </aside>
    );
}

function DuplicatesGrid({ checks }: { checks: Checks }) {
    const pairs = duplicatePairs();
    const columns: GridColumn<Pair>[] = [
        { key: "original", label: "original", type: "id", width: 92, render: (pair) => idCell(pair.original.id) },
        { key: "text", label: "text", type: "keyword", width: 330, render: (pair) => text(pair.original) },
        { key: "score", label: "score", type: "cosine", width: 84, render: (pair) => <Score value={pair.score} /> },
        { key: "copy", label: "copy", type: "id", width: 92, render: (pair) => idCell(pair.copy.id, tone.look) },
        { key: "copy_text", label: "text", type: "keyword", width: 330, render: (pair) => text(pair.copy) },
        { key: "activity_id", label: "activity_id", type: "same on both", width: 132, render: (pair) => idCell(pair.copy.payload.activity_id ?? 0) },
    ];
    const keyOf = (pair: Pair) => String(pair.copy.id);
    return (
        <Grid
            className="min-h-0 flex-1"
            columns={columns}
            rows={pairs}
            rowKey={keyOf}
            density="dense"
            selected={checks.pair === null ? null : keyOf(pairs[checks.pair])}
            onSelect={(_, pair) => checks.setPair(pairs.indexOf(pair))}
        />
    );
}

function BrokenGrid({ checks }: { checks: Checks }) {
    const rows = brokenKinds.flatMap((kind) => brokenPoints(kind.kind).map((point) => ({ point, kind })));
    const columns: GridColumn<(typeof rows)[number]>[] = [
        { key: "problem", label: "problem", width: 190, render: (row) => <span style={{ color: tone.look }}>{row.kind.title}</span> },
        { key: "id", label: "id", type: "integer", width: 92, render: (row) => idCell(row.point.id) },
        { key: "text", label: "text", type: "keyword", width: 380, render: (row) => text(row.point) },
        { key: "sport_type", label: "sport_type", type: "keyword", width: 120, render: (row) => <span>{row.point.sport}</span> },
        { key: "date", label: "date", type: "datetime", width: 128, render: (row) => <span title={fmt.utc(row.point.date)}>{fmt.date(row.point.date)}</span> },
        { key: "activity_id", label: "activity_id", type: "integer", width: 132, render: (row) => (row.point.payload.activity_id ? idCell(row.point.payload.activity_id) : <Null />) },
    ];
    return <Grid className="min-h-0 flex-1" columns={columns} rows={rows} rowKey={(row) => String(row.point.id)} density="dense" selected={checks.pointId === null ? null : String(checks.pointId)} onSelect={(_, row) => checks.openPoint(row.point.id)} />;
}

function QualityGrid({ checks }: { checks: Checks }) {
    const counts = foundCounts(checks.ef);
    const rows = useMemo(() => [...qualitySamples()].sort((a, b) => (counts.get(a.point.id) ?? 10) - (counts.get(b.point.id) ?? 10) || a.order - b.order), [counts]);
    const columns: GridColumn<Sample>[] = [
        {
            key: "found",
            label: "found",
            type: "of the exact top 10",
            width: 150,
            render: (sample) => {
                const found = counts.get(sample.point.id) ?? 10;
                return (
                    <span className="flex items-center gap-2.5">
                        <span className="w-[42px] tabular-nums" style={{ color: found < 9 ? tone.look : g.text }}>
                            {found} of 10
                        </span>
                        <span className="flex gap-[2px]">
                            {Array.from({ length: 10 }, (_, i) => (
                                <span key={i} className="h-[9px] w-[4px] rounded-[1px]" style={{ background: i < found ? (found < 9 ? tone.look : "rgba(123,197,143,0.75)") : "rgba(255,255,255,0.08)" }} />
                            ))}
                        </span>
                    </span>
                );
            },
        },
        { key: "sample", label: "sample", type: "order", width: 80, align: "right", render: (sample) => <span className="tabular-nums">{sample.order + 1}</span> },
        { key: "id", label: "id", type: "integer", width: 92, render: (sample) => idCell(sample.point.id) },
        { key: "text", label: "text", type: "keyword", width: 420, render: (sample) => text(sample.point) },
        { key: "sport_type", label: "sport_type", type: "keyword", width: 120, render: (sample) => <span>{sample.point.sport}</span> },
    ];
    return <Grid className="min-h-0 flex-1" columns={columns} rows={rows} rowKey={(sample) => String(sample.point.id)} density="dense" selected={checks.sample === null ? null : String(checks.sample)} onSelect={(_, sample) => checks.setSample(sample.point.id)} />;
}

function QueriesGrid({ checks }: { checks: Checks }) {
    const columns: GridColumn<AskedQuery>[] = [
        { key: "text", label: "question", type: "logged this week", width: 280, render: (query) => <span className="flex items-center gap-2.5"><span className="size-[8px] shrink-0 rounded-full" style={{ boxShadow: `inset 0 0 0 1.5px ${query.hole ? tone.look : g.soft}` }} />{query.text}</span> },
        { key: "count", label: "searches", type: "integer", width: 96, align: "right", render: (query) => <span className="tabular-nums">{query.count}</span> },
        { key: "average", label: "top 10", type: "average score", width: 132, render: (query) => <Score value={query.average} bar color={query.hole ? tone.look : g.soft} /> },
        { key: "nearest", label: "nearest note", type: "keyword", width: 420, render: (query) => (query.top[0] ? text(query.top[0].point) : <Null />) },
    ];
    const queries = askedQueries();
    return <Grid className="min-h-0 flex-1" columns={columns} rows={queries} rowKey={(query) => query.text} density="dense" selected={checks.query} onSelect={(_, query) => checks.setQuery(query.text)} />;
}

export function VariantC({ state }: { state: string | null }) {
    const checks = useChecks(state, "points");
    const { area, pair, setPair, pointId, openPoint, query, setQuery } = checks;
    const lens = lensOf(area);
    useEffect(() => {
        if (area === "duplicates" && pair === null) setPair(0);
        if (area === "broken" && (pointId === null || !brokenKinds.some((kind) => brokenPoints(kind.kind).some((point) => point.id === pointId)))) openPoint(brokenPoints("empty-text")[0].id);
        if (area === "queries" && query === null) setQuery(askedQueries().find((item) => item.hole)?.text ?? null);
    }, [area, pair, setPair, pointId, openPoint, query, setQuery]);
    const brokenKind = brokenKinds.find((kind) => brokenPoints(kind.kind).some((point) => point.id === pointId));

    return (
        <ProductionFrame on={area === "pgvector"} className="@container">
            <div className="flex h-full min-h-0 flex-col">
                <header className="flex h-[54px] shrink-0 items-center gap-4 pl-3.5 pr-5">
                    <StoreMenu checks={checks} />
                    {area === "pgvector" ? (
                        <TagMark tag="production" size="sm" />
                    ) : (
                        <span className="hidden min-w-0 items-center gap-2.5 truncate text-[12.5px] @[860px]:flex" style={{ color: g.mute }}>
                            <Dot color={g.green} size={6} />
                            Green, {fmt.int(collection.points)} points of {fmt.int(collection.vectors[0].size)} numbers, {collection.vectors[0].distance}
                        </span>
                    )}
                    <span className="ml-auto flex items-center gap-2.5">
                        {area !== "pgvector" ? <TagMark tag={qdrant.tag} size="sm" /> : null}
                    </span>
                </header>
                {area !== "pgvector" ? (
                    <div className="flex h-11 shrink-0 items-center gap-3 px-3.5" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                        <Lenses checks={checks} />
                        <span className="ml-auto flex shrink-0 items-center gap-2">
                            {lens === "points" && area !== "explore" ? <SportFilter sport={checks.sport} onChange={checks.setSport} /> : null}
                            {area === "explore" ? (
                                <Button size="sm" tone="ghost" onClick={() => checks.go("points")}>
                                    Back to the points
                                </Button>
                            ) : null}
                        </span>
                    </div>
                ) : null}
                <div className="relative flex min-h-0 flex-1">
                    {area === "pgvector" ? (
                        <div className="min-h-0 flex-1 overflow-y-auto">
                            <div className="mx-auto max-w-[1100px] px-6 pb-16 pt-4">
                                <PgvectorView dense />
                            </div>
                        </div>
                    ) : area === "explore" ? (
                        <>
                            <div className="flex min-w-0 flex-1 flex-col">
                                <div className="shrink-0 px-5 pt-3">
                                    <WalkTrail checks={checks} />
                                </div>
                                <GraphCanvas checks={checks} className="min-h-0 flex-1" />
                            </div>
                            <Inspector label="The current hop">
                                <HopList checks={checks} dense />
                            </Inspector>
                        </>
                    ) : (
                        <>
                            <div className="flex min-w-0 flex-1 flex-col">
                                {lens === "points" ? <PointsTable checks={checks} dense className="min-h-0 flex-1" /> : null}
                                {lens === "duplicates" ? <DuplicatesGrid checks={checks} /> : null}
                                {lens === "broken" ? <BrokenGrid checks={checks} /> : null}
                                {lens === "quality" ? <QualityGrid checks={checks} /> : null}
                                {lens === "queries" ? <QueriesGrid checks={checks} /> : null}
                            </div>
                            {lens === "points" && pointId !== null ? (
                                <Inspector label="The chosen point">
                                    <PointDetail id={pointId} checks={checks} onClose={() => openPoint(null)} dense />
                                </Inspector>
                            ) : null}
                            {lens === "points" && pointId === null ? (
                                <Inspector label="The collection">
                                    <div className="pt-2">
                                        <CollectionView dense columns={1} />
                                    </div>
                                </Inspector>
                            ) : null}
                            {lens === "duplicates" && pair !== null ? (
                                <Inspector label="The chosen pair">
                                    <div className="space-y-4 pt-2">
                                        <Verdict dense title={`${duplicatePairs().length} near duplicates`} detail="Same text, same activity_id, a copy ID above 900000: the Strava webhook replay synced these activities twice." />
                                        <div className="flex items-center gap-1.5">
                                            <DuplicatesActions />
                                        </div>
                                        <div className="pt-2">
                                            <PairDetail index={pair} dense />
                                        </div>
                                        <ReadOnlyNote />
                                    </div>
                                </Inspector>
                            ) : null}
                            {lens === "broken" && pointId !== null ? (
                                <Inspector label="The chosen point">
                                    <div className="space-y-4 pt-2">
                                        {brokenKind ? <Verdict dense title={brokenKind.title} detail={`${brokenKind.why} ${brokenKind.fix}`} /> : null}
                                        <PointDetail id={pointId} checks={checks} dense />
                                    </div>
                                </Inspector>
                            ) : null}
                            {lens === "quality" ? (
                                <Inspector label="The search quality">
                                    <div className="space-y-4 pt-2">
                                        <QualityVerdict checks={checks} dense />
                                        <QualityControls checks={checks} />
                                        <Waffle checks={checks} cell={13} />
                                        <SampleDetail checks={checks} dense />
                                    </div>
                                </Inspector>
                            ) : null}
                            {lens === "queries" ? (
                                <Inspector label="The chosen question">
                                    <div className="space-y-4 pt-2">
                                        <Verdict dense title="3 questions land where no note is" detail="Drawn on the map of the notes: the orange rings sit where no note is, so their top 10 come from far away." aside={<SendToAgent tag={tags.queries()} tone="ghost" />} />
                                        <div>
                                            <QueriesMap checks={checks} className="h-[250px] rounded-[10px]" />
                                            <SampleLine className="mt-2" />
                                        </div>
                                        <QueryHits checks={checks} />
                                    </div>
                                </Inspector>
                            ) : null}
                        </>
                    )}
                </div>
            </div>
        </ProductionFrame>
    );
}
