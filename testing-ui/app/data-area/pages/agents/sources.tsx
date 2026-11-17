"use client";

// The eight things the owner can send to the agent, one per kind of store, each drawn three ways: compact (a card of a
// list), full (as its own Data page shows it), and as what the agent receives (the payload). The send control knows
// when its tag already sits in the composer, and on Production the kit's "Send to agent" asks first (12.4).

import { Check, ChartLine, Braces, ImageIcon, KeyRound, Layers, LassoSelect, Rows3, TableProperties, X, type LucideIcon } from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import { activeFightersPerDay, eventPartitions, mapPoints, noteGroups, pgRows } from "../../data";
import { CodeBlock, Facts, IconButton, LineChart, Segmented, SendToAgent, SplitBar, TagMark, fmt, g, hues, mono, stroke, tagColor, useCountdown } from "../../kit";
import { avatarFile, chartSql, eventTimeField, failedJob, fightsTable, launchDay, lasso, payloadOf, queue, selectedRows, sessionKey, sessionValue, sourceOf, stringDocuments, tokensOf, usernameOf, type Source, type SourceId } from "./logic";
import { useStore } from "./store";

export const sourceIcon: Record<SourceId, LucideIcon> = { structure: TableProperties, rows: Rows3, "redis-key": KeyRound, object: ImageIcon, job: Layers, chart: ChartLine, shape: Braces, points: LassoSelect };

/** Long secondary text dissolves at its end, as in v11: no row of three dots. */
export const fade: React.CSSProperties = { maskImage: "linear-gradient(to right, #000 calc(100% - 24px), transparent)", WebkitMaskImage: "linear-gradient(to right, #000 calc(100% - 24px), transparent)" };
/** The size of the avatar as its tag says it (82 KB, in thousands), so the card and the chip agree. */
export const avatarSize = `${Math.round(avatarFile.size / 1000)} KB`;

/** The red border of a Production connection (12.1), for one card rather than the whole screen. */
export const productionRing = `inset 0 0 0 2px ${g.red}, inset 0 0 24px -8px rgba(229,133,123,0.35)`;

/** The source of the page in its current state: the rows follow the Local or Production switch. */
export function useSource(id: SourceId): Source {
    const { rowsFrom } = useStore();
    return useMemo(() => sourceOf(id, rowsFrom), [id, rowsFrom]);
}

// The send control ------------------------------------------------------------------------------------------------------

/**
 * "Send to agent", or, once its tag sits in the composer, a quiet "In the composer" with a way to take it out.
 * `quiet` makes the button a ghost one, for rows where many sit together.
 */
export function SendControl({ id, quiet = false, size = "sm" }: { id: SourceId; quiet?: boolean; size?: "sm" | "md" }) {
    const source = useSource(id);
    const { composer, removeTag, shot } = useStore();
    const inComposer = composer.some((tag) => tag.label === source.tag.label && tag.detail === source.tag.detail);
    const production = source.connection.tag === "production";
    // The Production warning, opened by itself for its screenshot (`?state=production`).
    const opened = useRef(false);
    useEffect(() => {
        if (shot !== "production" || id !== "rows" || opened.current) return;
        const timer = setTimeout(() => {
            opened.current = true;
            document.querySelector<HTMLButtonElement>(".agents-send-rows")?.click();
        }, 60);
        return () => clearTimeout(timer);
    }, [shot, id]);
    if (inComposer)
        return (
            <span className="flex shrink-0 items-center gap-0.5" data-sent={id}>
                <span className={`flex items-center gap-1.5 pl-1 ${size === "sm" ? "text-[12.5px]" : "text-[13px]"}`} style={{ color: g.soft }}>
                    <Check size={13} strokeWidth={2} style={{ color: g.green }} aria-hidden />
                    In the composer
                </span>
                <IconButton label={`Take ${source.tag.label} out of the composer`} icon={X} size={24} onClick={() => removeTag(source.tag.label)} />
            </span>
        );
    return <SendToAgent tag={source.tag} production={production} tone={quiet ? "ghost" : "quiet"} size={size} className={`agents-send-${id}`} />;
}

/** Local or Production, for the rows of fight_members: the two connections of the same database. */
export function RowsFromSwitch() {
    const { rowsFrom, setRowsFrom } = useStore();
    return (
        <Segmented
            size="sm"
            label="Rows from"
            value={rowsFrom}
            onChange={setRowsFrom}
            options={(["local", "production"] as const).map((tag) => ({
                id: tag,
                label: (
                    <span className="flex items-center gap-1.5">
                        <span aria-hidden className="size-[6px] rounded-full" style={{ background: tagColor[tag] }} />
                        {tag === "local" ? "Local" : "Production"}
                    </span>
                ),
            }))}
        />
    );
}

/** A small square with the kind's icon, the one mark that tells the eight apart at a glance. */
export function SourceGlyph({ id, size = 30 }: { id: SourceId; size?: number }) {
    const Icon = sourceIcon[id];
    return (
        <span aria-hidden className="flex shrink-0 items-center justify-center rounded-[8px]" style={{ width: size, height: size, background: "rgba(255,255,255,0.055)", color: g.soft }}>
            <Icon size={Math.round(size * 0.5)} strokeWidth={stroke} />
        </span>
    );
}

/** Where a source lives: the connection's name and its tag. */
export function Where({ source, product = false }: { source: Source; product?: boolean }) {
    const { name, product: maker } = source.connection;
    // "Upstash Redis, Upstash" says nothing twice: the maker shows only when the name does not already hold it.
    const adds = product && !name.toLowerCase().includes(maker.split(" ")[0].toLowerCase());
    // One line as wide as its box, so only a line that reaches the edge dissolves there.
    return (
        <span className="block min-w-0 overflow-hidden whitespace-nowrap text-[12.5px]" style={{ color: g.mute, ...fade }}>
            {adds ? `${name}, ${maker}` : name}
            <span className="ml-2 inline-flex align-[-1px]">
                <TagMark tag={source.connection.tag} size="sm" />
            </span>
        </span>
    );
}

// Compact: the card of a list ---------------------------------------------------------------------------------------------

const miniLabel = "text-[12px]";

function MiniStructure() {
    const shown = fightsTable.columns.slice(0, 6);
    return (
        <div>
            <div className="grid grid-cols-3 gap-x-4 gap-y-2.5">
                {shown.map((column) => (
                    <div key={column.name} className="min-w-0">
                        <p className={`${mono} overflow-hidden whitespace-nowrap text-[12px] leading-[17px]`} style={{ color: g.text, ...fade }}>
                            {column.name}
                        </p>
                        <p className={`${mono} overflow-hidden whitespace-nowrap text-[11.5px] leading-[16px]`} style={{ color: g.mute, ...fade }}>
                            {column.type.replace("timestamp with time zone", "timestamptz")}
                        </p>
                    </div>
                ))}
            </div>
            <p className={`mt-2 ${miniLabel}`} style={{ color: g.mute }}>
                {fightsTable.columns.length - shown.length} more columns, the CREATE statement with its keys, checks and policies
            </p>
        </div>
    );
}

function MiniRows() {
    const { rowsFrom } = useStore();
    const rows = selectedRows(rowsFrom).slice(0, 4);
    return (
        <div>
            <table className="w-full table-fixed text-[12.5px]">
                <thead>
                    <tr style={{ color: g.mute }}>
                        <th className="w-[34%] pb-1 text-left font-normal">user</th>
                        <th className="w-[18%] pb-1 text-left font-normal">role</th>
                        <th className="pb-1 text-left font-normal">joined_at</th>
                        <th className="w-[24%] pb-1 text-right font-normal">last_sync_day</th>
                    </tr>
                </thead>
                <tbody>
                    {rows.map((row, index) => (
                        <tr key={index} style={{ color: g.text }}>
                            <td className="truncate py-0.5">{usernameOf(row.user_id)}</td>
                            <td className="truncate py-0.5" style={{ color: g.soft }}>
                                {String(row.role)}
                            </td>
                            <td className="truncate py-0.5 tabular-nums" title={fmt.utc(String(row.joined_at))}>
                                {fmt.local(String(row.joined_at))}
                            </td>
                            <td className="truncate py-0.5 text-right tabular-nums">{row.last_sync_day === null ? <span className="italic" style={{ color: g.faint }}>NULL</span> : String(row.last_sync_day)}</td>
                        </tr>
                    ))}
                </tbody>
            </table>
            <p className={`mt-1.5 ${miniLabel}`} style={{ color: g.mute }}>
                16 more of the 20 selected, as a Markdown table
            </p>
        </div>
    );
}

function Lifetime() {
    const left = useCountdown(sessionKey.ttl);
    return <span className="tabular-nums">{left === null ? "No lifetime" : `Expires in ${fmt.lifetime(left)}`}</span>;
}

function MiniRedis() {
    return (
        <div>
            <dl className="grid grid-cols-[112px_minmax(0,1fr)] gap-x-3 gap-y-0.5 text-[12px]">
                {sessionValue.fields.slice(0, 4).map(([field, value]) => (
                    <div key={field} className="contents">
                        <dt className={`${mono} truncate`} style={{ color: g.mute }}>
                            {field}
                        </dt>
                        <dd className={`${mono} truncate`} style={{ color: g.text }}>
                            {value}
                        </dd>
                    </div>
                ))}
            </dl>
            <p className={`mt-2 flex gap-4 ${miniLabel}`} style={{ color: g.mute }}>
                <span>{sessionValue.total} fields</span>
                <Lifetime />
                <span>{fmt.bytes(sessionKey.bytes)}</span>
            </p>
        </div>
    );
}

function MiniObject() {
    return (
        <div className="flex items-center gap-3.5">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={avatarFile.src} alt="The avatar a3f9e1c2" width={56} height={56} className="size-14 shrink-0 rounded-[8px] object-cover" />
            <div className="min-w-0 space-y-0.5 text-[12.5px]">
                <p className={`${mono} truncate text-[12px]`} style={{ color: g.text }} title={avatarFile.path}>
                    {avatarFile.path}
                </p>
                <p style={{ color: g.mute }}>
                    {avatarFile.type}, {avatarSize}, {avatarFile.width} by {avatarFile.height}
                </p>
                <p style={{ color: g.mute }}>With a link signed for 1 hour</p>
            </div>
        </div>
    );
}

function MiniJob() {
    return (
        <div>
            <p className={`${mono} text-[12px] leading-[18px]`} style={{ color: "#F1A79F" }}>
                TypeError: {failedJob.error}
            </p>
            <p className={`${mono} mt-1 truncate text-[11.5px]`} style={{ color: g.mute }}>
                {failedJob.stack[1].trim()}
            </p>
            <p className={`mt-2 ${miniLabel}`} style={{ color: g.mute }}>
                {failedJob.attempts} of {failedJob.maxAttempts} tries, with its stack and its data
            </p>
        </div>
    );
}

function MiniChart({ height = 64 }: { height?: number }) {
    const values = activeFightersPerDay.map((row) => row.active_fighters);
    return (
        <div>
            <LineChart values={values} height={height} highlight={launchDay} label={`Active fighters per day, ${values.length} days`} marks={[{ index: 0, label: fmt.date(`${activeFightersPerDay[0].day}T12:00:00Z`) }, { index: values.length - 1, label: "Today" }]} />
        </div>
    );
}

const typeColor = (type: string) => (type === "string" ? g.apricot : hues[0]);

function MiniShape() {
    return (
        <div>
            <div className="mb-2 flex items-baseline justify-between gap-3">
                <span className={`${mono} text-[12px]`} style={{ color: g.text }}>
                    event_time
                </span>
                <span className="text-[12px]" style={{ color: g.mute }}>
                    In every document
                </span>
            </div>
            <SplitBar label="Types of event_time" parts={eventTimeField.types.map((type) => ({ label: type.type, share: type.share, color: typeColor(type.type) }))} />
            <p className="mt-2 flex gap-4 text-[12px]">
                {eventTimeField.types.map((type) => (
                    <span key={type.type} style={{ color: type.type === "string" ? g.apricot : g.mute }}>
                        {type.type}, {fmt.percent(type.share, 1)}
                    </span>
                ))}
            </p>
        </div>
    );
}

// The small vector map -------------------------------------------------------------------------------------------------------

/** The map of activity_notes on a canvas, with the lasso and its 38 points lit. `zoom` crops around the lasso. */
export function LassoMap({ height, zoom = true, className = "" }: { height: number; zoom?: boolean; className?: string }) {
    const canvas = useRef<HTMLCanvasElement>(null);
    const [width, setWidth] = useState(0);
    useEffect(() => {
        const element = canvas.current?.parentElement;
        if (!element) return;
        const observer = new ResizeObserver(() => setWidth(element.clientWidth));
        observer.observe(element);
        setWidth(element.clientWidth);
        return () => observer.disconnect();
    }, []);
    useEffect(() => {
        const element = canvas.current;
        const context = element?.getContext("2d");
        if (!element || !context || !width) return;
        const ratio = window.devicePixelRatio || 1;
        element.width = width * ratio;
        element.height = height * ratio;
        context.setTransform(ratio, 0, 0, ratio, 0, 0);
        context.clearRect(0, 0, width, height);
        const [cx, cy] = lasso.center;
        // Close enough that a lasso of 38 notes reads as a shape, far enough to see the group it was drawn in.
        const span = zoom ? 0.5 : 0.95;
        const scale = Math.min(width, height * 1.4) / span;
        const px = (x: number) => width / 2 + (x - cx) * scale;
        const py = (y: number) => height / 2 - (y - cy) * scale;
        const picked = new Set(lasso.points.map((point) => point.id));
        const reach = (width / scale) * 0.6;
        for (const point of mapPoints()) {
            if (picked.has(point.id) || Math.abs(point.x - cx) > reach || Math.abs(point.y - cy) > reach) continue;
            context.fillStyle = hues[point.group % hues.length];
            context.globalAlpha = point.group === lasso.group ? 0.5 : 0.3;
            context.beginPath();
            context.arc(px(point.x), py(point.y), zoom ? 1.1 : 1.25, 0, Math.PI * 2);
            context.fill();
        }
        context.globalAlpha = 1;
        context.beginPath();
        lasso.loop.forEach(([x, y], index) => (index ? context.lineTo(px(x), py(y)) : context.moveTo(px(x), py(y))));
        context.closePath();
        context.fillStyle = "rgba(237,236,234,0.07)";
        context.fill();
        context.strokeStyle = "rgba(237,236,234,0.75)";
        context.lineWidth = 1.25;
        context.setLineDash([4, 3]);
        context.stroke();
        context.setLineDash([]);
        for (const point of lasso.points) {
            context.beginPath();
            context.arc(px(point.x), py(point.y), zoom ? 2.6 : 2.4, 0, Math.PI * 2);
            context.fillStyle = hues[lasso.group % hues.length];
            context.strokeStyle = "rgba(20,20,19,0.9)";
            context.lineWidth = 1;
            context.fill();
            context.stroke();
        }
    }, [width, height, zoom]);
    return (
        <div className={`relative overflow-hidden rounded-[8px] ${className}`} style={{ height, background: "rgba(0,0,0,0.16)" }}>
            <canvas ref={canvas} role="img" aria-label={`The map of activity_notes, with a lasso around ${lasso.points.length} injury notes`} style={{ width: "100%", height }} />
        </div>
    );
}

function MiniPoints() {
    return (
        <div>
            <LassoMap height={92} />
            <p className={`mt-2 ${miniLabel}`} style={{ color: g.mute }}>
                {noteGroups[lasso.group].name}, with athlete, sport, date, distance and text
            </p>
        </div>
    );
}

/** The compact preview of a source, for a card in a list. */
export function SourcePreview({ id }: { id: SourceId }) {
    switch (id) {
        case "structure":
            return <MiniStructure />;
        case "rows":
            return <MiniRows />;
        case "redis-key":
            return <MiniRedis />;
        case "object":
            return <MiniObject />;
        case "job":
            return <MiniJob />;
        case "chart":
            return <MiniChart />;
        case "shape":
            return <MiniShape />;
        case "points":
            return <MiniPoints />;
    }
}

// Full: as the source's own Data page shows it ----------------------------------------------------------------------------------

const th = "h-8 px-3 text-left text-[12px] font-normal";
const td = "h-8 px-3 text-[12.5px]";

function FullStructure() {
    return (
        <div className="space-y-6">
            <table className="w-full text-[12.5px]">
                <thead>
                    <tr style={{ color: g.mute, boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                        <th className={th}>Column</th>
                        <th className={th}>Type</th>
                        <th className={th}>Null</th>
                        <th className={th}>Default</th>
                    </tr>
                </thead>
                <tbody>
                    {fightsTable.columns.map((column) => (
                        <tr key={column.name} style={{ boxShadow: "inset 0 -1px 0 rgba(255,255,255,0.035)" }}>
                            <td className={`${td} ${mono}`} style={{ color: g.text }}>
                                {column.name}
                                {column.references ? (
                                    <span className="ml-2 font-[family-name:var(--font-sans)]" style={{ color: g.mute }}>
                                        to {column.references.table}
                                    </span>
                                ) : null}
                            </td>
                            <td className={`${td} ${mono}`} style={{ color: g.soft }}>
                                {column.type.replace("timestamp with time zone", "timestamptz")}
                            </td>
                            <td className={td} style={{ color: g.mute }}>
                                {column.nullable ? "Yes" : "No"}
                            </td>
                            <td className={`${td} ${mono} max-w-[220px] truncate`} style={{ color: g.mute }}>
                                {column.default ?? ""}
                            </td>
                        </tr>
                    ))}
                </tbody>
            </table>
            <div className="grid gap-6 @[640px]:grid-cols-2">
                <div>
                    <h3 className="mb-2 text-[13px] font-medium">Indexes</h3>
                    <ul className="space-y-1.5 text-[12.5px]">
                        {fightsTable.indexes.map((index) => (
                            <li key={index.name} className="flex items-baseline justify-between gap-3">
                                <span className={`${mono} truncate`} style={{ color: g.text }}>
                                    {index.name}
                                </span>
                                <span className="shrink-0 tabular-nums" style={{ color: g.mute }}>
                                    {fmt.int(index.scans)} scans
                                </span>
                            </li>
                        ))}
                    </ul>
                </div>
                <div>
                    <h3 className="mb-2 text-[13px] font-medium">Policies</h3>
                    <ul className="space-y-1.5 text-[12.5px]">
                        {fightsTable.policies.map((policy) => (
                            <li key={policy.name} className="flex items-baseline justify-between gap-3">
                                <span className="truncate" style={{ color: g.text }}>
                                    {policy.name}
                                </span>
                                <span className={`${mono} shrink-0 text-[11.5px]`} style={{ color: g.mute }}>
                                    {policy.command}
                                </span>
                            </li>
                        ))}
                    </ul>
                </div>
            </div>
        </div>
    );
}

function FullRows() {
    const { rowsFrom } = useStore();
    const rows = useMemo(() => {
        const first = selectedRows(rowsFrom);
        return [...first, ...pgRows("fight_members", 20, 10, rowsFrom).rows];
    }, [rowsFrom]);
    return (
        <table className="w-full table-fixed text-[12.5px]">
            <thead>
                <tr style={{ color: g.mute, boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                    <th className="h-8 w-9" aria-label="Selected" />
                    <th className={`${th} w-[26%]`}>user</th>
                    <th className={`${th} w-[16%]`}>role</th>
                    <th className={th}>joined_at</th>
                    <th className={`${th} w-[22%] text-right`}>last_sync_day</th>
                </tr>
            </thead>
            <tbody>
                {rows.map((row, index) => {
                    const on = index < 20;
                    return (
                        <tr key={index} aria-selected={on} style={{ background: on ? "rgba(143,184,232,0.075)" : undefined, boxShadow: "inset 0 -1px 0 rgba(255,255,255,0.035)" }}>
                            <td className="pl-3">
                                <span aria-hidden className="flex size-3.5 items-center justify-center rounded-[4px]" style={{ background: on ? hues[0] : "transparent", boxShadow: on ? undefined : "inset 0 0 0 1px rgba(255,255,255,0.18)" }}>
                                    {on ? <Check size={10} strokeWidth={3} style={{ color: g.ink }} /> : null}
                                </span>
                            </td>
                            <td className={`${td} truncate`} style={{ color: g.text }} title={String(row.user_id)}>
                                {usernameOf(row.user_id)}
                            </td>
                            <td className={td} style={{ color: g.soft }}>
                                {String(row.role)}
                            </td>
                            <td className={`${td} tabular-nums`} title={fmt.utc(String(row.joined_at))}>
                                {fmt.local(String(row.joined_at))}
                            </td>
                            <td className={`${td} text-right tabular-nums`}>{row.last_sync_day === null ? <span className="italic" style={{ color: g.faint }}>NULL</span> : String(row.last_sync_day)}</td>
                        </tr>
                    );
                })}
            </tbody>
        </table>
    );
}

function FullRedis() {
    return (
        <div className="space-y-5">
            <Facts
                labelWidth={124}
                rows={[
                    ["Type", "Hash"],
                    ["Lifetime", <Lifetime key="life" />],
                    ["Memory", fmt.bytes(sessionKey.bytes)],
                ]}
            />
            <dl className="grid grid-cols-[140px_minmax(0,1fr)] text-[12.5px]">
                {sessionValue.fields.map(([field, value]) => (
                    <div key={field} className="contents">
                        <dt className={`${mono} truncate py-1.5 pr-3`} style={{ color: g.mute, boxShadow: "inset 0 -1px 0 rgba(255,255,255,0.035)" }}>
                            {field}
                        </dt>
                        <dd className={`${mono} truncate py-1.5`} style={{ color: g.text, boxShadow: "inset 0 -1px 0 rgba(255,255,255,0.035)" }}>
                            {value}
                        </dd>
                    </div>
                ))}
            </dl>
        </div>
    );
}

function FullObject() {
    return (
        <div className="flex flex-wrap items-start gap-6">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={avatarFile.src} alt="The avatar a3f9e1c2, a portrait" width={220} height={220} className="size-[220px] shrink-0 rounded-[10px] object-cover" />
            <div className="min-w-[240px] flex-1">
                <Facts
                    labelWidth={96}
                    rows={[
                        ["Key", <span key="key" className={`${mono} break-all text-[12px]`}>{avatarFile.path}</span>],
                        ["Bucket", avatarFile.from],
                        ["Type", avatarFile.type],
                        ["Size", avatarSize],
                        ["Image", `${avatarFile.width} by ${avatarFile.height}`],
                        ["The agent gets", "Its key, type and size, and a link signed for 1 hour"],
                    ]}
                />
            </div>
        </div>
    );
}

function FullJob() {
    return (
        <div className="space-y-5">
            <div>
                <p className={`${mono} text-[13px] leading-5`} style={{ color: "#F1A79F" }}>
                    TypeError: {failedJob.error}
                </p>
                <p className="mt-1.5 text-[12.5px]" style={{ color: g.mute }}>
                    {failedJob.name} in {queue.name}, {failedJob.attempts} of {failedJob.maxAttempts} tries, added {fmt.local(failedJob.addedAt)}
                </p>
            </div>
            <div>
                <h3 className="mb-2 text-[13px] font-medium">Stack</h3>
                <CodeBlock code={failedJob.stack.join("\n")} />
            </div>
            <div>
                <h3 className="mb-2 text-[13px] font-medium">Data</h3>
                <CodeBlock code={JSON.stringify(failedJob.data, null, 2)} />
            </div>
        </div>
    );
}

function FullChart() {
    const values = activeFightersPerDay.map((row) => row.active_fighters);
    const launch = eventPartitions[launchDay];
    return (
        <div className="space-y-5">
            <div className="flex items-baseline gap-4 text-[12.5px]" style={{ color: g.mute }}>
                <span>
                    <span className="text-[15px] font-medium tabular-nums" style={{ color: g.text }}>
                        {fmt.int(values[values.length - 1])}
                    </span>{" "}
                    today
                </span>
                <span>
                    The peak, {fmt.int(values[launchDay])}, on {fmt.date(`${launch.day}T12:00:00Z`)}: {launch.note}
                </span>
            </div>
            <LineChart values={values} height={190} highlight={launchDay} label={`Active fighters per day, ${values.length} days`} marks={[{ index: 0, label: fmt.date(`${activeFightersPerDay[0].day}T12:00:00Z`) }, { index: launchDay, label: "3.0 launch" }, { index: values.length - 1, label: "Today" }]} />
            <div>
                <h3 className="mb-2 text-[13px] font-medium">Query</h3>
                <CodeBlock code={chartSql} />
            </div>
        </div>
    );
}

function FullShape() {
    return (
        <div className="space-y-5">
            <div className="rounded-[10px] p-3.5" style={{ background: "rgba(255,255,255,0.035)" }}>
                <MiniShape />
                <p className="mt-2 text-[12.5px] leading-[1.5]" style={{ color: g.soft }}>
                    The orange part is chosen: the documents below are the ones where <span className={mono}>event_time</span> came as a string.
                </p>
            </div>
            <table className="w-full table-fixed text-[12.5px]">
                <thead>
                    <tr style={{ color: g.mute, boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                        <th className={`${th} w-[46%]`}>_id</th>
                        <th className={th}>event_time</th>
                        <th className={`${th} w-[26%]`}>aspect_type</th>
                    </tr>
                </thead>
                <tbody>
                    {stringDocuments.slice(0, 12).map((doc) => {
                        const id = (doc._id as { $oid: string }).$oid;
                        return (
                            <tr key={id} style={{ boxShadow: "inset 0 -1px 0 rgba(255,255,255,0.035)" }}>
                                <td className={`${td} ${mono} truncate`} style={{ color: g.soft }}>
                                    {id}
                                </td>
                                <td className={`${td} ${mono}`} style={{ color: g.apricot }}>
                                    &quot;{String(doc.event_time)}&quot;
                                </td>
                                <td className={td}>{String(doc.aspect_type)}</td>
                            </tr>
                        );
                    })}
                </tbody>
            </table>
            <p className="text-[12.5px]" style={{ color: g.mute }}>
                {stringDocuments.length - 12} more of the {stringDocuments.length} go with them.
            </p>
        </div>
    );
}

function FullPoints() {
    return (
        <div className="space-y-5">
            <LassoMap height={260} />
            <ul className="space-y-2.5">
                {lasso.points.slice(0, 8).map((point) => (
                    <li key={point.id} className="text-[13px] leading-[1.5]">
                        <p style={{ color: g.text }}>{point.text}</p>
                        <p className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                            {point.sport}, {point.distanceKm.toFixed(1)} km, {fmt.date(point.date)}, athlete {point.athleteId}
                        </p>
                    </li>
                ))}
            </ul>
            <p className="text-[12.5px]" style={{ color: g.mute }}>
                {lasso.points.length - 8} more of the {lasso.points.length} go with them.
            </p>
        </div>
    );
}

/** A source as its own Data page shows it, larger: the place where its "Send to agent" really lives. */
export function SourceFull({ id }: { id: SourceId }) {
    switch (id) {
        case "structure":
            return <FullStructure />;
        case "rows":
            return <FullRows />;
        case "redis-key":
            return <FullRedis />;
        case "object":
            return <FullObject />;
        case "job":
            return <FullJob />;
        case "chart":
            return <FullChart />;
        case "shape":
            return <FullShape />;
        case "points":
            return <FullPoints />;
    }
}

// What the agent receives --------------------------------------------------------------------------------------------------------

export function usePayload(id: SourceId) {
    const { rowsFrom } = useStore();
    return useMemo(() => {
        const text = payloadOf(id, rowsFrom);
        return { text, bytes: new TextEncoder().encode(text).length, tokens: tokensOf(text), lines: text.split("\n").length };
    }, [id, rowsFrom]);
}

/** The exact text the agent receives for a source, as a quiet page of monospaced type. */
export function Payload({ id, className = "" }: { id: SourceId; className?: string }) {
    const payload = usePayload(id);
    return (
        <pre className={`${mono} whitespace-pre-wrap break-words text-[12.5px] leading-[20px] ${className}`} style={{ color: g.soft }}>
            {payload.text}
        </pre>
    );
}

export function PayloadSize({ id }: { id: SourceId }) {
    const payload = usePayload(id);
    return (
        <span className="tabular-nums">
            {fmt.bytes(payload.bytes)}, about {fmt.int(payload.tokens)} tokens
        </span>
    );
}
