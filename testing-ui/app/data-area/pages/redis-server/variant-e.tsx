"use client";

// E. Memory map: the memory limit drawn as one box. What is used fills it from the left, the free part is hatched, and
// "Find big keys" splits the used part into its prefixes as the walk reads them. The rest of the server sits around it.

import { useEffect, useMemo, useState } from "react";
import { Button, Section, Source, fmt, g, mono } from "../../kit";
import { connectionOf, prefixHue, type Prefix } from "./logic";
import type { LiveView as LiveViewId, Model } from "./model";
import { useSize, BiggestKeys, ClientList, ConnectionSwitch, DatabaseList, HitBar, HitWords, LiveView, LocalOff, MemoryWords, PolicyWords, ReadOnlyMark, SlowLog, WalkHead, clientWords, hitDetail, liveNames, serverWords } from "./parts";

type Rect = { key: string; index: number; x: number; y: number; w: number; h: number };

/** The squarified treemap: rows of tiles along the shorter side, so each tile stays close to a square. */
function squarify(items: { key: string; index: number; value: number }[], box: { x: number; y: number; w: number; h: number }): Rect[] {
    const total = items.reduce((sum, item) => sum + item.value, 0);
    if (!total || box.w <= 1 || box.h <= 1) return [];
    const scale = (box.w * box.h) / total;
    const queue = items.filter((item) => item.value > 0).map((item) => ({ ...item, area: item.value * scale }));
    const rects: Rect[] = [];
    let { x, y, w, h } = box;
    let row: typeof queue = [];
    const worst = (list: typeof queue, side: number) => {
        const sum = list.reduce((acc, item) => acc + item.area, 0);
        const max = Math.max(...list.map((item) => item.area));
        const min = Math.min(...list.map((item) => item.area));
        return Math.max((side * side * max) / (sum * sum), (sum * sum) / (side * side * min));
    };
    const place = () => {
        const sum = row.reduce((acc, item) => acc + item.area, 0);
        if (w >= h) {
            const width = sum / h;
            let top = y;
            for (const item of row) {
                const height = item.area / width;
                rects.push({ key: item.key, index: item.index, x, y: top, w: width, h: height });
                top += height;
            }
            x += width;
            w -= width;
        } else {
            const height = sum / w;
            let left = x;
            for (const item of row) {
                const width = item.area / height;
                rects.push({ key: item.key, index: item.index, x: left, y, w: width, h: height });
                left += width;
            }
            y += height;
            h -= height;
        }
        row = [];
    };
    let at = 0;
    while (at < queue.length) {
        const side = Math.min(w, h);
        const next = queue[at];
        if (!row.length || worst([...row, next], side) <= worst(row, side)) {
            row.push(next);
            at++;
        } else place();
    }
    if (row.length) place();
    return rects;
}

const hatch = "repeating-linear-gradient(135deg, rgba(255,255,255,0.05) 0 1px, transparent 1px 7px)";

/** The box of the memory: used (walked, then not walked yet) and free, up to the limit. */
function MemoryMap({ model, picked, onPick }: { model: Model; picked: string | null; onPick: (prefix: string | null) => void }) {
    const facts = model.facts;
    const [ref, size] = useSize<HTMLDivElement>();
    const walk = model.walk;
    const share = walk.total ? walk.read / walk.total : 0;
    const max = facts?.memory.max || 0;
    const used = facts?.memory.used ?? 0;
    // With no limit, the box is the memory used, and its right edge stays open.
    const usedShare = max ? used / max : 1;
    const gap = 3;
    const walkedW = Math.max(0, size.w * usedShare * share);
    const unreadW = Math.max(0, size.w * usedShare * (1 - share));
    const freeW = Math.max(0, size.w - walkedW - unreadW);
    const prefixes: Prefix[] = facts?.prefixes ?? [];
    const rects = useMemo(() => squarify(prefixes.map((item, index) => ({ key: item.prefix, index, value: item.bytes })), { x: 0, y: 0, w: walkedW, h: size.h }), [prefixes, walkedW, size.h]);
    if (!facts) return null;
    return (
        <div ref={ref} className="relative h-full w-full overflow-hidden rounded-[10px]" role="img" aria-label={`Memory: ${fmt.bytes(used)} used${max ? ` of ${fmt.bytes(max)}` : ""}. ${walk.status === "idle" ? "Not walked yet." : `Walked ${Math.round(share * 100)} percent.`}`}>
            {rects.filter((rect) => rect.w > gap + 2 && rect.h > gap + 2).map((rect) => {
                const item = prefixes[rect.index];
                const on = picked === item.prefix;
                const big = rect.w > 84 && rect.h > 44;
                const color = rect.index < 8 ? prefixHue(rect.index) : g.faint;
                const bytes = item.bytes * share;
                return (
                    <button
                        key={rect.key}
                        type="button"
                        aria-pressed={on}
                        aria-label={`${item.prefix}: ${fmt.bytes(bytes)}, ${((bytes / used) * 100).toFixed(1)} percent of the memory`}
                        title={`${item.prefix}  ${fmt.bytes(bytes)}, ${fmt.int(item.keys * share)} keys, ${((bytes / used) * 100).toFixed(1)} percent`}
                        onClick={() => onPick(on ? null : item.prefix)}
                        className="absolute overflow-hidden rounded-[6px] text-left transition-[filter,opacity] duration-150 hover:brightness-110"
                        style={{
                            left: rect.x,
                            top: rect.y,
                            width: Math.max(0, rect.w - gap),
                            height: Math.max(0, rect.h - gap),
                            background: color,
                            opacity: picked && !on ? 0.4 : 1,
                            boxShadow: on ? `0 0 0 2px ${g.text}` : undefined,
                        }}
                    >
                        {big ? (
                            <span className="absolute left-2.5 top-2 right-2 block" style={{ color: g.ink }}>
                                <span className={`${mono} block truncate text-[12.5px] font-semibold`}>{item.prefix}</span>
                                <span className="block truncate text-[12px] tabular-nums" style={{ color: "rgba(26,26,25,0.78)" }}>
                                    {fmt.bytes(bytes)}, {((bytes / used) * 100).toFixed(0)} percent
                                </span>
                            </span>
                        ) : rect.w > 40 && rect.h > 22 ? (
                            <span className={`${mono} absolute left-1.5 top-1 right-1 block truncate text-[11px] font-semibold`} style={{ color: g.ink }}>
                                {item.prefix}
                            </span>
                        ) : null}
                    </button>
                );
            })}
            {unreadW > 1 ? (
                <div className="absolute top-0 flex h-full flex-col justify-between overflow-hidden rounded-[6px] p-3" style={{ left: walkedW, width: Math.max(0, unreadW - gap), background: "rgba(255,255,255,0.09)" }}>
                    {unreadW > 150 ? (
                        <>
                            <span>
                                <span className="block text-[13px] font-semibold tabular-nums" style={{ color: g.text }}>
                                    {fmt.bytes(used * (1 - share))} {walk.status === "idle" ? "used" : "not read yet"}
                                </span>
                                <span className="block text-[12.5px]" style={{ color: g.soft }}>
                                    {walk.status === "idle" ? "Find big keys splits it by prefix as it reads the keys" : walk.status === "stopped" ? "The walk stopped here" : "The walk reads it now"}
                                </span>
                            </span>
                            {walk.status === "idle" ? (
                                <Button tone="primary" size="sm" className="self-start" onClick={walk.start}>
                                    Find big keys
                                </Button>
                            ) : null}
                        </>
                    ) : null}
                </div>
            ) : null}
            {freeW > 1 ? (
                <div className="absolute top-0 flex h-full flex-col justify-end overflow-hidden rounded-[6px] p-3" style={{ left: walkedW + unreadW, width: freeW, background: hatch, boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.08)" }}>
                    {freeW > 64 ? (
                        <span className="text-[12.5px] leading-[1.4]">
                            <span className="block font-semibold tabular-nums" style={{ color: g.text }}>
                                {fmt.bytes(max - used)}
                            </span>
                            <span className="block" style={{ color: g.mute }}>
                                free
                            </span>
                        </span>
                    ) : null}
                </div>
            ) : null}
            {max ? <span aria-hidden className="absolute right-0 top-0 h-full w-[2px] rounded-full" style={{ background: g.soft }} /> : null}
        </div>
    );
}

type Lower = "keys" | LiveViewId;

function firstLower(model: Model): Lower {
    if (model.shot?.startsWith("bigkeys")) return "keys";
    if (model.shot?.startsWith("monitor")) return "monitor";
    if (model.shot?.startsWith("console") || model.shot === "local-console") return "console";
    return "pubsub";
}

export function VariantE({ model }: { model: Model }) {
    const facts = model.facts;
    const connection = connectionOf(model.conn);
    const [lower, setLower] = useState<Lower>(() => firstLower(model));
    const [picked, setPicked] = useState<string | null>(null);
    const [slowPicked, setSlowPicked] = useState<number | null>(model.shot === "slowlog" ? (facts?.slowlog[0]?.id ?? null) : null);
    // A command of the console can open Pub/Sub or MONITOR: the lower panel follows.
    useEffect(() => {
        setLower((current) => (current === "keys" ? current : model.view));
    }, [model.view]);
    const show = (next: Lower) => {
        setLower(next);
        if (next !== "keys") model.setView(next);
    };
    const tabs: Lower[] = ["keys", "pubsub", "monitor", "console"];

    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="shrink-0 px-6 pb-2 pt-4">
                <div className="flex items-center gap-3">
                    <ConnectionSwitch model={model} />
                    <Source connection={connection} />
                    <span className="ml-auto">{facts ? <ReadOnlyMark facts={facts} /> : null}</span>
                </div>
                {facts ? (
                    <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                        {serverWords(facts)}
                    </p>
                ) : null}
            </header>
            {!facts ? (
                <LocalOff model={model} />
            ) : (
                <div className="@container min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    <div className="grid h-full min-h-0 gap-x-6 gap-y-6 px-6 pb-5 pt-2 [grid-template-columns:minmax(0,1fr)_320px] @max-[1060px]:h-auto @max-[1060px]:[grid-template-columns:minmax(0,1fr)]">
                        <div className="flex min-h-0 min-w-0 flex-col gap-4">
                            <section className="shrink-0">
                                <div className="mb-3 flex items-baseline gap-3">
                                    <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                                        Memory
                                    </h3>
                                    <MemoryWords facts={facts} className="text-[13.5px]" />
                                    {facts.memory.max ? (
                                        <span className="text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                            Peak {fmt.bytes(facts.memory.peak)}
                                        </span>
                                    ) : null}
                                    {picked ? (
                                        <Button size="sm" tone="ghost" className="ml-auto" onClick={() => setPicked(null)}>
                                            Show every prefix
                                        </Button>
                                    ) : null}
                                </div>
                                <div className="h-[clamp(180px,30vh,300px)]">
                                    <MemoryMap
                                        model={model}
                                        picked={picked}
                                        onPick={(prefix) => {
                                            setPicked(prefix);
                                            if (prefix) setLower("keys");
                                        }}
                                    />
                                </div>
                                <PolicyWords facts={facts} className="mt-3" />
                            </section>

                            <section className="flex min-h-[320px] flex-1 flex-col rounded-[12px]" style={{ background: "rgba(255,255,255,0.028)" }}>
                                <div role="tablist" aria-label="Keys and live" className="flex h-11 shrink-0 items-center gap-1 px-2">
                                    {tabs.map((tab) => {
                                        const on = lower === tab;
                                        const live = (tab === "pubsub" && model.pubsub.subs.length > 0) || (tab === "monitor" && model.monitor.running);
                                        return (
                                            <button key={tab} type="button" role="tab" aria-selected={on} onClick={() => show(tab)} className={`flex h-7 items-center gap-2 rounded-[8px] px-2.5 text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)] text-[var(--text)]" : "text-[var(--soft)] hover:bg-[var(--tint)] hover:text-[var(--text)]"}`}>
                                                {tab === "keys" ? (picked ? `Biggest keys of ${picked}` : "Biggest keys") : liveNames[tab]}
                                                {live ? <span aria-label="Running" className="ide-pulse size-[6px] rounded-full" style={{ background: g.soft }} /> : null}
                                            </button>
                                        );
                                    })}
                                </div>
                                <div className="min-h-0 flex-1">
                                    {lower === "keys" ? (
                                        <div className="flex h-full min-h-0 flex-col px-4 pb-3">
                                            {model.walk.status === "idle" ? (
                                                <div className="pt-1">
                                                    <WalkHead model={model} />
                                                </div>
                                            ) : (
                                                <>
                                                    <WalkHead model={model} compact />
                                                    <div className="mt-2 min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                                                        <BiggestKeys model={model} prefix={picked} under="#252524" />
                                                        {picked && !model.walk.top.some((key) => key.name.startsWith(picked)) ? (
                                                            <p className="py-3 text-[13px]" style={{ color: g.mute }}>
                                                                No key of {picked} is among the 50 biggest.
                                                            </p>
                                                        ) : null}
                                                    </div>
                                                </>
                                            )}
                                        </div>
                                    ) : (
                                        <LiveView model={model} />
                                    )}
                                </div>
                            </section>
                        </div>

                        <aside className="min-h-0 space-y-8 overflow-y-auto pr-1 pt-1 [scrollbar-width:thin] @max-[1060px]:overflow-visible">
                            <Section title="Reads" aside={`${fmt.int(facts.opsPerSecond)} a second`}>
                                <HitWords facts={facts} className="text-[13.5px]" />
                                <div className="my-2.5">
                                    <HitBar facts={facts} />
                                </div>
                                <p className="text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                                    {hitDetail(facts)}
                                </p>
                            </Section>
                            <Section title="Clients">
                                <p className="mb-2 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                                    {clientWords(facts)}
                                </p>
                                <ClientList facts={facts} dense />
                            </Section>
                            <Section title="Keys">
                                <DatabaseList facts={facts} dense />
                            </Section>
                            <Section title="Slow log" aside={facts.slowlog.length ? `${facts.slowlog.length} slower than ${(facts.slowerThan / 1000).toFixed(0)} ms` : undefined}>
                                <SlowLog facts={facts} dense picked={slowPicked} onPick={(entry) => setSlowPicked(slowPicked === entry.id ? null : entry.id)} expand />
                            </Section>
                        </aside>
                    </div>
                </div>
            )}
        </div>
    );
}
