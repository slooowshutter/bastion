"use client";

// C. Wall: everything at once in a dense working grid. The numbers in a row of four, the slow log beside the big keys,
// the console under them, and the live feed streaming down the right edge.

import { useEffect, useState } from "react";
import { Segmented, Source, fmt, g } from "../../kit";
import { connectionOf, policyShort } from "./logic";
import type { Model } from "./model";
import { BiggestKeys, ConnectionSwitch, ConsoleView, HitBar, LocalOff, MemoryBar, MonitorView, PrefixMemory, PubSubView, ReadOnlyMark, SlowLog, WalkHead, serverWords, totalKeys } from "./parts";

const card = "rounded-[12px]";
const cardStyle = { background: "rgba(255,255,255,0.028)", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.04)" };
const under = "#232322";

function Card({ title, aside, children, className = "", bodyClass = "px-3.5 pb-3" }: { title: React.ReactNode; aside?: React.ReactNode; children: React.ReactNode; className?: string; bodyClass?: string }) {
    return (
        <section className={`${card} flex min-h-0 flex-col ${className}`} style={cardStyle}>
            <div className="flex h-9 shrink-0 items-center gap-2 px-3.5">
                <h3 className="text-[12.5px] font-semibold" style={{ color: g.text }}>
                    {title}
                </h3>
                {aside ? (
                    <span className="ml-auto min-w-0 truncate text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {aside}
                    </span>
                ) : null}
            </div>
            <div className={`min-h-0 flex-1 ${bodyClass}`}>{children}</div>
        </section>
    );
}

export function VariantC({ model }: { model: Model }) {
    const facts = model.facts;
    const connection = connectionOf(model.conn);
    const [feed, setFeed] = useState<"pubsub" | "monitor">(model.view === "monitor" ? "monitor" : "pubsub");
    const [picked, setPicked] = useState<number | null>(model.shot === "slowlog" ? (facts?.slowlog[0]?.id ?? null) : null);
    // The console can open Pub/Sub or MONITOR: the feed follows.
    useEffect(() => {
        if (model.view === "pubsub" || model.view === "monitor") setFeed(model.view);
    }, [model.view]);

    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="flex h-12 shrink-0 items-center gap-3 px-4">
                <ConnectionSwitch model={model} size="sm" />
                <Source connection={connection} className="shrink-0" />
                {facts ? (
                    <span className="min-w-0 truncate text-[12px]" style={{ color: g.mute }}>
                        {serverWords(facts)}
                    </span>
                ) : null}
                <span className="ml-auto shrink-0">{facts ? <ReadOnlyMark facts={facts} /> : null}</span>
            </header>
            {!facts ? (
                <LocalOff model={model} />
            ) : (
                <div className="@container min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    <div className="flex h-full min-h-0 gap-2 px-2 pb-2 @max-[1100px]:h-auto @max-[1100px]:flex-col @max-[1100px]:overflow-visible">
                        <div className="flex min-h-0 min-w-0 flex-1 flex-col gap-2">
                            <div className="grid shrink-0 grid-cols-4 gap-2 @max-[1100px]:grid-cols-2">
                                <Card title="Memory" aside={facts.memory.max ? `${Math.round((facts.memory.used / facts.memory.max) * 100)} percent, peak ${fmt.bytes(facts.memory.peak)}` : "No limit"}>
                                    <p className="mb-2 text-[13px] tabular-nums" style={{ color: g.mute }}>
                                        <span className="font-semibold" style={{ color: g.text }}>
                                            {fmt.bytes(facts.memory.used)}
                                        </span>
                                        {facts.memory.max ? ` of ${fmt.bytes(facts.memory.max)}` : " used"}
                                    </p>
                                    <MemoryBar facts={facts} height={6} />
                                    <p className="mt-2.5 truncate text-[12px]" style={{ color: g.soft }} title={facts.memory.note}>
                                        <span className="font-[family-name:var(--code-font)]" style={{ color: g.text }}>
                                            {facts.memory.policy}
                                        </span>{" "}
                                        {policyShort(facts.memory.policy)}
                                    </p>
                                </Card>
                                <Card title="Reads" aside={`${fmt.int(facts.opsPerSecond)} a second`}>
                                    <p className="mb-2 text-[13px] tabular-nums" style={{ color: g.mute }} title={`${fmt.int(facts.hits)} hits, ${fmt.int(facts.misses)} misses`}>
                                        <span className="font-semibold" style={{ color: g.text }}>
                                            {facts.hits + facts.misses ? `${((facts.hits / (facts.hits + facts.misses)) * 100).toFixed(1)} percent` : "No reads"}
                                        </span>{" "}
                                        hit rate
                                    </p>
                                    <HitBar facts={facts} />
                                    <p className="mt-2.5 truncate text-[12px] tabular-nums" style={{ color: g.mute }}>
                                        {fmt.compact(facts.hits)} hits, {fmt.compact(facts.misses)} misses
                                    </p>
                                </Card>
                                <Card title="Clients" aside={`of ${fmt.int(facts.clients.max)}`}>
                                    <p className="mb-2 text-[13px] tabular-nums" style={{ color: g.mute }}>
                                        <span className="font-semibold" style={{ color: g.text }}>
                                            {facts.clients.connected}
                                        </span>{" "}
                                        connected, {facts.clients.blocked} blocked
                                    </p>
                                    <div className="flex h-[6px] gap-[2px] overflow-hidden rounded-full" role="img" aria-label="Clients by name">
                                        {facts.clients.groups.map((group) => (
                                            <span key={group.name} title={`${group.name}: ${group.count}`} style={{ flex: group.count, background: group.blocked ? g.mute : g.soft }} />
                                        ))}
                                    </div>
                                    <p className="mt-2.5 truncate text-[12px]" style={{ color: g.mute }}>
                                        {facts.clients.groups
                                            .slice(0, 3)
                                            .map((group) => `${group.name} ${group.count}`)
                                            .join(", ")}
                                    </p>
                                </Card>
                                <Card title="Keys" aside={`${facts.databases.length} ${facts.databases.length === 1 ? "database" : "databases"}`}>
                                    <p className="mb-2 text-[13px] tabular-nums" style={{ color: g.mute }}>
                                        <span className="font-semibold" style={{ color: g.text }}>
                                            {fmt.int(totalKeys(facts))}
                                        </span>{" "}
                                        keys
                                    </p>
                                    <ul className="space-y-1">
                                        {facts.databases.map((db) => (
                                            <li key={db.db} className="flex items-center gap-2 text-[12px] tabular-nums" title={`${fmt.int(db.withTtl)} with a lifetime, ${fmt.lifetime(db.avgTtlSeconds)} left on average`}>
                                                <span className="w-7 font-[family-name:var(--code-font)]" style={{ color: g.soft }}>
                                                    db{db.db}
                                                </span>
                                                <span className="h-[4px] min-w-0 flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.08)" }}>
                                                    <span className="block h-full rounded-full" style={{ width: `${db.keys ? (db.withTtl / db.keys) * 100 : 0}%`, background: g.soft }} />
                                                </span>
                                                <span className="w-[68px] text-right" style={{ color: g.mute }}>
                                                    {fmt.compact(db.keys)}
                                                </span>
                                            </li>
                                        ))}
                                    </ul>
                                </Card>
                            </div>
                            <div className="grid min-h-0 flex-1 grid-cols-2 gap-2 @max-[1100px]:grid-cols-1">
                                <Card title="Slow log" aside={facts.slowlog.length ? `${facts.slowlog.length} slower than ${(facts.slowerThan / 1000).toFixed(0)} ms` : undefined} bodyClass="overflow-y-auto px-3.5 pb-2 [scrollbar-width:thin]" className="@max-[1100px]:h-[300px]">
                                    <SlowLog facts={facts} dense picked={picked} onPick={(entry) => setPicked(picked === entry.id ? null : entry.id)} expand under={under} />
                                </Card>
                                <Card title="Big keys" aside={model.walk.status === "done" ? `${fmt.int(model.walk.total)} keys read` : undefined} bodyClass="flex min-h-0 flex-col px-3.5 pb-2" className="@max-[1100px]:h-[420px]">
                                    <WalkHead model={model} compact />
                                    {model.walk.status !== "idle" ? (
                                        <div className="mt-3 min-h-0 flex-1 overflow-y-auto pr-1 [scrollbar-width:thin]">
                                            <PrefixMemory model={model} dense limit={5} />
                                            <div className="mt-3">
                                                <BiggestKeys model={model} dense under={under} />
                                            </div>
                                        </div>
                                    ) : null}
                                </Card>
                            </div>
                            <Card title="Console" aside="db0" className="h-[236px] shrink-0" bodyClass="">
                                <ConsoleView model={model} dense />
                            </Card>
                        </div>
                        <section className={`${card} flex w-[400px] shrink-0 flex-col @max-[1100px]:h-[420px] @max-[1100px]:w-full`} style={cardStyle}>
                            <div className="flex h-11 shrink-0 items-center gap-2 px-3">
                                <Segmented
                                    label="Live"
                                    size="sm"
                                    value={feed}
                                    onChange={(id) => {
                                        setFeed(id);
                                        model.setView(id);
                                    }}
                                    options={[
                                        { id: "pubsub", label: "Pub/Sub" },
                                        { id: "monitor", label: "MONITOR" },
                                    ]}
                                />
                                <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                                    Live
                                </span>
                            </div>
                            <div className="min-h-0 flex-1">{feed === "pubsub" ? <PubSubView model={model} dense /> : <MonitorView model={model} dense />}</div>
                        </section>
                    </div>
                </div>
            )}
        </div>
    );
}
