"use client";

// The four checks of 12.8.4, each as a block a variant can place: what it found first, in a sentence, then the evidence.

import { Download, Play } from "lucide-react";
import { useMemo } from "react";
import { Badge, Button, Meter, Segmented, SendToAgent, Working, fmt, g, mono } from "../../kit";
import { brokenKinds, brokenPoints, collection, duplicatePairs, efOptions, efRuns, foundCounts, groupName, pointById, qualitySamples, sampleDetail, searchesThisWeek, askedQueries, twiceCopied, type AskedQuery, type Ef, type Pair, type VPoint } from "./logic";
import { MiniMap, SampleLine } from "./graph";
import { Dot, NoteText, Score, groupHue, tags, tone, type Checks } from "./parts";

/** The headline of a check: one sentence that says what it found, and a quiet line that says why it matters. */
export function Verdict({ title, detail, dense = false, aside }: { title: React.ReactNode; detail?: React.ReactNode; dense?: boolean; aside?: React.ReactNode }) {
    return (
        <div className="flex min-w-0 items-start gap-4">
            <div className="min-w-0 flex-1">
                <h2 className={`${dense ? "text-[14px]" : "text-[16px]"} text-balance font-semibold leading-[1.35] tracking-[-0.01em]`} style={{ color: g.text }}>
                    {title}
                </h2>
                {detail ? (
                    <p className={`mt-1.5 max-w-[68ch] ${dense ? "text-[12.5px]" : "text-[13px]"} leading-[1.6]`} style={{ color: g.soft }}>
                        {detail}
                    </p>
                ) : null}
            </div>
            {aside ? <div className="flex shrink-0 items-center gap-1.5">{aside}</div> : null}
        </div>
    );
}

function download(name: string, text: string) {
    const link = document.createElement("a");
    link.href = URL.createObjectURL(new Blob([text], { type: "text/csv" }));
    link.download = name;
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
}
const csvCell = (value: string | number | undefined) => (value === undefined ? "" : /[",\n]/.test(String(value)) ? `"${String(value).replace(/"/g, '""')}"` : String(value));

// Near duplicates ---------------------------------------------------------------------------------------------------------

function differences(pair: Pair): string[] {
    const fields = Object.keys(pair.original.payload) as (keyof VPoint["payload"])[];
    return fields.filter((field) => pair.original.payload[field] !== pair.copy.payload[field]);
}

function PairSide({ point, copy, dense }: { point: VPoint; copy: boolean; dense: boolean }) {
    return (
        <span data-side={copy ? "copy" : "original"} className={`block min-w-0 rounded-[10px] ${dense ? "px-3 py-2" : "px-3.5 py-3"}`} style={{ background: "rgba(255,255,255,0.035)" }}>
            <span className="flex items-baseline gap-2 text-[12px]">
                <span style={{ color: g.mute }}>{copy ? "Copy" : "Original"}</span>
                <span className={mono} style={{ color: copy ? tone.look : g.soft }}>
                    {point.id}
                </span>
            </span>
            <span className={`mt-1 ${dense ? "line-clamp-1 text-[12.5px]" : "line-clamp-2 text-[13px]"} leading-[1.5]`} style={{ color: g.text }}>
                <NoteText point={point} />
            </span>
            {dense ? null : (
                <span className="mt-1.5 block truncate text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {point.sport}, {fmt.date(point.date)}
                    {point.distanceKm ? `, ${point.distanceKm} km` : ""}, activity <span className={mono}>{point.payload.activity_id ?? "missing"}</span>
                </span>
            )}
        </span>
    );
}

/** One pair, side by side, with its score between them. */
export function DuplicatePair({ pair, dense = false, selected = false, onSelect }: { pair: Pair; dense?: boolean; selected?: boolean; onSelect?: () => void }) {
    const diff = differences(pair);
    return (
        <button
            type="button"
            data-pair={pair.copy.id}
            aria-pressed={selected}
            aria-label={`Pair of ${pair.original.id} and ${pair.copy.id}, score ${pair.score.toFixed(3)}`}
            onClick={onSelect}
            className="grid w-full cursor-default items-center gap-2 rounded-[12px] p-1 text-left transition-colors duration-150 hover:bg-[var(--tint)]"
            style={{ gridTemplateColumns: "minmax(0,1fr) 64px minmax(0,1fr)", background: selected ? g.press : undefined, contentVisibility: "auto", containIntrinsicSize: dense ? "auto 52px" : "auto 104px" }}
        >
            <PairSide point={pair.original} copy={false} dense={dense} />
            <span className="flex flex-col items-center gap-0.5 text-center">
                <Score value={pair.score} />
                {dense ? null : (
                    <span className="text-[11.5px] leading-tight" style={{ color: g.mute }}>
                        {diff.length ? `${diff.length} fields differ` : "same payload"}
                    </span>
                )}
            </span>
            <PairSide point={pair.copy} copy dense={dense} />
        </button>
    );
}

export function DuplicatesVerdict({ dense = false }: { dense?: boolean }) {
    const pairs = duplicatePairs();
    return (
        <Verdict
            dense={dense}
            title={`${pairs.length} near duplicates`}
            detail={
                <>
                    Pairs that score above 0.99. Each copy has the same text and the same activity_id as its original, and every copy has an ID above 900000: the Strava webhook replay synced these activities twice. {twiceCopied() === 1 ? "One note has two copies." : `${twiceCopied()} notes have two copies.`}
                </>
            }
        />
    );
}

export function DuplicatesActions() {
    const pairs = duplicatePairs();
    return (
        <>
            <Button
                size="sm"
                tone="ghost"
                icon={Download}
                onClick={() => download("activity_notes-near-duplicates.csv", ["original_id,copy_id,score,activity_id,text", ...pairs.map((pair) => [pair.original.id, pair.copy.id, pair.score.toFixed(4), pair.copy.payload.activity_id, csvCell(pair.copy.text)].join(","))].join("\n"))}
            >
                Export
            </Button>
            <SendToAgent tag={duplicatesTag()} />
        </>
    );
}
const duplicatesTag = () => tags.duplicates();

export function DuplicatesList({ checks, dense = false, className = "" }: { checks: Checks; dense?: boolean; className?: string }) {
    const pairs = duplicatePairs();
    return (
        <div className={`${dense ? "space-y-0.5" : "space-y-1.5"} ${className}`}>
            {pairs.map((pair, index) => (
                <DuplicatePair key={pair.copy.id} pair={pair} dense={dense} selected={checks.pair === index} onSelect={() => checks.setPair(index)} />
            ))}
        </div>
    );
}

export function ReadOnlyNote() {
    return (
        <p className="text-[12px] leading-[1.5]" style={{ color: g.mute }}>
            Deleting the copies needs edits. This connection uses the read-only key, so only search, scroll, count and get run.
        </p>
    );
}

// Empty and broken points ---------------------------------------------------------------------------------------------------

export function BrokenView({ dense = false, columns = false }: { dense?: boolean; columns?: boolean }) {
    const total = brokenKinds.reduce((sum, kind) => sum + brokenPoints(kind.kind).length, 0);
    return (
        <div className={`@container ${dense ? "space-y-5" : "space-y-8"}`}>
            <Verdict dense={dense} title={`${total} points are empty or broken`} detail="Few, but each one comes back from a search with nothing to read, or never comes back at all." aside={<SendToAgent tag={tags.broken()} />} />
            <div className={`grid gap-x-8 ${dense ? "gap-y-5" : "gap-y-8"} ${columns ? "@[900px]:grid-cols-3" : ""}`}>
                {brokenKinds.map((kind) => {
                    const points = brokenPoints(kind.kind);
                    return (
                        <section key={kind.kind} className="min-w-0">
                            <div className="flex items-baseline gap-2.5">
                                <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                                    {kind.title}
                                </h3>
                                <span className="text-[12.5px] tabular-nums" style={{ color: tone.look }}>
                                    {points.length} points
                                </span>
                            </div>
                            <p className="mt-1 max-w-[62ch] text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                                {kind.why}
                            </p>
                            <ul className={dense ? "mt-2" : "mt-3"}>
                                {points.map((point) => (
                                    <li key={point.id} className={`flex items-baseline gap-3 text-[12.5px] ${dense ? "py-1" : "py-1.5"}`} style={{ boxShadow: `inset 0 -1px 0 rgba(255,255,255,0.035)` }}>
                                        <span className={`${mono} w-[60px] shrink-0 text-[12px]`} style={{ color: g.soft }}>
                                            {point.id}
                                        </span>
                                        <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                                            <NoteText point={point} />
                                        </span>
                                        <span className="shrink-0 tabular-nums" style={{ color: g.mute }}>
                                            {point.sport}, {fmt.date(point.date)}
                                        </span>
                                    </li>
                                ))}
                            </ul>
                            <p className="mt-2 text-[12px]" style={{ color: g.mute }}>
                                {kind.fix}
                            </p>
                        </section>
                    );
                })}
            </div>
        </div>
    );
}

// Search quality ---------------------------------------------------------------------------------------------------------------

const cellColor = (found: number) => (found >= 10 ? "rgba(123,197,143,0.78)" : found === 9 ? "rgba(123,197,143,0.32)" : found === 8 ? "rgba(242,166,90,0.55)" : g.apricot);

/** The 100 samples as a square of 100 cells: full green found all ten, pale green nine, orange fewer. */
export function Waffle({ checks, cell = 16 }: { checks: Checks; cell?: number }) {
    const counts = foundCounts(checks.ef);
    const samples = qualitySamples();
    return (
        <div role="grid" aria-label="The 100 samples, by how many of their exact top 10 the fast search found" className="grid w-max gap-[3px]" style={{ gridTemplateColumns: `repeat(10, ${cell}px)` }}>
            {samples.map((sample) => {
                const found = counts.get(sample.point.id) ?? 10;
                const on = checks.sample === sample.point.id;
                return (
                    <button
                        key={sample.point.id}
                        type="button"
                        role="gridcell"
                        aria-label={`Sample ${sample.order + 1}: found ${found} of 10`}
                        aria-selected={on}
                        title={`Found ${found} of 10`}
                        onClick={() => checks.setSample(sample.point.id)}
                        className="rounded-[4px] transition-transform duration-150 hover:scale-110"
                        style={{ width: cell, height: cell, background: cellColor(found), boxShadow: on ? `0 0 0 2px ${g.sheet}, 0 0 0 3.5px ${g.text}` : undefined }}
                    />
                );
            })}
        </div>
    );
}

export function WaffleLegend({ checks }: { checks: Checks }) {
    const spread = efRuns[checks.ef].spread;
    const rows = [
        { label: "All 10", color: cellColor(10), count: spread[10] ?? 0 },
        { label: "9 of 10", color: cellColor(9), count: spread[9] ?? 0 },
        { label: "8 of 10", color: cellColor(8), count: spread[8] ?? 0 },
        { label: "7 or fewer", color: cellColor(7), count: (spread[7] ?? 0) + (spread[6] ?? 0) },
    ];
    return (
        <ul className="space-y-1.5 text-[12.5px]">
            {rows.map((row) => (
                <li key={row.label} className="flex items-center gap-2.5">
                    <span className="size-[10px] shrink-0 rounded-[3px]" style={{ background: row.color }} />
                    <span className="w-[76px]" style={{ color: g.soft }}>
                        {row.label}
                    </span>
                    <span className="tabular-nums" style={{ color: g.mute }}>
                        {row.count} {row.count === 1 ? "sample" : "samples"}
                    </span>
                </li>
            ))}
        </ul>
    );
}

export function QualityVerdict({ checks, dense = false }: { checks: Checks; dense?: boolean }) {
    const run = efRuns[checks.ef];
    const good = run.found >= 95;
    return (
        <Verdict
            dense={dense}
            title={`The fast search finds ${run.found} of the exact top 10`}
            detail={`On ${collection.quality.samples} sample points, the fast search (HNSW, ef ${checks.ef}) and the exact search, which reads every vector, each returned their top 10. The fast one found ${fmt.int(run.found * 10)} of the ${fmt.int(collection.quality.samples * collection.quality.k)} exact neighbors, in ${run.fastMs} ms against ${collection.quality.exactMs} ms.`}
            aside={<Badge tone={good ? "green" : "orange"}>{good ? "Good" : "Look at ef"}</Badge>}
        />
    );
}

/** The ef to try, and "Run again": it compares the 100 samples again and says how far it is. */
export function QualityControls({ checks }: { checks: Checks }) {
    return (
        <div className="flex flex-wrap items-center gap-3">
            <Segmented label="ef of the fast search" size="sm" value={String(checks.running?.ef ?? checks.ef)} onChange={(value) => checks.run(Number(value) as Ef)} options={efOptions.map((ef) => ({ id: String(ef), label: `ef ${ef}` }))} />
            {checks.running ? (
                <span className="flex items-center gap-2.5 text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                    <Working label="Comparing" />
                    Comparing {Math.min(100, checks.running.done)} of 100 samples…
                    <Meter value={checks.running.done / 100} className="h-1 w-[72px]" />
                </span>
            ) : (
                <Button size="sm" tone="ghost" icon={Play} onClick={() => checks.run(checks.ef)}>
                    Run again
                </Button>
            )}
            <span className="ml-auto">
                <SendToAgent tag={tags.quality(checks.ef)} tone="ghost" />
            </span>
        </div>
    );
}

/** One sample: its exact top 10, the ones the fast search missed, and what it returned instead. */
export function SampleDetail({ checks, dense = false }: { checks: Checks; dense?: boolean }) {
    const sample = qualitySamples().find((item) => item.point.id === checks.sample) ?? qualitySamples()[0];
    const detail = useMemo(() => sampleDetail(sample, checks.ef), [sample, checks.ef]);
    const missedIds = new Set(detail.missed.map((item) => item.point.id));
    const range = (list: { score: number }[]) => {
        const low = Math.min(...list.map((item) => item.score)).toFixed(3);
        const high = Math.max(...list.map((item) => item.score)).toFixed(3);
        return low === high ? low : `${low} to ${high}`;
    };
    return (
        <div className="min-w-0">
            <p className="text-[12px]" style={{ color: g.mute }}>
                Sample {sample.order + 1} of 100, point <span className={mono}>{sample.point.id}</span>
            </p>
            <p className={`mt-1 ${dense ? "text-[13px]" : "text-[13.5px]"} leading-[1.5]`} style={{ color: g.text }}>
                <NoteText point={sample.point} />
            </p>
            <p className="mt-2 text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                {detail.found === 10
                    ? "The fast search found all 10 of its exact top 10."
                    : `Found ${detail.found} of its exact top 10. The ones it missed score ${range(detail.missed)}, the ones it returned instead ${range(detail.instead)}: a reader would not see the difference.`}
            </p>
            <ol className="mt-3">
                {detail.exact.map((item, rank) => {
                    const missed = missedIds.has(item.point.id);
                    return (
                        <li key={item.point.id} className={`flex items-center gap-2.5 text-[12.5px] ${dense ? "h-7" : "h-[30px]"}`}>
                            <span className="w-5 shrink-0 text-right tabular-nums" style={{ color: g.mute }}>
                                {rank + 1}
                            </span>
                            <Dot color={groupHue(item.point.group)} size={6} />
                            <span className="min-w-0 flex-1 truncate" style={{ color: missed ? g.soft : g.text }}>
                                <NoteText point={item.point} />
                            </span>
                            {missed ? (
                                <span className="shrink-0 text-[12px]" style={{ color: tone.look }}>
                                    Missed
                                </span>
                            ) : null}
                            <Score value={item.score} />
                        </li>
                    );
                })}
            </ol>
            {detail.instead.length ? (
                <>
                    <p className="mt-3 text-[12px]" style={{ color: g.mute }}>
                        Returned instead
                    </p>
                    <ol className="mt-1">
                        {detail.instead.map((item, rank) => (
                            <li key={item.point.id} className={`flex items-center gap-2.5 text-[12.5px] ${dense ? "h-7" : "h-[30px]"}`}>
                                <span className="w-5 shrink-0 text-right tabular-nums" style={{ color: g.mute }}>
                                    {11 + rank}
                                </span>
                                <Dot color={groupHue(item.point.group)} size={6} />
                                <span className="min-w-0 flex-1 truncate" style={{ color: g.soft }}>
                                    <NoteText point={item.point} />
                                </span>
                                <Score value={item.score} />
                            </li>
                        ))}
                    </ol>
                </>
            ) : null}
        </div>
    );
}

/** The worst samples, to jump to: the three that ef 128 found least. */
export function WorstSamples({ checks }: { checks: Checks }) {
    const counts = foundCounts(checks.ef);
    const worst = [...qualitySamples()].sort((a, b) => (counts.get(a.point.id) ?? 10) - (counts.get(b.point.id) ?? 10) || a.hardness - b.hardness).slice(0, 3);
    return (
        <ul className="space-y-0.5">
            {worst.map((sample) => (
                <li key={sample.point.id}>
                    <button type="button" onClick={() => checks.setSample(sample.point.id)} className="-mx-2 flex w-[calc(100%+16px)] items-center gap-2.5 rounded-lg px-2 py-1.5 text-left text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ background: checks.sample === sample.point.id ? g.press : undefined }}>
                        <span className="w-[52px] shrink-0 tabular-nums" style={{ color: tone.look }}>
                            {counts.get(sample.point.id)} of 10
                        </span>
                        <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                            <NoteText point={sample.point} />
                        </span>
                    </button>
                </li>
            ))}
        </ul>
    );
}

export function QualityView({ checks, dense = false }: { checks: Checks; dense?: boolean }) {
    return (
        <div className={`@container ${dense ? "space-y-4" : "space-y-6"}`}>
            <QualityVerdict checks={checks} dense={dense} />
            <QualityControls checks={checks} />
            <div className="grid gap-x-10 gap-y-6 @[640px]:grid-cols-[200px_minmax(0,1fr)]">
                <div className="space-y-5">
                    <Waffle checks={checks} cell={dense ? 15 : 17} />
                    <WaffleLegend checks={checks} />
                </div>
                <div className="min-w-0 space-y-5">
                    <div>
                        <p className="mb-1 text-[12px]" style={{ color: g.mute }}>
                            Worst samples
                        </p>
                        <WorstSamples checks={checks} />
                    </div>
                    <SampleDetail checks={checks} dense={dense} />
                </div>
            </div>
            <QualityNote />
        </div>
    );
}

export function QualityNote() {
    return (
        <p className="max-w-[68ch] text-[12px] leading-[1.55]" style={{ color: g.mute }}>
            Above 95 the index settings are fine. A low number points to them: a larger ef finds more and takes longer, and so does a larger m at the next build of the index.
        </p>
    );
}

// The app's questions on the map ----------------------------------------------------------------------------------------------

function verdictOf(query: AskedQuery) {
    const nearest = groupName(query.top[0]?.point.group ?? -1).toLowerCase();
    return query.hole ? `No note is about this; the nearest are ${nearest}.` : `Answered by ${nearest}.`;
}

export function QueriesVerdict({ dense = false }: { dense?: boolean }) {
    const queries = askedQueries();
    const holes = queries.filter((query) => query.hole);
    const missed = holes.reduce((sum, query) => sum + query.count, 0);
    return (
        <Verdict
            dense={dense}
            title={`${holes.length} of the app's ${queries.length} questions land where no note is`}
            detail={`The searches the app logged this week, drawn on the same map as the notes. Where notes pile up, the answers are close; in a hole, the top 10 come from far away and score lower. ${missed} of ${searchesThisWeek} searches fell in a hole.`}
            aside={<SendToAgent tag={tags.queries()} />}
        />
    );
}

/** The map with the app's questions: a ring for each, sized by how often it was searched; holes in orange. */
export function QueriesMap({ checks, className = "" }: { checks: Checks; className?: string }) {
    const queries = askedQueries();
    return (
        <MiniMap
            className={className}
            fade={0.85}
            pad={44}
            label="The map of activity_notes with the app's questions on it"
            overlay={(project) =>
                queries.map((query) => {
                    const [x, y] = project(query.x, query.y);
                    const r = 5 + Math.sqrt(query.count) * 1.6;
                    const on = checks.query === query.text;
                    const color = query.hole ? tone.look : g.text;
                    return (
                        <g
                            key={query.text}
                            transform={`translate(${x},${y})`}
                            onClick={() => checks.setQuery(on ? null : query.text)}
                            onKeyDown={(event) => {
                                if (event.key === "Enter" || event.key === " ") {
                                    event.preventDefault();
                                    checks.setQuery(on ? null : query.text);
                                }
                            }}
                            style={{ cursor: "pointer", outline: "none" }}
                            role="button"
                            tabIndex={0}
                            aria-pressed={on}
                            aria-label={query.text}
                        >
                            {query.hole ? <circle r={r + 16} fill="rgba(242,166,90,0.07)" stroke="rgba(242,166,90,0.45)" strokeDasharray="3 4" /> : null}
                            <circle r={r} fill={query.hole ? "rgba(242,166,90,0.16)" : "rgba(237,236,234,0.1)"} stroke={color} strokeOpacity={on ? 1 : 0.75} strokeWidth={on ? 2 : 1.3} />
                            {query.hole || on ? (
                                <text y={-r - (query.hole ? 22 : 8)} textAnchor="middle" fontSize={12} fill={on ? g.text : color} style={{ paintOrder: "stroke", stroke: g.sheet, strokeWidth: 4, strokeLinejoin: "round" }}>
                                    {query.text}
                                </text>
                            ) : null}
                        </g>
                    );
                })
            }
        />
    );
}

export function QueriesList({ checks, dense = false }: { checks: Checks; dense?: boolean }) {
    const queries = askedQueries();
    return (
        <ul>
            {queries.map((query) => {
                const on = checks.query === query.text;
                return (
                    <li key={query.text}>
                        <button type="button" onClick={() => checks.setQuery(on ? null : query.text)} aria-pressed={on} className={`flex w-full items-start gap-3 rounded-lg px-2.5 text-left transition-colors duration-150 hover:bg-[var(--tint)] ${dense ? "py-1.5" : "py-2"}`} style={{ background: on ? g.press : undefined }}>
                            <span className="mt-[5px] size-[9px] shrink-0 rounded-full" style={{ boxShadow: `inset 0 0 0 1.5px ${query.hole ? tone.look : g.soft}` }} />
                            <span className="min-w-0 flex-1">
                                <span className="flex items-center gap-3">
                                    <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: g.text }}>
                                        {query.text}
                                    </span>
                                    <span title="The average score of its top 10" className="shrink-0">
                                        <Score value={query.average} bar color={query.hole ? tone.look : g.soft} />
                                    </span>
                                </span>
                                <span className="mt-0.5 block text-[12px] leading-[1.45]" style={{ color: query.hole ? tone.look : g.mute }}>
                                    {query.count} searches. {verdictOf(query)}
                                </span>
                            </span>
                        </button>
                    </li>
                );
            })}
        </ul>
    );
}

/** The top hits of the chosen question, so a hole shows what the app answered with. */
export function QueryHits({ checks }: { checks: Checks }) {
    const query = askedQueries().find((item) => item.text === checks.query);
    if (!query) return null;
    return (
        <div>
            <p className="text-[12px]" style={{ color: g.mute }}>
                What “{query.text}” returns
            </p>
            <ol className="mt-1.5">
                {query.top.slice(0, 5).map((item, rank) => (
                    <li key={item.point.id} className="flex h-7 items-center gap-2.5 text-[12.5px]">
                        <span className="w-4 shrink-0 text-right tabular-nums" style={{ color: g.mute }}>
                            {rank + 1}
                        </span>
                        <Dot color={groupHue(item.point.group)} size={6} />
                        <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                            <NoteText point={item.point} />
                        </span>
                        <Score value={item.score} />
                    </li>
                ))}
            </ol>
        </div>
    );
}

export function QueriesView({ checks, dense = false, mapClass = "h-[340px]" }: { checks: Checks; dense?: boolean; mapClass?: string }) {
    return (
        <div className={`@container ${dense ? "space-y-4" : "space-y-6"}`}>
            <QueriesVerdict dense={dense} />
            <div className="grid gap-x-8 gap-y-5 @[720px]:grid-cols-[minmax(0,1.1fr)_minmax(0,1fr)]">
                <div className="min-w-0">
                    <QueriesMap checks={checks} className={`rounded-[12px] ${mapClass}`} />
                    <SampleLine className="mt-2" />
                </div>
                <div className="min-w-0 space-y-4">
                    <QueriesList checks={checks} dense={dense} />
                    <QueryHits checks={checks} />
                </div>
            </div>
        </div>
    );
}

export { pointById };

/** One pair in full, one point above the other, for an inspector: every payload field, the differing ones in orange. */
export function PairDetail({ index, dense = false }: { index: number; dense?: boolean }) {
    const pairs = duplicatePairs();
    const pair = pairs[Math.max(0, Math.min(pairs.length - 1, index))];
    const diff = new Set(differences(pair));
    const side = (point: VPoint, copy: boolean) => (
        <div className="space-y-2">
            <div className="flex items-baseline gap-2 text-[12.5px]">
                <span style={{ color: g.mute }}>{copy ? "Copy" : "Original"}</span>
                <span className={mono} style={{ color: copy ? tone.look : g.soft }}>
                    {point.id}
                </span>
            </div>
            <p className={`${dense ? "text-[13px]" : "text-[13.5px]"} leading-[1.55]`} style={{ color: g.text }}>
                <NoteText point={point} />
            </p>
            <dl className="grid grid-cols-[92px_minmax(0,1fr)] gap-x-3 gap-y-1 text-[12.5px]">
                {(["sport_type", "date", "distance_km", "athlete_id", "activity_id"] as const).map((field) => (
                    <div key={field} className="contents">
                        <dt style={{ color: g.mute }}>{field}</dt>
                        <dd className={field.endsWith("_id") ? mono : ""} style={{ color: diff.has(field) ? tone.look : g.soft }}>
                            {field === "date" ? fmt.date(point.payload.date) : String(point.payload[field] ?? "missing")}
                        </dd>
                    </div>
                ))}
            </dl>
        </div>
    );
    return (
        <div className="space-y-5">
            <div className="flex items-baseline gap-3">
                <span className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                    Pair {index + 1} of {pairs.length}
                </span>
                <span className="ml-auto">
                    <Score value={pair.score} />
                </span>
            </div>
            {side(pair.original, false)}
            {side(pair.copy, true)}
            <p className="text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                {diff.size ? `${diff.size} payload fields differ.` : "The same payload, apart from the point ID. Keep the original and delete the copy."}
            </p>
        </div>
    );
}
