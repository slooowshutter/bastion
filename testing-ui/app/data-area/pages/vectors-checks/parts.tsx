"use client";

// What the five variants share: the state of the page, the words of each check, the collection, the grid of points and
// the panel of one point. The variants only arrange these, at their own density.

import { Check, CircleAlert, Compass, Map as MapIcon, X } from "lucide-react";
import { useCallback, useEffect, useMemo, useState } from "react";
import type { AgentTag, SportType } from "../../data";
import { sportTypes } from "../../data";
import { Button, Facts, Grid, IconButton, MenuButton, MenuItem, Null, SendToAgent, Source, TagMark, fmt, g, hues, mono, stroke, useDataNav, type GridColumn } from "../../kit";
import { brokenCount, brokenKinds, brokenPoints, checkedAt, collection, countFor, duplicatePairs, efRuns, indexOfId, neighbors, vectorHead, noteVector, pointAt, pointById, qdrant, scroll, searchesThisWeek, askedQueries, groupName, type Ef, type VPoint } from "./logic";

// Colors with one job each ------------------------------------------------------------------------------------------

/** Something to look at (a finding), as orange means in the whole Data area. Green: the check is fine. */
export const tone = { look: g.apricot, fine: g.green } as const;
export type Tone = keyof typeof tone;

/** The groups of the map have nine members and the kit eight hues: hikes get a ninth, in the same family. */
export function groupHue(group: number): string {
    return group >= 0 && group < hues.length ? hues[group] : "#A9C77E";
}

// The state of the page --------------------------------------------------------------------------------------------

export type Area = "overview" | "collection" | "points" | "duplicates" | "broken" | "quality" | "queries" | "explore" | "pgvector";
export const pageStates = ["collection", "points", "point", "duplicates", "broken", "quality", "explore", "queries", "pgvector"];

/** Where "Explore from here" starts when nothing is chosen: a knee note where the injury notes meet the long runs. */
export const exploreRoot = 135_959;
/** The second hop of the explore state: the root's nearest long run, so the walk crosses into the next group. */
const secondHop = () => neighbors(pointById(exploreRoot), 8).find((item) => item.point.group === 0)?.point.id ?? exploreRoot;
const worstSample = 160_825;
export const firstHole = "what to eat before a long run";

export function useChecks(state: string | null, overview: Area = "overview") {
    const initial = (): Area => {
        if (state === "point") return "points";
        return (pageStates.includes(state ?? "") ? state : overview) as Area;
    };
    const [area, setArea] = useState<Area>(initial);
    const [pointId, setPointId] = useState<number | null>(state === "point" ? exploreRoot : null);
    const [walk, setWalk] = useState<number[]>(() => (state === "explore" ? [exploreRoot, secondHop()] : [exploreRoot]));
    const [current, setCurrent] = useState<number>(() => (state === "explore" ? secondHop() : exploreRoot));
    const [sport, setSport] = useState<SportType | null>(null);
    const [pair, setPair] = useState<number | null>(null);
    const [sample, setSample] = useState<number | null>(worstSample);
    const [query, setQuery] = useState<string | null>(state === "queries" ? firstHole : null);
    const [ef, setEf] = useState<Ef>(128);
    const [running, setRunning] = useState<{ ef: Ef; done: number } | null>(null);

    useEffect(() => {
        if (!running) return;
        if (running.done >= 100) {
            setEf(running.ef);
            setRunning(null);
            return;
        }
        const id = setTimeout(() => setRunning({ ef: running.ef, done: Math.min(100, running.done + 7) }), 90);
        return () => clearTimeout(id);
    }, [running]);

    const explore = useCallback((id: number) => {
        setWalk([id]);
        setCurrent(id);
        setArea("explore");
    }, []);
    const expand = useCallback((id: number) => {
        setWalk((list) => (list.includes(id) ? list : [...list, id]));
        setCurrent(id);
    }, []);
    const back = useCallback(() => {
        const next = walk.length > 1 ? walk.slice(0, -1) : walk;
        setWalk(next);
        setCurrent(next[next.length - 1]);
    }, [walk]);
    const restart = useCallback(() => {
        setWalk([walk[0]]);
        setCurrent(walk[0]);
    }, [walk]);

    return {
        area,
        go: setArea,
        pointId,
        openPoint: setPointId,
        walk,
        current,
        explore,
        expand,
        back,
        restart,
        sport,
        setSport,
        pair,
        setPair,
        sample,
        setSample,
        query,
        setQuery,
        ef,
        running,
        run: (next: Ef) => setRunning({ ef: next, done: 0 }),
    };
}
export type Checks = ReturnType<typeof useChecks>;

// The words of each check ------------------------------------------------------------------------------------------

export type CheckId = "duplicates" | "broken" | "quality" | "queries";
/** `count` is the one number of a check, for a tree or a tab; `result` says it with its unit. */
export type CheckSummary = { id: CheckId; title: string; tone: Tone; count: string; result: string; line: string; took: string };

export function checkSummaries(ef: Ef): CheckSummary[] {
    const pairs = duplicatePairs().length;
    const holes = askedQueries().filter((query) => query.hole);
    const found = efRuns[ef].found;
    return [
        { id: "duplicates", title: "Near duplicates", tone: "look", count: String(pairs), result: `${pairs} pairs`, line: `${pairs} copies of notes already stored, each with the same activity as its original.`, took: "2.4 s" },
        { id: "broken", title: "Empty and broken points", tone: "look", count: String(brokenCount()), result: `${brokenCount()} points`, line: `${countOf("empty-text")} empty texts, ${countOf("zero-vector")} vectors of zeros, ${countOf("no-source")} payloads without their source.`, took: "0.8 s" },
        { id: "quality", title: "Search quality", tone: found >= 95 ? "fine" : "look", count: String(found), result: `Finds ${found}`, line: `The fast search finds ${found} of the exact top 10.`, took: "4.6 s" },
        { id: "queries", title: "The app's questions", tone: holes.length ? "look" : "fine", count: String(holes.length), result: `${holes.length} holes`, line: `${holes.length} of the ${askedQueries().length} questions searched this week land where no note is.`, took: "1.1 s" },
    ];
}
function countOf(kind: (typeof brokenKinds)[number]["kind"]) {
    return brokenPoints(kind).length;
}
export { checkedAt, searchesThisWeek };

/** The tags "Send to agent" puts in the composer (12.4), in the words of `agentTags`. */
export const tags = {
    duplicates: (): AgentTag => ({ kind: "points", label: `activity_notes: ${duplicatePairs().length} near duplicates`, detail: "The pairs with their payloads side by side, and their activity_id" }),
    broken: (): AgentTag => ({ kind: "points", label: `activity_notes: ${brokenCount()} broken points`, detail: "Empty texts, vectors of zeros, payloads without activity_id" }),
    quality: (ef: Ef): AgentTag => ({ kind: "query", label: `activity_notes: search quality, ef ${ef}`, detail: `100 samples, found ${efRuns[ef].found} of the exact top 10, the worst three with their misses` }),
    queries: (): AgentTag => ({ kind: "points", label: "activity_notes: 3 holes in the app's questions", detail: "The 12 questions of the week with their top 10 and scores" }),
    point: (id: number): AgentTag => ({ kind: "points", label: `activity_notes: point ${id}`, detail: "Its payload and its 10 nearest neighbors with their scores" }),
    graph: (count: number): AgentTag => ({ kind: "points", label: `activity_notes: graph of ${count} points`, detail: "The walk hop by hop, each point with its payload and scores" }),
    pgvector: (): AgentTag => ({ kind: "structure", label: "strava_activities.embedding: checks", detail: "The index, the rows without a vector and the search quality on Production" }),
};

// Small atoms -------------------------------------------------------------------------------------------------------

export function StatusGlyph({ value, size = 14 }: { value: Tone; size?: number }) {
    return value === "fine" ? <Check size={size} strokeWidth={2} style={{ color: tone.fine }} aria-label="Fine" /> : <CircleAlert size={size} strokeWidth={stroke} style={{ color: tone.look }} aria-label="To look at" />;
}

export function Dot({ color, size = 7 }: { color: string; size?: number }) {
    return <span aria-hidden className="inline-block shrink-0 rounded-full" style={{ width: size, height: size, background: color }} />;
}

/** The connection of the page: its name, its tag, where it came from. */
export function ConnectionLine({ production = false, className = "" }: { production?: boolean; className?: string }) {
    return production ? (
        <span className={`flex min-w-0 items-center gap-2.5 ${className}`}>
            <span className="truncate text-[12.5px]" style={{ color: g.soft }}>
                fitfight on Supabase
            </span>
            <TagMark tag="production" size="sm" />
        </span>
    ) : (
        <span className={`flex min-w-0 items-center gap-2.5 ${className}`}>
            <span className="truncate text-[12.5px]" style={{ color: g.soft }}>
                {qdrant.name}
            </span>
            <TagMark tag={qdrant.tag} size="sm" />
        </span>
    );
}

/** The first clause of a note, for a node or a breadcrumb. */
export function shortText(point: VPoint, max = 44): string {
    if (!point.text) return "Empty text";
    const first = point.text.split(/[,:.]/)[0];
    return first.length > max ? `${first.slice(0, max - 1)}…` : first;
}

export function NoteText({ point, className = "" }: { point: VPoint; className?: string }) {
    // A span, so it can sit in a button or a line; block layout comes from the caller.
    return point.text ? (
        <span className={className}>{point.text}</span>
    ) : (
        <span className={`italic ${className}`} style={{ color: g.mute }}>
            Empty text
        </span>
    );
}

/** A score as Qdrant gives it, three decimals, with a bar when there is room. */
export function Score({ value, bar = false, color = g.soft }: { value: number; bar?: boolean; color?: string }) {
    return (
        <span className="inline-flex items-center gap-2">
            {bar ? (
                <span className="h-[5px] w-[44px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.06)" }}>
                    <span className="block h-full rounded-full" style={{ width: `${Math.max(0, Math.min(1, (value - 0.75) / 0.25)) * 100}%`, background: color }} />
                </span>
            ) : null}
            <span className={`${mono} text-[12px] tabular-nums`} style={{ color: g.soft }}>
                {value.toFixed(3)}
            </span>
        </span>
    );
}

/** What a check flagged on a point, said in a few words. */
export function flagOf(point: VPoint): string | null {
    if (point.duplicateOf) return `Copy of ${point.duplicateOf}`;
    if (point.broken === "empty-text") return "Empty text";
    if (point.broken === "zero-vector") return "Vector of zeros";
    if (point.broken === "no-source") return "No activity_id";
    return null;
}

// The collection ----------------------------------------------------------------------------------------------------

/** The collection's facts: points, named vectors, distance, payload indexes, state, shards and size. */
export function CollectionView({ dense = false, columns = 2 }: { dense?: boolean; columns?: 1 | 2 }) {
    const text = dense ? "text-[12.5px]" : "text-[13px]";
    return (
        <div className="@container">
        <div className={`grid gap-x-10 ${dense ? "gap-y-5" : "gap-y-7"} ${columns === 2 ? "@[680px]:grid-cols-2" : ""}`}>
            <div className="min-w-0">
                <h3 className="mb-2.5 text-[13px] font-semibold" style={{ color: g.text }}>
                    The collection
                </h3>
                <Facts
                    labelWidth={dense ? 104 : 112}
                    rows={[
                        ["State", <span key="s" className="inline-flex items-center gap-2"><Dot color={g.green} />Green, ready to search</span>],
                        ["Points", fmt.int(collection.points)],
                        ["Shards", `${collection.shards}, replicated ${collection.replication === 1 ? "once" : `${collection.replication} times`}`],
                        ["Segments", String(collection.segments)],
                        ["On disk", fmt.bytes(collection.diskBytes)],
                        ["In memory", fmt.bytes(collection.ramBytes)],
                        ["Index", `HNSW, m ${collection.hnsw.m}, ef_construct ${collection.hnsw.efConstruct}`],
                        ["Quantization", collection.quantization],
                        ["Access", "Read only, with the read-only key"],
                    ]}
                />
                <div className="mt-3">
                    <Source connection={qdrant} />
                </div>
            </div>
            <div className="min-w-0 space-y-6">
                <div>
                    <h3 className="mb-2.5 text-[13px] font-semibold" style={{ color: g.text }}>
                        Named vectors
                    </h3>
                    <ul className="space-y-2.5">
                        {collection.vectors.map((vector) => (
                            <li key={vector.name} className={`${text}`}>
                                <div className="flex items-baseline gap-3">
                                    <span className={`${mono} text-[12.5px]`} style={{ color: g.text }}>
                                        {vector.name}
                                    </span>
                                    <span style={{ color: g.soft }}>
                                        {fmt.int(vector.size)} numbers, {vector.distance}
                                    </span>
                                </div>
                                <div className="mt-0.5 text-[12px]" style={{ color: g.mute }}>
                                    Made with {vector.model}, found in <span className={mono}>{vector.foundIn}</span>
                                </div>
                            </li>
                        ))}
                    </ul>
                </div>
                <div>
                    <h3 className="mb-2.5 text-[13px] font-semibold" style={{ color: g.text }}>
                        Payload indexes
                    </h3>
                    <ul className="space-y-1.5">
                        {collection.payloadIndexes.map((index) => (
                            <li key={index.field} className={`flex items-baseline gap-3 ${text}`}>
                                <span className={`${mono} w-[104px] shrink-0 text-[12.5px]`} style={{ color: g.text }}>
                                    {index.field}
                                </span>
                                <span className="w-[72px] shrink-0" style={{ color: g.soft }}>
                                    {index.type}
                                </span>
                                <span className="tabular-nums" style={{ color: g.mute }}>
                                    {index.points === collection.points ? "every point" : `${fmt.int(index.points)} points`}
                                </span>
                            </li>
                        ))}
                    </ul>
                </div>
            </div>
        </div>
        </div>
    );
}

// The grid of points ------------------------------------------------------------------------------------------------

/** Pages of the scroll for one filter. Mount it with the filter as its key, so a new filter starts from the top. */
function usePointPages(sport: SportType | null) {
    const [pages, setPages] = useState(() => scroll(0, 200, sport));
    const more = useCallback(() => {
        setPages((state) => {
            if (state.next === null) return state;
            const page = scroll(state.next, 200, sport);
            return { points: [...state.points, ...page.points], next: page.next };
        });
    }, [sport]);
    return { points: pages.points, next: pages.next, more, total: countFor(sport) };
}

export function SportFilter({ sport, onChange }: { sport: SportType | null; onChange: (sport: SportType | null) => void }) {
    return (
        <MenuButton
            label="Filter by sport_type"
            className="h-7 px-2.5 text-[12.5px]"
            menu={(close) => (
                <>
                    <MenuItem
                        selected={sport === null}
                        onClick={() => {
                            onChange(null);
                            close();
                        }}
                    >
                        Any sport
                    </MenuItem>
                    {sportTypes.map((item) => (
                        <MenuItem
                            key={item}
                            selected={sport === item}
                            hint={fmt.int(countFor(item))}
                            onClick={() => {
                                onChange(item);
                                close();
                            }}
                        >
                            {item}
                        </MenuItem>
                    ))}
                </>
            )}
        >
            <span style={{ color: g.mute }}>sport_type</span>
            <span style={{ color: g.text }}>{sport ? `= ${sport}` : "any"}</span>
        </MenuButton>
    );
}

/** The points as Qdrant scrolls them, by ID, 200 at a time: the payload fields as columns, the text cut at the edge. */
export function PointsTable(props: { checks: Checks; dense?: boolean; flags?: boolean; className?: string }) {
    return <PointsPages key={props.checks.sport ?? "any"} {...props} />;
}
function PointsPages({ checks, dense = false, flags = true, className = "" }: { checks: Checks; dense?: boolean; flags?: boolean; className?: string }) {
    const { points, next, more, total } = usePointPages(checks.sport);
    const columns: GridColumn<VPoint>[] = [
        ...(flags
            ? [
                  {
                      key: "flag",
                      label: "",
                      width: 30,
                      render: (point: VPoint) => {
                          const flag = flagOf(point);
                          return flag ? (
                              <span title={flag} aria-label={flag} className="flex w-full justify-center">
                                  <Dot color={tone.look} size={6} />
                              </span>
                          ) : null;
                      },
                  },
              ]
            : []),
        { key: "id", label: "id", type: "integer", width: 92, render: (point) => <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>{point.id}</span> },
        { key: "text", label: "text", type: "keyword", width: dense ? 420 : 380, render: (point) => (point.text ? <span className="truncate">{point.text}</span> : <span className="italic" style={{ color: g.mute }}>Empty text</span>) },
        { key: "sport_type", label: "sport_type", type: "keyword", width: 124, render: (point) => <span>{point.sport}</span> },
        { key: "date", label: "date", type: "datetime", width: 138, render: (point) => <span title={fmt.utc(point.date)} className="tabular-nums">{fmt.date(point.date)}</span> },
        { key: "distance_km", label: "distance_km", type: "float", width: 108, align: "right", render: (point) => <span className="tabular-nums">{point.distanceKm.toLocaleString("en-US", { minimumFractionDigits: 1 })}</span> },
        { key: "athlete_id", label: "athlete_id", type: "integer", width: 112, render: (point) => <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>{point.athleteId}</span> },
        {
            key: "activity_id",
            label: "activity_id",
            type: "integer",
            width: 132,
            render: (point) =>
                point.payload.activity_id ? (
                    <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>
                        {point.payload.activity_id}
                    </span>
                ) : (
                    <Null />
                ),
        },
    ];
    return (
        <Grid
            className={className}
            columns={columns}
            rows={points}
            rowKey={(point) => String(point.id)}
            selected={checks.pointId === null ? null : String(checks.pointId)}
            onSelect={(_, point) => checks.openPoint(point.id === checks.pointId ? null : point.id)}
            density={dense ? "dense" : "calm"}
            onEndReached={next === null ? undefined : more}
            footer={
                <div className="flex h-12 items-center gap-3 px-3 text-[12.5px]" style={{ color: g.mute }}>
                    <span className="tabular-nums">
                        Showing {fmt.int(points.length)} of {fmt.int(total)} points
                    </span>
                    {next !== null ? (
                        <Button size="sm" tone="ghost" onClick={more}>
                            Load more
                        </Button>
                    ) : null}
                </div>
            }
        />
    );
}

/** The line above the grid: how many points, the filter, and the honest word on the count. */
export function PointsBar({ checks, children }: { checks: Checks; children?: React.ReactNode }) {
    const total = countFor(checks.sport);
    return (
        <div className="flex min-w-0 items-center gap-3">
            <span className="shrink-0 text-[13px] tabular-nums" style={{ color: g.text }}>
                {fmt.int(total)} points
            </span>
            <SportFilter sport={checks.sport} onChange={checks.setSport} />
            {checks.sport ? (
                <button type="button" onClick={() => checks.setSport(null)} className="text-[12.5px] text-[var(--mute)] hover:text-[var(--text)]">
                    Clear
                </button>
            ) : null}
            <span className="ml-auto flex items-center gap-2">{children}</span>
        </div>
    );
}

// One point -------------------------------------------------------------------------------------------------------------

/** One point in full: its text, its payload, its vectors and its 10 nearest neighbors, with "Explore from here". */
export function PointDetail({ id, checks, onClose, dense = false }: { id: number; checks: Checks; onClose?: () => void; dense?: boolean }) {
    const point = pointById(id);
    const near = useMemo(() => neighbors(point, 10), [point]);
    const nav = useDataNav();
    const flag = flagOf(point);
    return (
        <div className={dense ? "space-y-4" : "space-y-5"}>
            <div>
                <div className="flex h-7 items-center gap-2 text-[12.5px]" style={{ color: g.soft }}>
                    <Dot color={groupHue(point.group)} />
                    <span className="truncate">{groupName(point.group)}</span>
                    <span className={`${mono} text-[12px]`} style={{ color: g.mute }}>
                        {point.id}
                    </span>
                    <span className="ml-auto flex items-center gap-0.5">
                        <SendToAgent tag={tags.point(point.id)} tone="ghost" />
                        {onClose ? <IconButton label="Close the point" icon={X} onClick={onClose} /> : null}
                    </span>
                </div>
                <p className={`mt-2 ${dense ? "text-[13.5px]" : "text-[15px]"} leading-[1.55]`} style={{ color: g.text }}>
                    <NoteText point={point} />
                </p>
                {flag ? (
                    <p className="mt-1.5 flex items-center gap-2 text-[12.5px]" style={{ color: tone.look }}>
                        <Dot color={tone.look} size={6} />
                        {flag}
                    </p>
                ) : null}
            </div>
            <Facts
                labelWidth={dense ? 92 : 100}
                rows={[
                    ["sport_type", point.sport],
                    ["date", <span key="d" title={fmt.utc(point.date)}>{fmt.date(point.date)}</span>],
                    ["distance_km", point.distanceKm.toLocaleString("en-US", { minimumFractionDigits: 1 })],
                    ["athlete_id", <span key="a" className={mono}>{point.athleteId}</span>],
                    ["activity_id", point.payload.activity_id ? <span key="s" className={mono}>{point.payload.activity_id}</span> : <Null key="n" />],
                ]}
            />
            <div className="space-y-1.5 text-[12.5px]">
                {collection.vectors.map((vector) => (
                    <div key={vector.name} className="flex items-baseline gap-3">
                        <span className={`${mono} w-[42px] shrink-0`} style={{ color: g.text }}>
                            {vector.name}
                        </span>
                        <span className={`${mono} min-w-0 flex-1 truncate text-[12px]`} style={{ color: g.mute }}>
                            [{vectorHead(point, 4).map((value) => value.toFixed(4)).join(", ")}, …]
                        </span>
                        <span className="shrink-0 tabular-nums" style={{ color: g.soft }}>
                            {fmt.int(vector.size)} numbers
                        </span>
                    </div>
                ))}
            </div>
            <div className="flex flex-wrap gap-2">
                <Button tone="primary" size="sm" icon={Compass} onClick={() => checks.explore(point.id)} disabled={point.broken === "zero-vector"}>
                    Explore from here
                </Button>
                <Button size="sm" icon={MapIcon} onClick={() => nav.open("vectors-map", "point")}>
                    Show on the map
                </Button>
            </div>
            <div>
                <h4 className="mb-1.5 text-[13px] font-semibold" style={{ color: g.text }}>
                    Nearest 10
                </h4>
                {near.length ? (
                    <ol>
                        {near.map((item) => (
                            <li key={item.point.id}>
                                <button type="button" onClick={() => checks.openPoint(item.point.id)} className="-mx-2 flex w-[calc(100%+16px)] items-center gap-2.5 rounded-lg px-2 py-1.5 text-left text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]">
                                    <Dot color={groupHue(item.point.group)} size={6} />
                                    <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                                        <NoteText point={item.point} />
                                    </span>
                                    <Score value={item.score} />
                                </button>
                            </li>
                        ))}
                    </ol>
                ) : (
                    <p className="text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                        None. A vector of zeros has no direction, so cosine cannot compare it with anything.
                    </p>
                )}
            </div>
        </div>
    );
}

export { indexOfId, pointAt };
