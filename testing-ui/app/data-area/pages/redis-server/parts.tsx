"use client";

// The pieces the five variants of the Redis server page are made of. Each variant arranges them in its own way:
// the facts of the server, "Find big keys", Pub/Sub, MONITOR and the console.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronDown, ChevronRight, Copy, Lock, Pause, Play, Plus, Square, X } from "lucide-react";
import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import {
    Badge,
    Button,
    CompletionMenu,
    Field,
    IconButton,
    Menu,
    MenuButton,
    Meter,
    SendToAgent,
    Sheet,
    SplitBar,
    TagMark,
    Working,
    completionKeys,
    ease,
    fmt,
    g,
    mono,
    rankItems,
    say,
    stroke,
    useDataNav,
    type CompletionItem,
} from "../../kit";
import { pubsubChannels, type RedisKeyRow } from "../../data";
import {
    argAt,
    argParts,
    clock,
    commandOf,
    connectionOf,
    ghostOf,
    groupWord,
    hitRate,
    micros,
    prefixHue,
    redisConnections,
    suggestionsAt,
    typeWord,
    words,
    type CommandDoc,
    type Node,
    type ServerFacts,
    type SlowEntry,
} from "./logic";
import type { ConsoleEntry, LiveView, Model } from "./model";

// Small helpers ----------------------------------------------------------------------------------------------------------

const pct = (share: number, digits = 0) => `${(share * 100).toFixed(digits)} percent`;
/** A share of the memory: whole percents, a tenth under 1 percent, and "under 0.1" below that. */
export const shareWords = (share: number) => (share === 0 ? "0 percent" : share < 0.001 ? "< 0.1 percent" : share < 0.01 ? `${(share * 100).toFixed(1)} percent` : `${Math.round(share * 100)} percent`);
const fade = "linear-gradient(to right, #000 calc(100% - 24px), transparent)";

/** Keeps a live list at its last line, unless the owner scrolled up to read. */
function useStickToBottom<T extends HTMLElement>(count: number) {
    const ref = useRef<T>(null);
    const stuck = useRef(true);
    useEffect(() => {
        const element = ref.current;
        if (!element) return;
        const onScroll = () => {
            stuck.current = element.scrollHeight - element.scrollTop - element.clientHeight < 40;
        };
        element.addEventListener("scroll", onScroll, { passive: true });
        return () => element.removeEventListener("scroll", onScroll);
    }, []);
    useLayoutEffect(() => {
        const element = ref.current;
        if (element && stuck.current) element.scrollTop = element.scrollHeight;
    }, [count]);
    return ref;
}

/** The size of an element, kept up to date. */
export function useSize<T extends HTMLElement>() {
    const ref = useRef<T>(null);
    const [size, setSize] = useState({ w: 0, h: 0 });
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const observer = new ResizeObserver(() => setSize({ w: element.clientWidth, h: element.clientHeight }));
        observer.observe(element);
        setSize({ w: element.clientWidth, h: element.clientHeight });
        return () => observer.disconnect();
    }, []);
    return [ref, size] as const;
}

/** The hue of a key's prefix, the same as its bar in "Memory by prefix". */
export function hueOfKey(facts: ServerFacts, name: string): string {
    const index = facts.prefixes.findIndex((item) => name.startsWith(item.prefix) || name === item.prefix);
    return index >= 0 && index < 8 ? prefixHue(index) : g.faint;
}

// The connection ---------------------------------------------------------------------------------------------------------

/** The connection, its tag, and a menu to the other Redis of the project (12.2). */
export function ConnectionSwitch({ model, size = "md" }: { model: Model; size?: "sm" | "md" }) {
    const connection = connectionOf(model.conn);
    return (
        <MenuButton
            label={`Connection: ${connection.name}. Switch to another Redis`}
            className={`-ml-2 h-8 px-2 ${size === "md" ? "text-[14px]" : "text-[13px]"}`}
            width={300}
            menu={(close) =>
                redisConnections.map((id) => {
                    const item = connectionOf(id);
                    const on = id === model.conn;
                    return (
                        <button
                            key={id}
                            type="button"
                            role="menuitemradio"
                            aria-checked={on}
                            onClick={() => {
                                model.setConn(id);
                                close();
                            }}
                            className="flex w-full flex-col gap-0.5 rounded-lg px-2.5 py-2 text-left transition-colors duration-100 hover:bg-white/[0.06]"
                            style={{ background: on ? "rgba(255,255,255,0.05)" : undefined }}
                        >
                            <span className="flex w-full items-center gap-2 text-[13px]" style={{ color: g.text }}>
                                <span className="font-medium">{item.name}</span>
                                <TagMark tag={item.tag} size="sm" />
                                <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                                    {id === "redis-local" && model.local !== "on" ? "Not running" : item.server || item.product}
                                </span>
                            </span>
                            <span className={`${mono} text-[11.5px]`} style={{ color: g.mute }}>
                                {item.source.file} · {item.source.key}
                            </span>
                        </button>
                    );
                })
            }
        >
            <span className="font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                {connection.name}
            </span>
            <TagMark tag={connection.tag} size="sm" />
            <ChevronDown size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuButton>
    );
}

/** What the server said it is at the first connect, and how long it has run. */
export function serverWords(facts: ServerFacts): string {
    return `${facts.product} on ${facts.where}. Up ${facts.uptime}.`;
}

export function ReadOnlyMark({ facts }: { facts: ServerFacts }) {
    if (!facts.readOnly) return null;
    return (
        <span title={`Bastion uses ${facts.readOnlyBy ?? "a read-only key"} until you turn edits on for this connection. Commands that write are refused.`} className="inline-flex items-center gap-1 text-[12px]" style={{ color: g.mute }}>
            <Lock size={12} strokeWidth={stroke} aria-hidden />
            Read only
        </span>
    );
}

// Memory ---------------------------------------------------------------------------------------------------------------

/** The memory used, against the limit: the bar ends at the limit; a tick marks the peak. */
export function MemoryBar({ facts, height = 8 }: { facts: ServerFacts; height?: number }) {
    const { used, peak, max } = facts.memory;
    if (!max)
        return (
            <div className="relative w-full" style={{ height }} role="img" aria-label={`${fmt.bytes(used)} used, no limit`}>
                <div className="absolute inset-0 rounded-full" style={{ background: "linear-gradient(to right, rgba(255,255,255,0.08), rgba(255,255,255,0))" }} />
                <div className="absolute inset-y-0 left-0 rounded-full" style={{ width: 28, background: g.soft }} />
            </div>
        );
    return (
        <div className="relative w-full" role="img" aria-label={`${fmt.bytes(used)} used of ${fmt.bytes(max)}, ${pct(used / max)}. Peak ${fmt.bytes(peak)}`}>
            <div className="overflow-hidden rounded-full" style={{ height, background: "rgba(255,255,255,0.07)" }}>
                <div className="h-full rounded-full transition-[width] duration-300" style={{ width: `${(used / max) * 100}%`, background: g.soft }} />
            </div>
            <span aria-hidden title={`Peak ${fmt.bytes(peak)}`} className="absolute block w-[2px] rounded-full" style={{ left: `calc(${(peak / max) * 100}% - 1px)`, top: -3, height: height + 6, background: g.mute }} />
        </div>
    );
}

/** "212 MB of 256 MB", the used part in the text color. */
export function MemoryWords({ facts, className = "text-[15px]" }: { facts: ServerFacts; className?: string }) {
    const { used, max } = facts.memory;
    return (
        <span className={`tabular-nums ${className}`} style={{ color: g.mute }}>
            <span className="font-semibold" style={{ color: g.text }}>
                {fmt.bytes(used)}
            </span>
            {max ? ` of ${fmt.bytes(max)}` : " used, no limit set"}
        </span>
    );
}

/** What Redis drops when full: the policy's name, and what it means in words. */
export function PolicyWords({ facts, className = "" }: { facts: ServerFacts; className?: string }) {
    return (
        <p className={`text-[13px] leading-[1.55] ${className}`} style={{ color: g.soft }}>
            <span className={`${mono} mr-1.5 rounded-[5px] px-1.5 py-[1px] text-[12px]`} style={{ background: "rgba(255,255,255,0.06)", color: g.text }}>
                {facts.memory.policy}
            </span>
            {facts.memory.note}
        </p>
    );
}

/** The share of reads that found their key. */
export function HitWords({ facts, className = "text-[15px]" }: { facts: ServerFacts; className?: string }) {
    const rate = hitRate(facts);
    if (rate === null)
        return (
            <span className={className} style={{ color: g.mute }}>
                No reads yet
            </span>
        );
    return (
        <span className={`tabular-nums ${className}`} style={{ color: g.mute }}>
            <span className="font-semibold" style={{ color: g.text }}>
                {(rate * 100).toFixed(1)} percent
            </span>{" "}
            of reads found their key
        </span>
    );
}

export function HitBar({ facts, height = 6 }: { facts: ServerFacts; height?: number }) {
    const rate = hitRate(facts) ?? 0;
    return (
        <SplitBar
            height={height}
            label={`Hits ${pct(rate, 1)}, misses ${pct(1 - rate, 1)}`}
            parts={[
                { label: "Hits", share: rate, color: g.soft },
                { label: "Misses", share: 1 - rate, color: "rgba(255,255,255,0.16)" },
            ]}
        />
    );
}

export function hitDetail(facts: ServerFacts): string {
    return `${fmt.int(facts.hits)} hits and ${fmt.int(facts.misses)} misses since the server started, ${facts.uptime} ago.`;
}

// Clients and databases ------------------------------------------------------------------------------------------------

export function ClientList({ facts, dense = false }: { facts: ServerFacts; dense?: boolean }) {
    const max = Math.max(...facts.clients.groups.map((group) => group.count));
    return (
        <ul className={dense ? "space-y-0.5" : "space-y-1"}>
            {facts.clients.groups.map((group) => (
                <li key={group.name} title={`${group.what}. ${group.addr}`} className={`grid items-center gap-3 rounded-md ${dense ? "h-6 text-[12.5px]" : "h-7 text-[13px]"}`} style={{ gridTemplateColumns: "minmax(0,1fr) 72px 28px" }}>
                    <span className="flex min-w-0 items-baseline gap-2">
                        <span className="truncate" style={{ color: g.text }}>
                            {group.name}
                        </span>
                        {group.blocked ? (
                            <span className="shrink-0 text-[12px]" style={{ color: g.mute }}>
                                {group.blocked} waiting
                            </span>
                        ) : null}
                    </span>
                    <Meter value={group.count / max} color="rgba(169,168,164,0.7)" className="h-[5px]" track="rgba(255,255,255,0.05)" />
                    <span className="text-right tabular-nums" style={{ color: g.soft }}>
                        {group.count}
                    </span>
                </li>
            ))}
        </ul>
    );
}

export function clientWords(facts: ServerFacts): string {
    return `${facts.clients.connected} connected of ${fmt.int(facts.clients.max)}. ${facts.clients.blocked} blocked, waiting for a job.`;
}

/** Each database that holds keys, with how many have a lifetime. */
export function DatabaseList({ facts, dense = false }: { facts: ServerFacts; dense?: boolean }) {
    return (
        <ul className={dense ? "space-y-3" : "space-y-4"}>
            {facts.databases.map((db) => {
                const share = db.keys ? db.withTtl / db.keys : 0;
                return (
                    <li key={db.db} title={db.keys ? `${fmt.int(db.withTtl)} keys with a lifetime, ${fmt.lifetime(db.avgTtlSeconds)} left on average` : undefined}>
                        <div className={`mb-1.5 flex items-baseline gap-2.5 whitespace-nowrap ${dense ? "text-[12.5px]" : "text-[13px]"}`}>
                            <span className={`${mono} text-[12.5px]`} style={{ color: g.soft }}>
                                db{db.db}
                            </span>
                            <span className="tabular-nums" style={{ color: g.text }}>
                                {fmt.int(db.keys)} keys
                            </span>
                            <span className="ml-auto min-w-0 truncate text-[12px]" style={{ color: g.mute }}>
                                {db.keys ? (share === 1 ? "All with a lifetime" : `${pct(share)} with a lifetime`) : "Empty"}
                            </span>
                        </div>
                        <SplitBar
                            height={dense ? 4 : 5}
                            label={`db${db.db}: ${fmt.int(db.withTtl)} keys with a lifetime, ${fmt.int(db.keys - db.withTtl)} without`}
                            parts={[
                                { label: "With a lifetime", share, color: g.soft },
                                { label: "No lifetime", share: 1 - share, color: "rgba(255,255,255,0.14)" },
                            ]}
                        />
                        {!dense && db.keys ? (
                            <p className="mt-1.5 text-[12px]" style={{ color: g.mute }}>
                                {fmt.lifetime(db.avgTtlSeconds)} left on average
                            </p>
                        ) : null}
                    </li>
                );
            })}
        </ul>
    );
}

export const totalKeys = (facts: ServerFacts) => facts.databases.reduce((sum, db) => sum + db.keys, 0);

// The slow log -----------------------------------------------------------------------------------------------------------

/** The slow log: newest first, how long each took (a bar against the slowest), the command and who sent it. */
export function SlowLog({ facts, dense = false, picked, onPick, wide = false, expand = false, under = "#262625", limit }: { facts: ServerFacts; dense?: boolean; picked?: number | null; onPick?: (entry: SlowEntry) => void; wide?: boolean; expand?: boolean; under?: string; limit?: number }) {
    if (!facts.slowlog.length)
        return (
            <p className="text-[13px] leading-[1.55]" style={{ color: g.mute }}>
                Nothing took longer than {micros(facts.slowerThan)} since the server started.
            </p>
        );
    const slowest = Math.max(...facts.slowlog.map((entry) => entry.micros));
    return (
        <ul className="-mx-2">
            {facts.slowlog.slice(0, limit).map((entry) => {
                const [addr, ...who] = entry.client.split(" ");
                const on = picked === entry.id;
                return (
                    <li key={entry.id}>
                        <div className="group relative">
                            <button
                                type="button"
                                onClick={() => onPick?.(entry)}
                                aria-pressed={onPick ? on : undefined}
                                className={`grid w-full items-center gap-3 rounded-lg px-2 text-left transition-colors duration-150 ${dense ? "h-7 text-[12.5px]" : "h-9 text-[13px]"} ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                style={{ gridTemplateColumns: wide ? "64px 112px minmax(0,1fr) 150px" : dense ? "54px 76px minmax(0,1fr)" : "60px 92px minmax(0,1fr)" }}
                            >
                                <span className="tabular-nums" style={{ color: g.mute }}>
                                    {entry.at}
                                </span>
                                <span className="flex items-center gap-2">
                                    <span className="h-[5px] shrink-0 rounded-full" style={{ width: `${Math.max(6, (entry.micros / slowest) * (wide ? 44 : 30))}px`, background: g.soft }} />
                                    <span className="tabular-nums" style={{ color: g.text }}>
                                        {micros(entry.micros)}
                                    </span>
                                </span>
                                <span className={`${mono} min-w-0 truncate text-[12px]`} style={{ color: g.soft, maskImage: fade }}>
                                    {entry.command}
                                </span>
                                {wide ? (
                                    <span className="truncate text-[12px]" style={{ color: g.mute }} title={addr}>
                                        {who.join(" ")}
                                    </span>
                                ) : null}
                            </button>
                            <span className="pointer-events-none absolute inset-y-0 right-0 flex items-center rounded-r-lg pl-8 pr-1 opacity-0 transition-opacity duration-150 group-focus-within:pointer-events-auto group-focus-within:opacity-100 group-hover:pointer-events-auto group-hover:opacity-100" style={{ background: `linear-gradient(to right, transparent, ${under} 28px)` }}>
                                <SendToAgent tagOf={() => slowTag(entry, facts)} tone="quiet" size="sm" />
                            </span>
                        </div>
                        {expand && on ? (
                            <div className="px-2 pb-4 pt-2">
                                <SlowDetail entry={entry} facts={facts} />
                            </div>
                        ) : null}
                    </li>
                );
            })}
        </ul>
    );
}

export function slowTag(entry: SlowEntry, facts: ServerFacts) {
    const command = entry.command.split(" ").slice(0, 2).join(" ");
    return { kind: "query" as const, label: `slow log: ${command}, ${micros(entry.micros)}`, detail: `From ${facts.connection.name} at ${entry.at}, sent by ${entry.client.split(" ").slice(1).join(" ")}: ${entry.command}` };
}

/** One slow log entry, in full: for the variants that open it beside the list. */
export function SlowDetail({ entry, facts }: { entry: SlowEntry; facts: ServerFacts }) {
    const [addr, ...who] = entry.client.split(" ");
    return (
        <div className="space-y-3">
            <p className={`${mono} whitespace-pre-wrap break-all rounded-[10px] px-3.5 py-3 text-[12.5px] leading-[20px]`} style={{ background: "rgba(255,255,255,0.035)", color: g.text }}>
                {entry.command}
            </p>
            <dl className="grid grid-cols-[96px_minmax(0,1fr)] gap-x-4 gap-y-1.5 text-[13px]">
                <dt style={{ color: g.mute }}>Took</dt>
                <dd style={{ color: g.text }}>{micros(entry.micros)}</dd>
                <dt style={{ color: g.mute }}>At</dt>
                <dd style={{ color: g.text }}>{entry.at}, today</dd>
                <dt style={{ color: g.mute }}>Sent by</dt>
                <dd style={{ color: g.text }}>
                    {who.join(" ")}{" "}
                    <span className={`${mono} text-[12px]`} style={{ color: g.mute }}>
                        {addr}
                    </span>
                </dd>
                <dt style={{ color: g.mute }}>Entry</dt>
                <dd className="tabular-nums" style={{ color: g.soft }}>
                    {fmt.int(entry.id)}
                </dd>
            </dl>
            <SendToAgent tag={slowTag(entry, facts)} />
        </div>
    );
}

// Find big keys -----------------------------------------------------------------------------------------------------------

/** The line and the buttons of the walk: start it, follow it, stop it. */
export function WalkHead({ model, compact = false }: { model: Model; compact?: boolean }) {
    const { walk } = model;
    const facts = model.facts;
    if (!facts) return null;
    if (walk.status === "idle")
        return (
            <div className={compact ? "flex items-center gap-3" : "flex items-start gap-4"}>
                <p className="min-w-0 flex-1 text-[13px] leading-[1.55]" style={{ color: g.mute }}>
                    {compact ? `Walks all ${fmt.int(walk.total)} keys of db0 with their size.` : `Walks all ${fmt.int(walk.total)} keys of db0, 1,000 at a time, with the size of each. It keeps the 50 biggest and adds up each prefix. It runs only when you ask.`}
                </p>
                <Button tone="primary" size="sm" onClick={walk.start}>
                    Find big keys
                </Button>
            </div>
        );
    const read = `Read ${fmt.int(walk.read)} of ${fmt.int(walk.total)} keys`;
    return (
        <div className="space-y-2">
            <div className="flex items-center gap-3 text-[13px]">
                {walk.status === "walking" ? <Working label="Walking the keys" /> : null}
                <span className="sr-only" role="status">
                    {walk.status === "walking" ? "Walking the keys" : walk.status === "stopped" ? "The walk stopped" : `The walk read all ${fmt.int(walk.total)} keys`}
                </span>
                <span className="min-w-0 flex-1 truncate tabular-nums" style={{ color: walk.status === "done" ? g.mute : g.text }}>
                    {walk.status === "done" ? `Read ${fmt.int(walk.total)} keys in ${fmt.ms(walk.ms)}` : walk.status === "stopped" ? `Stopped. ${read}` : read}
                </span>
                {walk.status === "walking" ? (
                    <Button size="sm" icon={Square} onClick={walk.stop}>
                        Stop
                    </Button>
                ) : walk.status === "stopped" ? (
                    <>
                        <Button size="sm" tone="ghost" onClick={walk.start}>
                            Start over
                        </Button>
                        <Button size="sm" icon={Play} onClick={walk.resume}>
                            Go on
                        </Button>
                    </>
                ) : (
                    <Button size="sm" tone="ghost" onClick={walk.start}>
                        Walk again
                    </Button>
                )}
            </div>
            {walk.status !== "done" ? <Meter value={walk.read / Math.max(1, walk.total)} color={g.soft} className="h-[3px]" /> : null}
        </div>
    );
}

/** The memory of each prefix, as far as the walk has read: one bar split in parts, then a row for each. */
export function PrefixMemory({ model, dense = false, bar = true, limit }: { model: Model; dense?: boolean; bar?: boolean; limit?: number }) {
    const facts = model.facts;
    if (!facts) return null;
    const share = model.walk.total ? model.walk.read / model.walk.total : 0;
    const used = facts.memory.used;
    const rows = facts.prefixes.slice(0, limit);
    return (
        <div className={dense ? "space-y-2" : "space-y-3"}>
            {bar ? <SplitBar height={dense ? 6 : 10} label="Memory by prefix" parts={facts.prefixes.map((item, index) => ({ label: item.prefix, share: (item.bytes * share) / used, color: index < 8 ? prefixHue(index) : g.faint }))} /> : null}
            <ul className={dense ? "" : "space-y-0.5"}>
                {rows.map((item, index) => (
                    <li key={item.prefix} className={`grid items-center gap-3 ${dense ? "h-6 text-[12.5px]" : "h-7 text-[13px]"}`} style={{ gridTemplateColumns: "10px minmax(0,1fr) 70px 84px" }}>
                        <span aria-hidden className="size-[8px] rounded-[3px]" style={{ background: index < 8 ? prefixHue(index) : g.faint }} />
                        <span className="flex min-w-0 items-baseline gap-2">
                            <span className={`${mono} truncate text-[12.5px]`} style={{ color: g.text }}>
                                {item.prefix}
                            </span>
                            <span className="truncate text-[12px]" style={{ color: g.mute }}>
                                {fmt.int(item.keys * share)} {Math.round(item.keys * share) === 1 ? "key" : "keys"}
                            </span>
                        </span>
                        <span className="text-right tabular-nums" style={{ color: g.soft }}>
                            {fmt.bytes(item.bytes * share)}
                        </span>
                        <span className="text-right tabular-nums" style={{ color: g.text }}>
                            {shareWords((item.bytes * share) / used)}
                        </span>
                    </li>
                ))}
            </ul>
        </div>
    );
}

/** The biggest keys the walk found so far, with their share of the memory. */
export function BiggestKeys({ model, dense = false, limit = 50, prefix = null, under = "#262625" }: { model: Model; dense?: boolean; limit?: number; prefix?: string | null; under?: string }) {
    const facts = model.facts;
    const nav = useDataNav();
    if (!facts) return null;
    const rows = model.walk.top.filter((key) => !prefix || key.name.startsWith(prefix)).slice(0, limit);
    if (!rows.length) return null;
    return (
        <ol className="-mx-2">
            {rows.map((key, index) => (
                <li key={key.name} className="group relative">
                    <div className={`grid items-center gap-3 rounded-lg px-2 transition-colors duration-150 hover:bg-[var(--tint)] ${dense ? "h-7 text-[12.5px]" : "h-8 text-[13px]"}`} style={{ gridTemplateColumns: "22px minmax(0,1fr) 76px 64px" }}>
                        <span className="text-right text-[12px] tabular-nums" style={{ color: g.faint }}>
                            {index + 1}
                        </span>
                        <span className="flex min-w-0 items-center gap-2">
                            <span aria-hidden className="size-[6px] shrink-0 rounded-full" style={{ background: hueOfKey(facts, key.name) }} />
                            <span className={`${mono} min-w-0 truncate text-[12.5px]`} style={{ color: g.text, maskImage: fade }}>
                                {key.name}
                            </span>
                        </span>
                        <span className="truncate text-[12px]" style={{ color: g.mute }}>
                            {typeWord[key.type]}
                        </span>
                        <span className="text-right tabular-nums" style={{ color: g.soft }}>
                            {fmt.bytes(key.bytes)}
                        </span>
                    </div>
                    <span className="pointer-events-none absolute inset-y-0 right-0 flex items-center gap-1 rounded-r-lg pl-8 pr-1 opacity-0 transition-opacity duration-150 group-focus-within:pointer-events-auto group-focus-within:opacity-100 group-hover:pointer-events-auto group-hover:opacity-100" style={{ background: `linear-gradient(to right, transparent, ${under} 28px)` }}>
                        <Button size="sm" tone="ghost" onClick={() => nav.open("redis-keys")}>
                            Open
                        </Button>
                        <SendToAgent tag={keyTag(key)} />
                    </span>
                </li>
            ))}
        </ol>
    );
}

export function keyTag(key: RedisKeyRow) {
    return { kind: "redis-key" as const, label: `${key.name}: ${typeWord[key.type]}, ${fmt.bytes(key.bytes)}`, detail: "From Upstash Redis, found by Find big keys" };
}

// Live: the tabs -----------------------------------------------------------------------------------------------------------

export const liveNames: Record<LiveView, string> = { pubsub: "Pub/Sub", monitor: "MONITOR", console: "Console" };

/** Graphite's tabs for the live views, with a quiet sign when one is running. */
export function LiveTabs({ model, views = ["pubsub", "monitor", "console"], className = "" }: { model: Model; views?: LiveView[]; className?: string }) {
    return (
        <div role="tablist" aria-label="Live" className={`flex items-center gap-1 ${className}`}>
            {views.map((view) => {
                const on = model.view === view;
                const live = (view === "pubsub" && model.pubsub.subs.length > 0) || (view === "monitor" && model.monitor.running);
                return (
                    <button
                        key={view}
                        type="button"
                        role="tab"
                        aria-selected={on}
                        onClick={() => model.setView(view)}
                        className={`flex h-7 items-center gap-2 rounded-[8px] px-2.5 text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)] text-[var(--text)]" : "text-[var(--soft)] hover:bg-[var(--tint)] hover:text-[var(--text)]"}`}
                    >
                        {liveNames[view]}
                        {live ? <span aria-label="Running" className="ide-pulse size-[6px] rounded-full" style={{ background: g.soft }} /> : null}
                    </button>
                );
            })}
        </div>
    );
}

export function LiveView({ model, dense = false }: { model: Model; dense?: boolean }) {
    if (model.view === "pubsub") return <PubSubView model={model} dense={dense} />;
    if (model.view === "monitor") return <MonitorView model={model} dense={dense} />;
    return <ConsoleView model={model} dense={dense} />;
}

// Pub/Sub ------------------------------------------------------------------------------------------------------------------

/** The field that adds a channel or a pattern, with the ones the app uses. */
function ListenField({ model }: { model: Model }) {
    const [text, setText] = useState("");
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const ref = useRef<HTMLDivElement>(null);
    const close = useCallback(() => setAnchor(null), []);
    const options = pubsubChannels.filter((channel) => !model.pubsub.subs.some((sub) => sub.text === channel) && channel.includes(text));
    const add = (value: string) => {
        model.pubsub.add(value);
        setText("");
        setAnchor(null);
    };
    return (
        <div ref={ref} className="min-w-[180px] flex-1">
            <Field
                icon={Plus}
                aria-label="Listen to a channel or a pattern"
                placeholder="Listen to a channel or a pattern"
                spellCheck={false}
                autoComplete="off"
                value={text}
                className={`h-7 ${mono}`}
                inputClassName="text-[12.5px]"
                onFocus={() => ref.current && setAnchor(ref.current.getBoundingClientRect())}
                onChange={(event) => {
                    setText(event.target.value);
                    if (ref.current) setAnchor(ref.current.getBoundingClientRect());
                }}
                onKeyDown={(event) => {
                    if (event.key === "Enter") add(text);
                    if (event.key === "Escape") setAnchor(null);
                }}
            />
            {anchor && options.length ? (
                <Menu anchor={anchor} onClose={close} width={Math.max(260, anchor.width)}>
                    <p className="px-2.5 pb-1 pt-1.5 text-[12px]" style={{ color: g.mute }}>
                        The app publishes on these
                    </p>
                    {options.map((channel) => (
                        <button key={channel} type="button" role="menuitem" onClick={() => add(channel)} className="flex h-8 w-full items-center gap-2 rounded-lg px-2.5 text-left hover:bg-white/[0.06]">
                            <span className={`${mono} text-[12.5px]`} style={{ color: g.text }}>
                                {channel}
                            </span>
                            <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                                {/[*?[]/.test(channel) ? "Pattern" : "Channel"}
                            </span>
                        </button>
                    ))}
                </Menu>
            ) : null}
        </div>
    );
}

/** A message's JSON on one line: keys quiet, values clear. */
function MessageLine({ text }: { text: string }) {
    let value: unknown = null;
    try {
        value = JSON.parse(text);
    } catch {
        value = null;
    }
    if (!value || typeof value !== "object" || Array.isArray(value)) return <span style={{ color: g.text }}>{text}</span>;
    const entries = Object.entries(value as Record<string, unknown>);
    return (
        <>
            {entries.map(([key, item], index) => (
                <Fragment key={key}>
                    <span style={{ color: g.mute }}>{key} </span>
                    <span style={{ color: g.text }}>{typeof item === "string" ? item : JSON.stringify(item)}</span>
                    {index < entries.length - 1 ? <span style={{ color: g.faint }}>{"   "}</span> : null}
                </Fragment>
            ))}
        </>
    );
}

export function PubSubView({ model, dense = false }: { model: Model; dense?: boolean }) {
    const { pubsub } = model;
    const list = useStickToBottom<HTMLDivElement>(pubsub.shown.length);
    const [open, setOpen] = useState<number | null>(null);
    const facts = model.facts;
    if (!facts) return null;
    const listening = pubsub.subs.length > 0;
    return (
        <div className="flex h-full min-h-0 flex-col">
            <div className={`flex flex-wrap items-center gap-1.5 ${dense ? "px-3 pb-2 pt-2.5" : "px-4 pb-3 pt-3"}`}>
                {pubsub.subs.map((sub) => (
                    <span key={sub.text} className={`${mono} inline-flex h-7 items-center gap-1.5 rounded-[8px] pl-2.5 pr-1 text-[12.5px]`} style={{ background: "rgba(255,255,255,0.06)", color: g.text }} title={sub.pattern ? `PSUBSCRIBE ${sub.text}` : `SUBSCRIBE ${sub.text}`}>
                        {sub.text}
                        <button type="button" aria-label={`Stop listening to ${sub.text}`} onClick={() => pubsub.remove(sub.text)} className="flex size-5 items-center justify-center rounded-md text-[var(--mute)] hover:bg-white/[0.08] hover:text-[var(--text)]">
                            <X size={12} strokeWidth={stroke} />
                        </button>
                    </span>
                ))}
                <ListenField model={model} />
                {dense ? null : <span className="flex-[2]" />}
            </div>
            <div className={`flex items-center gap-2 text-[12.5px] ${dense ? "px-3 pb-1.5" : "px-4 pb-2"}`} style={{ color: g.mute }}>
                {listening ? (
                    <>
                        <span className={`${pubsub.paused ? "" : "ide-pulse"} size-[6px] shrink-0 rounded-full`} style={{ background: pubsub.paused ? g.faint : g.soft }} aria-hidden />
                        <span className="min-w-0 flex-1 truncate tabular-nums">
                            {pubsub.paused ? `Paused. ${pubsub.waiting} new since` : `${fmt.int(pubsub.total)} ${pubsub.total === 1 ? "message" : "messages"} since ${clock(pubsub.since)}`}
                        </span>
                        <IconButton label={pubsub.paused ? "Resume" : "Pause"} icon={pubsub.paused ? Play : Pause} size={26} onClick={() => pubsub.setPaused(!pubsub.paused)} />
                        <Button size="sm" tone="ghost" onClick={pubsub.clear}>
                            Clear
                        </Button>
                    </>
                ) : (
                    <span className="flex-1">
                        Not listening. Messages show as they arrive, from the moment you listen.
                        {facts.connection.product === "Upstash" ? " Bastion listens over the rediss:// address of Upstash, since its REST address cannot." : ""}
                    </span>
                )}
            </div>
            <div ref={list} data-feed="pubsub" className={`min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin] ${dense ? "px-1.5 pb-2" : "px-2 pb-3"}`} aria-live="off">
                {pubsub.shown.length === 0 ? (
                    <div className="flex h-full items-center justify-center px-6 text-center text-[13px]" style={{ color: g.mute }}>
                        {listening ? "Waiting for the next message." : "Pick a channel the app publishes on, or type a pattern like standings:*."}
                    </div>
                ) : (
                    <ul>
                        {pubsub.shown.map((message) => {
                            const on = open === message.seq;
                            return (
                                <li key={message.seq}>
                                    <button
                                        type="button"
                                        aria-expanded={on}
                                        onClick={() => setOpen(on ? null : message.seq)}
                                        className={`grid w-full items-baseline gap-3 rounded-lg px-2 text-left transition-colors duration-100 ${dense ? "py-[3px]" : "py-1.5"} ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                        style={{ gridTemplateColumns: dense ? "58px 150px minmax(0,1fr)" : "62px minmax(120px,190px) minmax(0,1fr)" }}
                                    >
                                        <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                                            {clock(message.at)}
                                        </span>
                                        <span className={`${mono} truncate text-[12px]`} style={{ color: g.soft }} title={message.via !== message.channel ? `${message.channel}, matched by ${message.via}` : message.channel}>
                                            {message.channel}
                                        </span>
                                        <span className={`${mono} min-w-0 truncate text-[12px]`} style={{ maskImage: fade }}>
                                            <MessageLine text={message.message} />
                                        </span>
                                    </button>
                                    {on ? (
                                        <div className="mb-1.5 ml-[74px] mr-2 mt-0.5">
                                            <pre className={`${mono} overflow-x-auto rounded-[10px] px-3 py-2.5 text-[12px] leading-[19px]`} style={{ background: "rgba(255,255,255,0.035)", color: g.soft }}>
                                                {JSON.stringify(JSON.parse(message.message), null, 2)}
                                            </pre>
                                            <p className="mt-1 text-[12px]" style={{ color: g.mute }}>
                                                On {message.channel}
                                                {message.via !== message.channel ? `, matched by ${message.via}` : ""}, at {clock(message.at, true)}
                                            </p>
                                        </div>
                                    ) : null}
                                </li>
                            );
                        })}
                    </ul>
                )}
            </div>
            {pubsub.paused && pubsub.waiting ? (
                <div className="flex justify-center pb-2">
                    <Button size="sm" onClick={() => pubsub.setPaused(false)}>
                        Show {pubsub.waiting} new
                    </Button>
                </div>
            ) : null}
        </div>
    );
}

// MONITOR -----------------------------------------------------------------------------------------------------------------

/** MONITOR is refused on anything but Local, with the reason and the way to the Local server (12.6). */
export function MonitorRefused({ model }: { model: Model }) {
    const local = connectionOf("redis-local");
    return (
        <div className="flex h-full items-center justify-center px-6 py-8">
            <div className="max-w-[440px]">
                <div className="mb-3 flex size-9 items-center justify-center rounded-[10px]" style={{ background: "rgba(255,255,255,0.06)" }}>
                    <Lock size={16} strokeWidth={stroke} style={{ color: g.soft }} aria-hidden />
                </div>
                <h3 className="text-[14px] font-semibold" style={{ color: g.text }}>
                    MONITOR runs on Local only
                </h3>
                <p className="mt-1.5 text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                    It sends every command of every client to this screen, and slows the server a lot. {connectionOf(model.conn).name} is {connectionOf(model.conn).tag === "production" ? "Production" : "Remote"}, and serves the app, so Bastion does not send it.
                </p>
                <p className="mt-2 text-[13px] leading-[1.6]" style={{ color: g.mute }}>
                    To see the app&apos;s commands live, run it against the Local {local.name} from <span className={mono}>{local.source.file}</span>.
                </p>
                <Button className="mt-4" onClick={() => model.setConn("redis-local")}>
                    Open the Local {local.name}
                </Button>
            </div>
        </div>
    );
}

export function MonitorView({ model, dense = false }: { model: Model; dense?: boolean }) {
    const { monitor } = model;
    const list = useStickToBottom<HTMLDivElement>(monitor.shown.length + (monitor.shown[monitor.shown.length - 1]?.seq ?? 0));
    if (model.conn !== "redis-local") return <MonitorRefused model={model} />;
    if (!monitor.running)
        return (
            <div className="flex h-full items-center justify-center px-6 py-8">
                <div className="max-w-[420px]">
                    <h3 className="text-[14px] font-semibold" style={{ color: g.text }}>
                        Every command, as the server gets it
                    </h3>
                    <p className="mt-1.5 text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                        MONITOR shows each command of each client, live. It slows the server, so it runs only once you start it, until you stop it.
                    </p>
                    <Button className="mt-4" tone="primary" icon={Play} onClick={monitor.start}>
                        Start MONITOR
                    </Button>
                </div>
            </div>
        );
    return (
        <div className="flex h-full min-h-0 flex-col">
            <div className={`flex items-center gap-2 ${dense ? "px-3 pb-2 pt-2.5" : "px-4 pb-2.5 pt-3"}`}>
                <Field aria-label="Show only the commands that contain" placeholder="Show only lines with" spellCheck={false} autoComplete="off" value={monitor.filter} onChange={(event) => monitor.setFilter(event.target.value)} className={`h-7 max-w-[260px] flex-1 ${mono}`} inputClassName="text-[12.5px]" />
                <span className="ml-1 min-w-0 flex-1 truncate text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    {monitor.paused ? `Paused. ${monitor.waiting} new since` : `${monitor.perSecond} commands a second`}
                </span>
                <IconButton label={monitor.paused ? "Resume" : "Pause"} icon={monitor.paused ? Play : Pause} size={26} onClick={() => monitor.setPaused(!monitor.paused)} />
                <Button size="sm" tone="ghost" onClick={monitor.clear}>
                    Clear
                </Button>
                <Button size="sm" icon={Square} onClick={monitor.stop}>
                    Stop
                </Button>
            </div>
            <div ref={list} data-feed="monitor" className={`${mono} min-h-0 flex-1 overflow-y-auto pb-3 text-[12px] [scrollbar-width:thin] ${dense ? "px-3 leading-[19px]" : "px-4 leading-[21px]"}`}>
                {monitor.shown.map((line) => (
                    <div key={line.seq} className="grid gap-3 whitespace-nowrap" style={{ gridTemplateColumns: dense ? "84px minmax(0,1fr)" : "92px 136px minmax(0,1fr)" }}>
                        <span className="tabular-nums" style={{ color: g.faint }}>
                            {clock(line.at, true)}
                        </span>
                        {dense ? null : (
                            <span className="truncate" style={{ color: g.mute }}>
                                {line.addr}
                            </span>
                        )}
                        <span className="min-w-0 truncate" style={{ maskImage: fade }}>
                            <span className="font-medium" style={{ color: g.text }}>
                                {line.command}
                            </span>
                            <span style={{ color: g.soft }}> {line.args.join(" ")}</span>
                        </span>
                    </div>
                ))}
            </div>
        </div>
    );
}

// Local is not running ------------------------------------------------------------------------------------------------------

/** The Local server of compose.yaml is stopped: the way to start it. */
export function LocalOff({ model }: { model: Model }) {
    const local = connectionOf("redis-local");
    const command = local.state.kind === "not-running" ? local.state.command : "docker compose up -d redis";
    return (
        <div className="flex h-full items-center justify-center px-6 py-10">
            <div className="w-full max-w-[460px]">
                <h3 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                    {local.name} is not running
                </h3>
                <p className="mt-1.5 text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                    {local.product}, from <span className={mono}>{local.source.file}</span>. Start it, and its server facts, MONITOR and the console open here.
                </p>
                <p className={`${mono} mt-4 rounded-[10px] px-3.5 py-2.5 text-[12.5px]`} style={{ background: "rgba(255,255,255,0.035)", color: g.soft }}>
                    {command}
                </p>
                <div className="mt-4 flex items-center gap-3">
                    {model.local === "starting" ? (
                        <span className="flex h-8 items-center gap-2.5 text-[13px]" style={{ color: g.soft }}>
                            <Working label="Starting" />
                            Starting {local.name}…
                        </span>
                    ) : (
                        <Button tone="primary" icon={Play} onClick={model.startLocal}>
                            Start
                        </Button>
                    )}
                    <Button tone="ghost" onClick={() => model.setConn("redis-upstash")}>
                        Back to {connectionOf("redis-upstash").name}
                    </Button>
                </div>
            </div>
        </div>
    );
}

// The console -----------------------------------------------------------------------------------------------------------------

/** The help of a command, from COMMAND DOCS: its arguments with the one at the caret lit, what it does, its cost. */
export function CommandHelp({ doc, at, readOnly, className = "" }: { doc: CommandDoc; at: number; readOnly: boolean; className?: string }) {
    const parts = argParts(doc.args);
    return (
        <div className={className}>
            <p className={`${mono} text-[12.5px] leading-[20px]`}>
                <span className="font-medium" style={{ color: g.text }}>
                    {doc.name}
                </span>
                {parts.map((part, index) => (
                    <span key={index} style={{ color: index === at ? g.text : g.mute, fontWeight: index === at ? 600 : 400, textDecoration: index === at ? "underline" : undefined, textDecorationColor: "rgba(237,236,234,0.35)", textUnderlineOffset: 4 }}>
                        {" "}
                        {part}
                    </span>
                ))}
            </p>
            <p className="mt-0.5 text-[12.5px] leading-[1.5]" style={{ color: g.soft }}>
                {doc.summary}
                <span style={{ color: g.mute }}>
                    {" "}
                    {groupWord[doc.group] ?? doc.group}, since {doc.since}
                    {doc.complexity ? `, ${doc.complexity}` : ""}
                </span>
            </p>
            {doc.write && readOnly ? (
                <p className="mt-1 flex items-center gap-1.5 text-[12px]" style={{ color: g.apricot }}>
                    <Lock size={12} strokeWidth={stroke} aria-hidden />
                    It writes: refused on this read-only connection
                </p>
            ) : doc.asks ? (
                <p className="mt-1 text-[12px]" style={{ color: g.apricot }}>
                    Bastion asks before it sends this one
                </p>
            ) : null}
        </div>
    );
}

/** An answer, as a tree: hashes as field and value, lists numbered, JSON that folds. */
export function AnswerTree({ node, depth = 0 }: { node: Node; depth?: number }) {
    const [all, setAll] = useState(false);
    if (node.kind === "nil")
        return (
            <span className="italic" style={{ color: g.faint }}>
                nil
            </span>
        );
    if (node.kind === "int")
        return (
            <span>
                <span className="tabular-nums" style={{ color: g.text }}>
                    {fmt.int(node.value)}
                </span>
                {node.note ? <span className="font-system text-[12px]" style={{ color: g.mute }}>{`  ${node.note}`}</span> : null}
            </span>
        );
    if (node.kind === "status") return <span style={{ color: g.text }}>{node.text}</span>;
    if (node.kind === "text")
        return (
            <span>
                <span className="whitespace-pre-wrap break-all" style={{ color: g.text }}>
                    {node.text || '""'}
                </span>
                {node.note ? <span className="block font-system text-[12px]" style={{ color: g.mute }}>{node.note}</span> : null}
            </span>
        );
    if (node.kind === "error")
        return (
            <span>
                <span style={{ color: g.red }}>{node.text}</span>
                {node.hint ? <span className="block font-system text-[12.5px]" style={{ color: g.soft }}>{node.hint}</span> : null}
            </span>
        );
    if (node.kind === "json") return <JsonTree value={node.value} depth={depth} />;
    const limit = all ? Infinity : 40;
    if (node.kind === "pairs")
        return (
            <div>
                {node.pairs.length === 0 ? (
                    <span className="font-system text-[12.5px]" style={{ color: g.mute }}>
                        Empty
                    </span>
                ) : (
                    <Fold depth={depth} items={node.pairs.slice(0, limit).map(([label, value]) => ({ label, value }))} />
                )}
                {node.pairs.length > limit ? <MoreButton count={node.pairs.length} onClick={() => setAll(true)} /> : null}
                {node.note ? <p className="font-system text-[12px]" style={{ color: g.mute }}>{node.note}</p> : null}
            </div>
        );
    return (
        <div>
            {node.items.length === 0 ? (
                <span className="font-system text-[12.5px]" style={{ color: g.mute }}>
                    {node.note ?? "Empty list"}
                </span>
            ) : (
                <Fold depth={depth} numbered items={node.items.slice(0, limit).map((value, index) => ({ label: String(index + 1), value }))} />
            )}
            {node.items.length > limit ? <MoreButton count={node.items.length} onClick={() => setAll(true)} /> : null}
            {node.items.length && node.note ? <p className="font-system text-[12px]" style={{ color: g.mute }}>{node.note}</p> : null}
        </div>
    );
}

function MoreButton({ count, onClick }: { count: number; onClick: () => void }) {
    return (
        <button type="button" onClick={onClick} className="mt-0.5 rounded-md px-1 font-system text-[12.5px] hover:bg-[var(--tint)]" style={{ color: g.soft }}>
            Show all {fmt.int(count)}
        </button>
    );
}

const nested = (node: Node) => node.kind === "pairs" || node.kind === "list" || (node.kind === "json" && typeof node.value === "object" && node.value !== null);

function Fold({ items, depth, numbered = false }: { items: { label: string; value: Node }[]; depth: number; numbered?: boolean }) {
    return (
        <div className="grid gap-x-4" style={{ gridTemplateColumns: numbered ? "auto minmax(0,1fr)" : "minmax(80px,max-content) minmax(0,1fr)" }}>
            {items.map((item, index) => (
                <FoldRow key={index} label={item.label} value={item.value} depth={depth} numbered={numbered} />
            ))}
        </div>
    );
}

function FoldRow({ label, value, depth, numbered }: { label: string; value: Node; depth: number; numbered: boolean }) {
    const deep = nested(value);
    const [open, setOpen] = useState(depth < 2);
    return (
        <>
            <span className={`${numbered ? "text-right tabular-nums" : ""} py-[1px]`} style={{ color: numbered ? g.faint : g.mute }}>
                {deep ? (
                    <button type="button" aria-expanded={open} onClick={() => setOpen(!open)} className="-ml-4 inline-flex items-center gap-0.5 rounded hover:text-[var(--text)]">
                        <ChevronRight size={12} strokeWidth={2} className="transition-transform duration-150" style={{ transform: open ? "rotate(90deg)" : undefined }} aria-hidden />
                        {label}
                    </button>
                ) : (
                    label
                )}
            </span>
            <span className="min-w-0 py-[1px]">{deep && !open ? <span style={{ color: g.faint }}>{summaryOf(value)}</span> : <AnswerTree node={value} depth={depth + 1} />}</span>
        </>
    );
}

function summaryOf(node: Node): string {
    if (node.kind === "pairs") return `${node.pairs.length} fields`;
    if (node.kind === "list") return `${node.items.length} items`;
    if (node.kind === "json") return Array.isArray(node.value) ? `[${node.value.length}]` : "{…}";
    return "";
}

/** JSON that folds: objects as key and value, arrays numbered. */
export function JsonTree({ value, depth = 0 }: { value: unknown; depth?: number }) {
    if (value === null) return <span style={{ color: g.faint }}>null</span>;
    if (Array.isArray(value)) return <Fold depth={depth} numbered items={value.map((item, index) => ({ label: String(index), value: { kind: "json", value: item } as Node }))} />;
    if (typeof value === "object") return <Fold depth={depth} items={Object.entries(value as Record<string, unknown>).map(([key, item]) => ({ label: key, value: { kind: "json", value: item } as Node }))} />;
    if (typeof value === "string") return <span style={{ color: g.text }}>&quot;{value}&quot;</span>;
    return <span style={{ color: typeof value === "number" ? g.text : g.soft }}>{String(value)}</span>;
}

/** One line of the console's log: the command as typed, then its answer. */
function EntryView({ entry, dense, model }: { entry: ConsoleEntry; dense: boolean; model: Model }) {
    const { outcome } = entry;
    return (
        <div className={`group ${dense ? "py-1.5" : "py-2.5"}`}>
            <div className="flex items-baseline gap-2">
                <span className={`${mono} shrink-0 text-[12px]`} style={{ color: g.faint }}>
                    ❯
                </span>
                <button type="button" title="Put it back in the console" onClick={() => model.console.setInput(entry.line)} className={`${mono} min-w-0 flex-1 truncate rounded text-left text-[12.5px] hover:underline hover:decoration-[rgba(237,236,234,0.3)] hover:underline-offset-4`} style={{ color: g.text }}>
                    {entry.line}
                </button>
                <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {clock(entry.at)}
                    {outcome.kind === "answer" ? `, ${outcome.ms} ms` : ""}
                </span>
            </div>
            <div className={`${mono} mt-1 pl-[18px] text-[12.5px] leading-[20px]`}>
                {outcome.kind === "answer" ? (
                    <AnswerTree node={outcome.node} />
                ) : outcome.kind === "refused" ? (
                    <p className="flex items-start gap-2 font-system text-[13px] leading-[1.55]" style={{ color: g.soft }}>
                        <Lock size={13} strokeWidth={stroke} className="mt-[3px] shrink-0" style={{ color: g.apricot }} aria-hidden />
                        <span>
                            <span style={{ color: g.apricot }}>Not sent. </span>
                            {outcome.reason}
                        </span>
                    </p>
                ) : outcome.kind === "open" ? (
                    <p className="font-system text-[13px]" style={{ color: g.soft }}>
                        {outcome.note}.{" "}
                        <button type="button" onClick={() => model.setView(outcome.view)} className="underline decoration-[rgba(237,236,234,0.3)] underline-offset-4 hover:text-[var(--text)]">
                            Show {liveNames[outcome.view]}
                        </button>
                    </p>
                ) : null}
            </div>
        </div>
    );
}

/** The console: one line, like redis-cli, with completion and the help of each command as you type (12.6). */
export function ConsoleView({ model, dense = false, helpPlace = "above" }: { model: Model; dense?: boolean; helpPlace?: "above" | "side" }) {
    const consoleState = model.console;
    const facts = model.facts;
    const log = useStickToBottom<HTMLDivElement>(consoleState.entries.length);
    const input = useRef<HTMLInputElement>(null);
    const [index, setIndex] = useState(0);
    const [closed, setClosed] = useState(model.shot === "console");
    const [back, setBack] = useState(-1);
    const reduced = useReducedMotion();
    const line = consoleState.input;
    const { list, open } = words(line);
    const { doc, nameWords } = commandOf(list);
    const at = doc ? argAt(doc, list, open, nameWords) : -2;
    const ghost = doc && line.endsWith(" ") ? ghostOf(doc, list, open, nameWords) : "";

    const items = useMemo<CompletionItem[]>(() => {
        if (!facts) return [];
        const { typed, items: found } = suggestionsAt(line, consoleState.history, facts.prefixes);
        const usedCommands = new Map<string, number>();
        consoleState.history.forEach((entry, order) => {
            const name = commandOf(words(entry).list).doc?.name;
            if (name && !usedCommands.has(name)) usedCommands.set(name, order);
        });
        const made: (CompletionItem & { weight: number })[] = found.map((item) => {
            if (item.kind === "command") {
                const order = usedCommands.get(item.doc.name);
                return {
                    id: `c-${item.doc.name}`,
                    kind: "command",
                    label: item.doc.name,
                    insert: item.doc.name,
                    fact: groupWord[item.doc.group] ?? item.doc.group,
                    why: order !== undefined ? "You ran it in this console before" : undefined,
                    detail: <CommandHelp doc={item.doc} at={-1} readOnly={facts.readOnly} />,
                    weight: order !== undefined ? 3 - Math.min(2, order * 0.5) : 0,
                };
            }
            if (item.kind === "key")
                return {
                    id: `k-${item.key.name}`,
                    kind: "key",
                    label: item.key.name,
                    insert: item.key.name,
                    fact: `${typeWord[item.key.type]}, ${fmt.bytes(item.key.bytes)}`,
                    why: item.used ? "In your history" : item.key.ttl !== null ? `Expires in ${fmt.lifetime(item.key.ttl)}` : "No lifetime",
                    weight: item.used ? 2 : 0,
                };
            if (item.kind === "keyword") return { id: `w-${item.word}`, kind: "keyword", label: item.word, insert: item.word, fact: "Option", weight: 0 };
            if (item.kind === "field") return { id: `f-${item.field}`, kind: "field", label: item.field, insert: item.field, fact: item.value.length > 22 ? `${item.value.slice(0, 21)}…` : item.value, weight: 0 };
            return { id: `v-${item.value}`, kind: "value", label: item.value, insert: item.value, fact: item.note, weight: 0 };
        });
        return rankItems(made, typed, (item) => item.weight).slice(0, 40);
    }, [facts, line, consoleState.history]);

    const typedWord = open ? (list[list.length - 1] ?? "") : "";
    const exact = items.length === 1 && items[0].label.toUpperCase() === typedWord.toUpperCase() && typedWord.length > 0;
    const menuOpen = !closed && items.length > 0 && !exact && (typedWord.length > 0 || (list.length > 0 && line.endsWith(" ") && items[0].kind !== "keyword"));
    const current = Math.min(index, Math.max(0, items.length - 1));

    const pick = (item: CompletionItem) => {
        const head = open ? line.slice(0, line.length - typedWord.length) : line;
        consoleState.setInput(`${head}${item.insert} `);
        setIndex(0);
        input.current?.focus();
    };

    if (!facts) return null;
    return (
        <div className="flex h-full min-h-0 flex-col">
            <div ref={log} className={`min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin] ${dense ? "px-3 pt-1.5" : "px-4 pt-2"}`}>
                {consoleState.entries.length === 0 ? (
                    <div className="flex h-full flex-col justify-end pb-3">
                        <p className="text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                            Type a command. Its help comes from {facts.product} itself as you type.
                        </p>
                        {consoleState.history.length ? (
                            <>
                                <p className="mt-3 text-[12.5px]" style={{ color: g.mute }}>
                                    Recent on {facts.connection.name}
                                </p>
                                <ul className="-mx-2 mt-1">
                                    {consoleState.history.slice(0, 5).map((entry) => (
                                        <li key={entry}>
                                            <button type="button" onClick={() => consoleState.setInput(entry)} className={`${mono} flex h-7 w-full items-center rounded-lg px-2 text-left text-[12.5px] hover:bg-[var(--tint)]`} style={{ color: g.soft }}>
                                                <span className="truncate">{entry}</span>
                                            </button>
                                        </li>
                                    ))}
                                </ul>
                            </>
                        ) : null}
                    </div>
                ) : (
                    consoleState.entries.map((entry) => <EntryView key={entry.id} entry={entry} dense={dense} model={model} />)
                )}
            </div>
            <div className={`relative shrink-0 ${dense ? "px-2 pb-2" : "px-3 pb-3"}`}>
                <AnimatePresence>
                    {doc && helpPlace === "above" ? (
                        <motion.div key="help" initial={reduced ? false : { opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} exit={reduced ? undefined : { opacity: 0 }} transition={{ duration: 0.14, ease }} className="px-2 pb-2 pt-1">
                            <CommandHelp doc={doc} at={at} readOnly={facts.readOnly} />
                        </motion.div>
                    ) : null}
                </AnimatePresence>
                <div className="relative flex h-10 items-center gap-2.5 rounded-[10px] px-3 shadow-[inset_0_0_0_1px_rgba(255,255,255,0.06)] transition-shadow duration-150 focus-within:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.2)]" style={{ background: "rgba(255,255,255,0.05)" }}>
                    <span className={`${mono} shrink-0 text-[12px]`} style={{ color: g.mute }}>
                        db0
                    </span>
                    <span className={`${mono} shrink-0 text-[12.5px]`} style={{ color: g.faint }} aria-hidden>
                        ❯
                    </span>
                    <div className="relative min-w-0 flex-1">
                        <input
                            ref={input}
                            aria-label={`Command for ${facts.connection.name}`}
                            aria-autocomplete="list"
                            aria-expanded={menuOpen}
                            spellCheck={false}
                            autoComplete="off"
                            value={line}
                            placeholder={consoleState.entries.length ? "" : "HGETALL session:8f2c1a7e09b44d1c"}
                            onChange={(event) => {
                                consoleState.setInput(event.target.value);
                                setClosed(false);
                                setIndex(0);
                                setBack(-1);
                            }}
                            onKeyDown={(event) => {
                                const handled = completionKeys(event, {
                                    open: menuOpen,
                                    count: items.length,
                                    index: current,
                                    setIndex,
                                    pick: () => items[current] && pick(items[current]),
                                    close: () => setClosed(true),
                                    openMenu: () => setClosed(false),
                                });
                                if (handled) return;
                                if (event.key === "Enter") {
                                    event.preventDefault();
                                    consoleState.run(line);
                                    consoleState.setInput("");
                                    setBack(-1);
                                    setClosed(false);
                                }
                                if (event.key === "ArrowUp" || event.key === "ArrowDown") {
                                    event.preventDefault();
                                    const next = Math.max(-1, Math.min(consoleState.history.length - 1, back + (event.key === "ArrowUp" ? 1 : -1)));
                                    setBack(next);
                                    consoleState.setInput(next >= 0 ? consoleState.history[next] : "");
                                    setClosed(true);
                                }
                                if (event.key === "Tab" && ghost) event.preventDefault();
                            }}
                            className={`${mono} w-full bg-transparent text-[13px] outline-none placeholder:text-[var(--faint)]`}
                            style={{ color: g.text }}
                        />
                        {ghost ? (
                            <span aria-hidden className={`${mono} pointer-events-none absolute inset-y-0 left-0 flex items-center overflow-hidden whitespace-pre text-[13px]`}>
                                <span className="invisible">{line}</span>
                                <span style={{ color: g.faint }}>{ghost}</span>
                            </span>
                        ) : null}
                    </div>
                    {consoleState.entries.length ? (
                        <IconButton label="Clear the console" icon={X} size={24} onClick={consoleState.clear} />
                    ) : null}
                </div>
                {menuOpen ? <CompletionMenu items={items} index={current} typed={typedWord} onPick={pick} onHover={setIndex} style={{ position: "absolute", left: dense ? 8 : 12, bottom: "100%", marginBottom: 4 }} /> : null}
            </div>
            <AskSheet model={model} />
        </div>
    );
}

/** The ask before KEYS, FLUSHDB and FLUSHALL (12.6): a sheet that says what happens, and asks for the name when it empties a database. */
export function AskSheet({ model }: { model: Model }) {
    const ask = model.console.ask;
    const [typed, setTyped] = useState("");
    useEffect(() => setTyped(""), [ask]);
    if (!ask) return null;
    const ready = !ask.typeName || typed === ask.typeName;
    return (
        <Sheet
            title={ask.title}
            detail={ask.detail}
            danger={Boolean(ask.typeName)}
            width={480}
            onClose={() => model.console.answer("cancel")}
            actions={
                <>
                    <Button tone="ghost" onClick={() => model.console.answer("cancel")}>
                        Cancel
                    </Button>
                    {ask.alternative ? (
                        <>
                            <Button tone={ask.typeName ? "danger" : "quiet"} disabled={!ready} onClick={() => model.console.answer("confirm")}>
                                {ask.confirm}
                            </Button>
                            <Button tone="primary" onClick={() => model.console.answer("alternative")}>
                                Run SCAN instead
                            </Button>
                        </>
                    ) : (
                        <Button tone="danger" disabled={!ready} onClick={() => model.console.answer("confirm")}>
                            {ask.confirm}
                        </Button>
                    )}
                </>
            }
        >
            <p className={`${mono} mb-3 rounded-[10px] px-3.5 py-2.5 text-[12.5px]`} style={{ background: "rgba(255,255,255,0.035)", color: g.text }}>
                {ask.command}
            </p>
            {ask.typeName ? (
                <Field icon={null} autoFocus spellCheck={false} autoComplete="off" aria-label={`Type ${ask.typeName} to confirm`} placeholder={ask.typeName} value={typed} onChange={(event) => setTyped(event.target.value)} className={`mb-2 ${mono}`} />
            ) : null}
        </Sheet>
    );
}

// Copy, for the facts that people paste --------------------------------------------------------------------------------------

export function CopyAddress({ model }: { model: Model }) {
    const connection = connectionOf(model.conn);
    return (
        <IconButton
            label="Copy the address"
            icon={Copy}
            size={26}
            onClick={() => {
                void navigator.clipboard?.writeText(connection.address);
                say("Address copied, with the password left out");
            }}
        />
    );
}
