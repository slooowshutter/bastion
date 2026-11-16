"use client";

// D. Effect first: the connection's own screen, as these settings make it, takes the room; the controls sit in a
// narrow panel beside it. A change shows where it lands: the red border, the line that says what is allowed, the tree
// of keys, the cost line, the order of the completion menu, the names on the map. Hover a control to light its effect.

import { Check, ChevronDown, Lock, X } from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import { CompletionMenu, ProductionFrame, Source, TagMark, fmt, g, hues, mono, stroke, type CompletionItem } from "../../kit";
import { mapPoints, modelVendor, noteGroups, signedLink, type Connection } from "../../data";
import * as L from "./logic";
import { AskedRun, CapChart, ConnectionMenu, ConnectionNotice, KeyTreePreview, kindIcon, sectionsOf, useWidth, type Prefs, type Store } from "./parts";

type Effect = { id: string; ok: boolean | "lock"; text: string };

/** What the settings allow, in the words of their effect. Each line answers to one control. */
function effectsOf(connection: Connection, prefs: Prefs): Effect[] {
    const readOnly = L.readOnlyOf(connection);
    const noun = L.editsNoun[connection.kind];
    const who = prefs.added ? L.maskPasted(prefs.added) : readOnly.found?.who;
    const out: Effect[] = [];
    if (readOnly.always) out.push({ id: "edits", ok: "lock", text: `Read only, always. ${readOnly.how}` });
    else if (prefs.edits) out.push({ id: "edits", ok: true, text: prefs.tag === "production" ? `You can change ${noun} until this screen closes.` : `You can change ${noun}. ${connection.kind === "postgres" ? "They wait for cmd-S." : ""}`.trim() });
    else if (prefs.tag === "production") out.push({ id: "edits", ok: "lock", text: `Edits are off, and turning them on asks each time this screen opens.` });
    else out.push({ id: "edits", ok: false, text: `Edits are off: ${noun} cannot change from here.` });
    if (!readOnly.always) out.push({ id: "read-only", ok: true, text: who ? `While edits are off, it reads as ${who}, which cannot write.` : readOnly.how });
    out.push({ id: "agents", ok: prefs.agents, text: prefs.agents ? "Agents can run read-only queries, each asked in the chat first." : "Agents cannot read it." });
    if (connection.kind === "postgres") out.push({ id: "timeout", ok: true, text: `A statement stops after ${L.timeoutWord(prefs.timeout)}.` });
    if (connection.kind === "postgres" || connection.kind === "bigquery") {
        const learned = L.learnedOf(connection);
        out.push({ id: "learned", ok: Boolean(learned && prefs.learned), text: learned && prefs.learned ? "Completion puts the names you use first." : "Completion ranks by the schema and the project's code." });
    }
    if (connection.kind === "bigquery") out.push({ id: "cap", ok: true, text: `A query above ${L.capWord(prefs.cap)} asks first. At the cap it costs ${fmt.cost(L.costOf(prefs.cap))}.` });
    if (connection.kind === "redis") out.push({ id: "splitter", ok: true, text: prefs.splitter ? `Keys split into folders on “${prefs.splitter}”.` : "Keys sit in one flat list." });
    if (connection.kind === "s3") out.push({ id: "links", ok: true, text: `A copied link works for ${L.lifeWord(prefs.linkLife)}.` }, ...(prefs.tag === "production" ? [{ id: "delete", ok: "lock" as const, text: "Deleting asks you to type the name first." }] : []));
    if (connection.kind === "qdrant") out.push({ id: "names", ok: prefs.nameGroups, text: prefs.nameGroups ? `The agent names the groups: ${L.namingSample} notes go to ${modelVendor.vendor}.` : "The groups stay numbered: no note leaves the collection." });
    if (connection.kind === "dynamodb") out.push({ id: "scan", ok: "lock", text: "A scan says how many read units it costs before it runs." });
    return out;
}

export function VariantD({ store }: { store: Store; state: string | null }) {
    const [measure, width] = useWidth();
    const [lit, setLit] = useState<string | null>(null);
    const connection = store.selected;
    const prefs = store.prefs(connection.id);
    const stacked = width < 1000;
    const Icon = kindIcon[connection.kind];
    const ring = (id: string | string[]) => ((Array.isArray(id) ? id : [id]).includes(lit ?? "") ? { boxShadow: "0 0 0 1.5px rgba(237,236,234,0.4)", background: "rgba(255,255,255,0.03)" } : undefined);

    const stage = (
        <div className={`min-w-0 flex-1 ${stacked ? "" : "overflow-y-auto"} [scrollbar-width:thin]`} style={{ background: "#1A1A19" }}>
            <div className={`mx-auto max-w-[720px] ${stacked ? "px-5 py-6" : "px-10 py-10"}`}>
                <p className="mb-3 text-[12.5px]" style={{ color: g.mute }}>
                    The {connection.name} tab, as these settings make it
                </p>
                <div className="overflow-hidden rounded-[14px]" style={{ background: g.sheet, boxShadow: "0 0 0 1px rgba(255,255,255,0.06), 0 24px 48px -24px rgba(8,8,6,0.8)" }}>
                    <ProductionFrame on={prefs.tag === "production"} className="rounded-[14px]">
                        <div className="flex items-center gap-2.5 rounded-t-[14px] px-4 py-3 transition-shadow duration-150" style={{ boxShadow: `inset 0 -1px 0 ${g.line}`, ...ring("tag") }}>
                            <Icon size={15} strokeWidth={stroke} style={{ color: g.soft }} aria-hidden />
                            <span className="text-[13.5px] font-medium">{connection.name}</span>
                            <TagMark tag={prefs.tag} size="sm" />
                            <Source connection={connection} className="ml-auto truncate" />
                        </div>
                        <div className="px-4 pb-4 pt-3.5">
                            <Picture connection={connection} prefs={prefs} ring={ring} />
                            <ul className="mt-4 space-y-1.5" aria-label="What these settings allow">
                                {effectsOf(connection, prefs).map((effect) => (
                                    <li key={effect.id} className="-mx-2 flex items-start gap-2.5 rounded-[8px] px-2 py-1 text-[13px] leading-[1.5] transition-shadow duration-150" style={{ color: effect.ok === false ? g.mute : g.text, ...ring(effect.id) }}>
                                        <span className="mt-[3px] flex size-[15px] shrink-0 items-center justify-center rounded-full" style={{ background: effect.ok === true ? "rgba(123,197,143,0.16)" : "rgba(255,255,255,0.06)" }}>
                                            {effect.ok === true ? <Check size={10} strokeWidth={2.4} style={{ color: g.green }} aria-label="Allowed" /> : effect.ok === "lock" ? <Lock size={9} strokeWidth={2.2} style={{ color: g.soft }} aria-label="Fixed" /> : <X size={10} strokeWidth={2.4} style={{ color: g.mute }} aria-label="Not allowed" />}
                                        </span>
                                        {effect.text}
                                    </li>
                                ))}
                            </ul>
                        </div>
                    </ProductionFrame>
                </div>
                <p className="mt-3 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                    {prefs.tag === connection.tag ? `Found as ${connection.tag === "local" ? "Local" : connection.tag === "remote" ? "Remote" : "Production"}. ${L.foundReason(connection)}` : `You changed the tag. ${L.foundReason(connection)}`} Kept for {L.project} on {L.hostName}.
                </p>
            </div>
        </div>
    );

    const panel = (
        <aside aria-label="Settings" className={`flex shrink-0 flex-col ${stacked ? "" : "min-h-0 w-[380px]"}`} style={{ boxShadow: stacked ? `inset 0 1px 0 ${g.line}` : `inset 1px 0 0 ${g.line}` }}>
            <div className="shrink-0 px-5 pb-2 pt-4">
                <ConnectionMenu store={store} className="-ml-2 h-8 px-2">
                    <span className="text-[14px] font-semibold">{connection.name}</span>
                    <ChevronDown size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                </ConnectionMenu>
                <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                    {connection.product}
                    {connection.server ? `, ${connection.server}` : ""}
                </p>
            </div>
            <div className={`${stacked ? "" : "min-h-0 flex-1 overflow-y-auto"} px-5 pb-8 [scrollbar-width:thin]`}>
                <ConnectionNotice connection={connection} store={store} className="mb-2 mt-2" />
                {sectionsOf(connection, store).map((section) => (
                    <section key={section.id} aria-label={section.title}>
                        <h3 className="pb-1 pt-4 text-[12px]" style={{ color: g.mute }}>
                            {section.title}
                        </h3>
                        {section.rows.map((row) => (
                            <div key={row.id} onPointerEnter={() => setLit(row.id)} onPointerLeave={() => setLit(null)} onFocus={() => setLit(row.id)} onBlur={() => setLit(null)} className="-mx-2 rounded-[9px] px-2 py-1.5 transition-colors duration-150 hover:bg-[var(--tint)]">
                                <div className="flex min-h-8 flex-wrap items-center gap-x-3 gap-y-1.5">
                                    <span className="min-w-0 flex-1 text-[13px]">{row.label}</span>
                                    {row.control}
                                </div>
                                {row.id === "read-only" ? row.below : null}
                            </div>
                        ))}
                    </section>
                ))}
            </div>
        </aside>
    );

    return (
        <ProductionFrame on={prefs.tag === "production"} className="rounded-[inherit]">
            <div ref={measure} className={`flex h-full min-h-0 ${stacked ? "flex-col overflow-y-auto" : ""}`} data-production={prefs.tag === "production" || undefined}>
                {stage}
                {panel}
            </div>
        </ProductionFrame>
    );
}

/** The picture of each kind of store, the one its settings change. */
function Picture({ connection, prefs, ring }: { connection: Connection; prefs: Prefs; ring: (id: string | string[]) => React.CSSProperties | undefined }) {
    const box = "rounded-[10px] transition-shadow duration-150";
    if (connection.kind === "postgres") {
        const production = prefs.tag === "production";
        const learned = Boolean(L.learnedOf(connection)) && prefs.learned;
        const items: CompletionItem[] = L.fromMenu(learned, production).map((table) => ({ id: table.name, kind: "table", label: table.name, insert: table.name, fact: `${fmt.compact(table.estimate)} rows`, why: table.why }));
        return (
            <div className={`${box} px-3 py-3`} style={{ background: "rgba(255,255,255,0.03)", ...ring(["learned", "timeout"]) }}>
                <p className={`${mono} text-[12.5px]`} style={{ color: g.soft }}>
                    <span style={{ color: g.mute }}>SELECT</span> * <span style={{ color: g.mute }}>FROM</span> f<span className="ide-caret ml-px inline-block h-[14px] w-[1.5px] translate-y-[2px]" style={{ background: g.text }} />
                </p>
                <CompletionMenu className="mt-2" items={items} index={0} typed="f" onPick={() => undefined} side={false} footer={learned ? null : <span>Ranked by the schema and the code</span>} />
            </div>
        );
    }
    if (connection.kind === "redis")
        return connection.state.kind === "connected" ? (
            <div className={box} style={ring("splitter")}>
                <KeyTreePreview splitter={prefs.splitter} rows={5} />
            </div>
        ) : (
            <p className="rounded-[10px] px-3 py-3 text-[13px]" style={{ background: "rgba(255,255,255,0.03)", color: g.mute }}>
                The tree of keys shows after the first walk, once redis runs.
            </p>
        );
    if (connection.kind === "bigquery") {
        const reads = 4.2 * 1024 ** 3;
        const above = reads > prefs.cap;
        return (
            <div className={`${box} px-3 pb-3 pt-3`} style={{ background: "rgba(255,255,255,0.03)", ...ring("cap") }}>
                <p className={`${mono} text-[12px] leading-[1.6]`} style={{ color: g.soft }}>
                    SELECT DATE(event_timestamp) AS day, COUNT(DISTINCT user_id)
                    <br />
                    FROM `fitfight-analytics.product.events`
                    <br />
                    WHERE DATE(event_timestamp) &gt;= &apos;2026-08-17&apos; GROUP BY day
                </p>
                <p className="mt-2.5 text-[12.5px]" style={{ color: above ? g.apricot : g.soft }}>
                    This query reads 4.2 GB, {fmt.cost(L.costOf(reads))}. {above ? `It is above your ${L.capWord(prefs.cap)} cap, so it asks before it runs.` : `Under your ${L.capWord(prefs.cap)} cap, it runs.`}
                </p>
                <div className="mt-5">
                    <CapChart cap={prefs.cap} height={48} />
                </div>
                <div className="mt-2">
                    <AskedRun cap={prefs.cap} />
                </div>
            </div>
        );
    }
    if (connection.kind === "qdrant")
        return (
            <div className={box} style={ring("names")}>
                <MiniMap named={prefs.nameGroups} />
            </div>
        );
    if (connection.kind === "s3") {
        const bucket = connection.id === "s3-exports" ? "fitfight-exports" : "fitfight-uploads";
        const key = connection.id === "s3-exports" ? "exports/2026/11/daily-totals-2026-11-14.csv" : "incoming/9f2c41ab/IMG_2210.HEIC";
        return (
            <div className={`${box} px-3 py-3`} style={{ background: "rgba(255,255,255,0.03)", ...ring("links") }}>
                <p className="text-[12.5px]" style={{ color: g.mute }}>
                    Copy link on <span className={mono} style={{ color: g.text }}>{key}</span>
                </p>
                <p className={`${mono} mt-2 line-clamp-2 break-all text-[11.5px] leading-[1.6]`} style={{ color: g.soft }}>
                    {signedLink(bucket, key, prefs.linkLife)}
                </p>
                <p className="mt-2 text-[12.5px]" style={{ color: g.text }}>
                    Works for {L.lifeWord(prefs.linkLife)}, until {expiry(prefs.linkLife)}.
                </p>
            </div>
        );
    }
    return null;
}

const expiry = (seconds: number) => new Date(Date.parse("2026-11-15T17:42:00Z") + seconds * 1000).toLocaleString("en-GB", { timeZone: "Europe/Paris", weekday: "short", hour: "2-digit", minute: "2-digit" });

/** A small map of the collection: a sample of its points, colored by group, with each group's name or number. */
function MiniMap({ named }: { named: boolean }) {
    const canvas = useRef<HTMLCanvasElement>(null);
    const [size, setSize] = useState({ width: 600, height: 240 });
    const sample = useMemo(() => mapPoints().filter((_, index) => index % 6 === 0), []);
    const centers = useMemo(
        () =>
            noteGroups.map((_, group) => {
                const points = sample.filter((point) => point.group === group && !point.broken);
                return { x: points.reduce((sum, point) => sum + point.x, 0) / Math.max(1, points.length), y: points.reduce((sum, point) => sum + point.y, 0) / Math.max(1, points.length) };
            }),
        [sample],
    );
    useEffect(() => {
        const element = canvas.current;
        if (!element) return;
        const observer = new ResizeObserver(([entry]) => setSize({ width: entry.contentRect.width, height: 240 }));
        observer.observe(element);
        return () => observer.disconnect();
    }, []);
    useEffect(() => {
        const element = canvas.current;
        const context = element?.getContext("2d");
        if (!element || !context) return;
        const ratio = window.devicePixelRatio || 1;
        element.width = size.width * ratio;
        element.height = size.height * ratio;
        context.scale(ratio, ratio);
        context.clearRect(0, 0, size.width, size.height);
        for (const point of sample) {
            context.fillStyle = hues[point.group % hues.length];
            context.globalAlpha = 0.5;
            context.beginPath();
            context.arc(((point.x + 1) / 2) * size.width, ((1 - point.y) / 2) * size.height, 1.3, 0, Math.PI * 2);
            context.fill();
        }
    }, [sample, size]);
    return (
        <div className="relative overflow-hidden rounded-[10px]" style={{ background: "rgba(255,255,255,0.025)" }}>
            <canvas ref={canvas} role="img" aria-label="A sample of the points of activity_notes" className="block h-[240px] w-full" />
            {centers.map((center, group) => (
                <span
                    key={group}
                    className="pointer-events-none absolute -translate-x-1/2 -translate-y-1/2 whitespace-nowrap rounded-[6px] px-1.5 py-0.5 text-[11.5px] font-medium"
                    style={{ left: `${((center.x + 1) / 2) * 100}%`, top: `${((1 - center.y) / 2) * 100}%`, background: "rgba(30,30,29,0.82)", color: named ? g.text : g.soft }}
                >
                    {named ? noteGroups[group].name : `Group ${group + 1}`}
                </span>
            ))}
        </div>
    );
}
