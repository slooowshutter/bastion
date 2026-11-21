"use client";

// The Vectors tab of a Postgres column of type `vector` (12.8.4): strava_activities.embedding on Production, with the
// same checks as the Qdrant collection and the exact SQL each one sends.

import { ArrowUpRight } from "lucide-react";
import { Badge, Button, CodeBlock, Facts, Meter, SendToAgent, Source, fmt, g, mono, useDataNav } from "../../kit";
import { MiniMap, SampleLine } from "./graph";
import { pgProd, pgv, pgvSql } from "./logic";
import { ConnectionLine, StatusGlyph, tags, tone, type Tone } from "./parts";

export function PgvectorHeader({ dense = false }: { dense?: boolean }) {
    return (
        <div className="min-w-0">
            <div className="flex flex-wrap items-baseline gap-x-3 gap-y-1">
                <h2 className={`${mono} ${dense ? "text-[14px]" : "text-[15px]"} font-medium`} style={{ color: g.text }}>
                    {pgv.table}.{pgv.column}
                </h2>
                <span className={`${mono} text-[12.5px]`} style={{ color: g.mute }}>
                    vector({pgv.dimensions})
                </span>
            </div>
            <div className="mt-1.5 flex flex-wrap items-center gap-x-4 gap-y-1">
                <ConnectionLine production />
                <Source connection={pgProd} />
            </div>
        </div>
    );
}

type PgCheck = { title: string; tone: Tone; result: string; detail: string; sql: string[] };
const pgChecks: PgCheck[] = [
    {
        title: "Rows without a vector",
        tone: "look",
        result: fmt.int(pgv.without),
        detail: `${fmt.percent(pgv.without / pgv.rows)} of the rows have no embedding, so the search never returns them. Most have no note; the rest wait for the embed job.`,
        sql: [pgvSql.without],
    },
    { title: "Vectors of zeros", tone: "fine", result: "None", detail: "Every embedding has a direction, so cosine can compare each one.", sql: [pgvSql.zeros] },
    {
        title: "Search quality",
        tone: "look",
        result: `${pgv.quality.found} of 100`,
        detail: `With hnsw.ef_search at ${pgv.quality.efSearch}, Postgres's default, the fast search finds ${pgv.quality.found} of the exact top 10 on ${pgv.quality.samples} samples. At ${pgv.quality.better.efSearch} it finds ${pgv.quality.better.found}, in ${pgv.quality.better.fastMs} ms instead of ${pgv.quality.fastMs} ms.`,
        sql: [pgvSql.fast, pgvSql.exact],
    },
    { title: "Near duplicates", tone: "fine", result: "None", detail: "The primary key on id keeps each Strava activity once, so the webhook replay that copied 214 notes in Qdrant left this table alone.", sql: [] },
];

function QualityBars() {
    const rows = [
        { label: `ef_search ${pgv.quality.efSearch}`, found: pgv.quality.found, ms: pgv.quality.fastMs, note: "now" },
        { label: `ef_search ${pgv.quality.better.efSearch}`, found: pgv.quality.better.found, ms: pgv.quality.better.fastMs, note: "" },
    ];
    return (
        <ul className="space-y-2">
            {rows.map((row) => (
                <li key={row.label} className="grid grid-cols-[104px_minmax(0,1fr)_92px] items-center gap-3 text-[12.5px]">
                    <span className={mono} style={{ color: g.soft }}>
                        {row.label}
                    </span>
                    <Meter value={(row.found - 80) / 20} color={row.found >= 95 ? g.green : g.apricot} className="h-[6px]" />
                    <span className="tabular-nums" style={{ color: g.mute }}>
                        {row.found} in {row.ms} ms
                    </span>
                </li>
            ))}
        </ul>
    );
}

export function PgvectorView({ dense = false }: { dense?: boolean }) {
    const nav = useDataNav();
    return (
        <div className={`@container ${dense ? "space-y-6" : "space-y-9"}`}>
            <div className="flex flex-wrap items-start gap-4">
                <PgvectorHeader dense={dense} />
                <div className="ml-auto flex items-center gap-1.5">
                    <Button size="sm" tone="ghost" icon={ArrowUpRight} onClick={() => nav.open("sql-structure")}>
                        Structure
                    </Button>
                    <SendToAgent tag={tags.pgvector()} production />
                </div>
            </div>
            <div className="grid gap-x-10 gap-y-7 @[860px]:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
                <div className="min-w-0 space-y-4">
                    <div>
                        <p className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                            {fmt.int(pgv.withVector)} of {fmt.int(pgv.rows)} rows have a vector
                        </p>
                        <Meter value={pgv.withVector / pgv.rows} color={g.soft} className="mt-2.5 h-[5px] max-w-[420px]" />
                    </div>
                    <Facts
                        labelWidth={dense ? 96 : 108}
                        rows={[
                            ["Model", <span key="m">{pgv.model}, from the column's comment</span>],
                            ["Index", <span key="i" className={mono}>{pgv.index}</span>],
                            ["Method", `${pgv.method}, m ${pgv.m}, ef_construction ${pgv.efConstruction}`],
                            ["Distance", <span key="d">Cosine, <span className={mono}>vector_cosine_ops</span></span>],
                            ["Index size", `${fmt.bytes(pgv.bytes)}, read 18,204 times`],
                            ["Checked", `${pgv.checkedAt}, the exact search took ${pgv.quality.took}`],
                        ]}
                    />
                </div>
                <div className="min-w-0">
                    <MiniMap className={`rounded-[12px] ${dense ? "h-[200px]" : "h-[232px]"}`} label="The map of strava_activities.embedding" />
                    <SampleLine of="1.2 M rows" className="mt-2" />
                </div>
            </div>
            <div>
                <h3 className="mb-1 text-[13.5px] font-semibold" style={{ color: g.text }}>
                    The checks
                </h3>
                <p className="mb-3 text-[12.5px]" style={{ color: g.mute }}>
                    Read only on Production: each one is a SELECT, and the exact search turns the index off for its own transaction.
                </p>
                <ul className={dense ? "space-y-4" : "space-y-6"}>
                    {pgChecks.map((check) => (
                        <li key={check.title} className="grid grid-cols-[18px_minmax(0,1fr)] gap-x-3">
                            <span className="mt-[2px]">
                                <StatusGlyph value={check.tone} />
                            </span>
                            <div className="min-w-0">
                                <div className="flex items-baseline gap-3">
                                    <span className="text-[13.5px] font-medium" style={{ color: g.text }}>
                                        {check.title}
                                    </span>
                                    <span className="text-[12.5px] tabular-nums" style={{ color: check.tone === "look" ? tone.look : g.mute }}>
                                        {check.result}
                                    </span>
                                </div>
                                <p className="mt-1 max-w-[72ch] text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                                    {check.detail}
                                </p>
                                {check.title === "Search quality" ? (
                                    <div className="mt-3 max-w-[520px]">
                                        <QualityBars />
                                    </div>
                                ) : null}
                                {check.sql.length ? (
                                    <div className={`mt-3 grid gap-2 ${check.sql.length > 1 ? "@[900px]:grid-cols-2" : ""}`}>
                                        {check.sql.map((sql) => (
                                            <CodeBlock key={sql} code={sql} className="max-w-[560px]" />
                                        ))}
                                    </div>
                                ) : null}
                            </div>
                        </li>
                    ))}
                </ul>
            </div>
            <div className="flex items-center gap-3 text-[12.5px]" style={{ color: g.mute }}>
                <Badge tone="red">Production</Badge>
                <span>Edits are off. Turning them on asks again each time this screen opens.</span>
            </div>
        </div>
    );
}
