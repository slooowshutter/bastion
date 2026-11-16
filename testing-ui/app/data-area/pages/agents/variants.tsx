"use client";

// The five variants of "With the agents". The same eight things, the same chat and the same answers in each: they
// differ in where the data sits next to the chat (side, tray, tree, above), how dense it is, and what waits for hover.

import { Check, ChevronDown, ChevronLeft, ChevronRight, Database, X } from "lucide-react";
import { useRef, useState } from "react";
import { connectionById, type Connection } from "../../data";
import { AgentTagChip, IconButton, MenuButton, MenuItem, MenuLabel, ProductionFrame, TagMark, floatShadow, fmt, g, mono, stroke, tagColor } from "../../kit";
import { ChatPanel, ChatTabs, ChatThread, Composer } from "./chat";
import { sourceIds, type SourceId } from "./logic";
import { Payload, PayloadSize, RowsFromSwitch, SendControl, SourceFull, SourceGlyph, SourcePreview, Where, fade, productionRing, sourceIcon, usePayload, useSource } from "./sources";
import { useStore } from "./store";

// Shared pieces -------------------------------------------------------------------------------------------------------

/** The Data tab's own tab, as v11's dock draws a tab in front: the database icon and its name on a pressed chip. */
function DataTab({ children }: { children?: React.ReactNode }) {
    return (
        <div className="flex h-11 shrink-0 items-center gap-2 px-2">
            <span className="flex h-7 items-center gap-2 rounded-lg px-2.5 text-[13px]" style={{ background: g.press, color: g.text }}>
                <Database size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                Data
            </span>
            {children}
        </div>
    );
}

/** The one line between the data and the chat: it earns its place, the two are different tools. */
function Rule({ stacked }: { stacked: string }) {
    return <div aria-hidden className={`shrink-0 ${stacked}`} style={{ background: g.line }} />;
}

/** Is this source's tag already in the composer? */
function useInComposer(id: SourceId) {
    const source = useSource(id);
    const { composer } = useStore();
    return composer.some((tag) => tag.label === source.tag.label && tag.detail === source.tag.detail);
}

/** The short names of the tree and the list: what it is, and one word of what it holds. */
const short: Record<SourceId, [string, string]> = {
    structure: ["fights", "Structure"],
    rows: ["fight_members", "20 rows"],
    "redis-key": ["session:8f2c1a7e", "Hash"],
    job: ["Job 184213", "Failed"],
    object: ["a3f9e1c2.png", "82 KB"],
    chart: ["Active fighters per day", "Chart"],
    shape: ["event_time", "Schema"],
    points: ["38 injury notes", "Lasso"],
};

const tree: { store: string; connection: string; items: SourceId[] }[] = [
    { store: "Postgres", connection: "pg-local", items: ["structure", "rows"] },
    { store: "Redis", connection: "redis-upstash", items: ["redis-key", "job"] },
    { store: "Bucket", connection: "r2-media", items: ["object"] },
    { store: "Warehouse", connection: "bigquery", items: ["chart"] },
    { store: "Documents", connection: "mongo", items: ["shape"] },
    { store: "Vectors", connection: "qdrant", items: ["points"] },
];
const conn = (id: string) => connectionById.get(id) as Connection;

// A. Beside the chat ------------------------------------------------------------------------------------------------------

function CardA({ id }: { id: SourceId }) {
    const source = useSource(id);
    const production = source.connection.tag === "production";
    return (
        <article data-source={id} className="rounded-[12px] p-4 transition-shadow duration-150" style={{ background: "rgba(255,255,255,0.03)", boxShadow: production ? productionRing : undefined }}>
            <div className="flex items-start gap-3">
                <SourceGlyph id={id} />
                <div className="min-w-0 flex-1 pt-px">
                    <h2 className="truncate text-[13.5px] font-medium leading-[18px]" style={{ color: g.text }}>
                        {source.title}
                    </h2>
                    <div className="mt-0.5">
                        <Where source={source} product />
                    </div>
                </div>
                <SendControl id={id} />
            </div>
            <div className="mt-3.5 pl-[42px]">
                {id === "rows" ? (
                    <div className="mb-3 flex items-center justify-between gap-3">
                        <span className="text-[12.5px]" style={{ color: g.mute }}>
                            Read them on
                        </span>
                        <RowsFromSwitch />
                    </div>
                ) : null}
                <SourcePreview id={id} />
            </div>
        </article>
    );
}

export function VariantA() {
    return (
        <div className="flex h-full min-h-0 flex-col @min-[960px]:flex-row">
            <section aria-label="Data" className="flex min-h-0 min-w-0 flex-col @min-[960px]:w-[46%] @max-[959px]:h-[50%]">
                <DataTab />
                <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-4 [scrollbar-width:thin]">
                    <ul className="mx-auto max-w-[760px] space-y-2.5">
                        {sourceIds.map((id) => (
                            <li key={id}>
                                <CardA id={id} />
                            </li>
                        ))}
                    </ul>
                </div>
            </section>
            <Rule stacked="h-px @min-[960px]:h-auto @min-[960px]:w-px" />
            <ChatPanel className="flex-1" />
        </div>
    );
}

// B. What the agent gets ------------------------------------------------------------------------------------------------------

function RowB({ id, index, onKey }: { id: SourceId; index: number; onKey: (event: React.KeyboardEvent, index: number) => void }) {
    const source = useSource(id);
    const { selected, select } = useStore();
    const on = selected === id;
    const sent = useInComposer(id);
    const Icon = sourceIcon[id];
    return (
        <div
            role="option"
            aria-selected={on}
            tabIndex={on ? 0 : -1}
            data-source={id}
            onClick={() => select(id)}
            onKeyDown={(event) => onKey(event, index)}
            className="flex h-[34px] cursor-default items-center gap-3 rounded-[8px] px-2.5 text-[13px] outline-none transition-colors duration-100 hover:bg-[var(--tint)] focus-visible:shadow-[inset_0_0_0_1px_var(--focus)]"
            style={{ background: on ? "rgba(255,255,255,0.075)" : undefined }}
        >
            <Icon size={15} strokeWidth={stroke} className="shrink-0" style={{ color: on ? g.text : g.mute }} aria-hidden />
            <span className="min-w-0 flex-1 overflow-hidden whitespace-nowrap" style={{ color: g.text, ...fade }}>
                {source.tag.label}
            </span>
            {sent ? <Check size={13} strokeWidth={2} className="shrink-0" style={{ color: g.green }} aria-label="In the composer" /> : null}
            <span className="w-[72px] shrink-0 truncate text-[12px] @max-[520px]:hidden" style={{ color: g.mute }}>
                {source.store}
            </span>
            <span className="w-[86px] shrink-0">
                <TagMark tag={source.connection.tag} size="sm" />
            </span>
            <span className="w-[68px] shrink-0 whitespace-nowrap text-right text-[12px] tabular-nums" style={{ color: g.mute }}>
                <Size id={id} />
            </span>
        </div>
    );
}

function Size({ id }: { id: SourceId }) {
    return <>{fmt.bytes(usePayload(id).bytes)}</>;
}

export function VariantB() {
    const { selected, select } = useStore();
    const source = useSource(selected);
    const list = useRef<HTMLDivElement>(null);
    const onKey = (event: React.KeyboardEvent, index: number) => {
        if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
        event.preventDefault();
        const next = sourceIds[(index + (event.key === "ArrowDown" ? 1 : -1) + sourceIds.length) % sourceIds.length];
        select(next);
        requestAnimationFrame(() => list.current?.querySelector<HTMLElement>(`[data-source="${next}"]`)?.focus());
    };
    const production = source.connection.tag === "production";
    return (
        <div className="flex h-full min-h-0 flex-col @min-[1000px]:flex-row">
            <section aria-label="Data" className="flex min-h-0 min-w-0 flex-col @min-[1000px]:w-[54%] @max-[999px]:h-[56%]">
                <DataTab />
                <div ref={list} role="listbox" aria-label="What can go to the agent" className="shrink-0 px-2 pb-2">
                    {sourceIds.map((id, index) => (
                        <RowB key={id} id={id} index={index} onKey={onKey} />
                    ))}
                </div>
                <ProductionFrame on={production} className="flex min-h-0 flex-1 flex-col">
                    <div className="flex h-full min-h-0 flex-col" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                        <div className="flex shrink-0 items-start gap-3 px-5 pb-3 pt-4">
                            <div className="min-w-0 flex-1">
                                <h2 className="text-[14px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                                    What the agent receives
                                </h2>
                                <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                                    <PayloadSize id={selected} />, as plain text in the prompt
                                </p>
                            </div>
                            {selected === "rows" ? <RowsFromSwitch /> : null}
                            <SendControl id={selected} size="md" />
                        </div>
                        <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-5 [scrollbar-width:thin]">
                            <div className="rounded-[10px] px-4 py-3.5" style={{ background: "rgba(255,255,255,0.03)" }}>
                                <Payload id={selected} />
                            </div>
                        </div>
                    </div>
                </ProductionFrame>
            </section>
            <Rule stacked="h-px @min-[1000px]:h-auto @min-[1000px]:w-px" />
            <ChatPanel className="flex-1" />
        </div>
    );
}

// C. Tray over the composer ----------------------------------------------------------------------------------------------------

function CardC({ id }: { id: SourceId }) {
    const source = useSource(id);
    const sent = useInComposer(id);
    const production = source.connection.tag === "production";
    return (
        <article data-source={id} className="group relative rounded-[10px] p-3 transition-colors duration-150 hover:bg-white/[0.06] focus-within:bg-white/[0.06]" style={{ background: "rgba(255,255,255,0.035)", boxShadow: production ? productionRing : undefined }}>
            <div className="flex items-start gap-2.5">
                <SourceGlyph id={id} size={26} />
                <div className="min-w-0 flex-1">
                    <h2 className="overflow-hidden whitespace-nowrap text-[13px] font-medium leading-[17px]" style={{ color: g.text, ...fade }}>
                        {source.title}
                    </h2>
                    <div className="mt-0.5">
                        <Where source={source} />
                    </div>
                </div>
            </div>
            <p className="mt-2 overflow-hidden whitespace-nowrap text-[12px]" style={{ color: g.mute, ...fade }}>
                {source.tag.detail}
            </p>
            {sent ? (
                <span className="absolute right-2.5 top-2.5 flex size-5 items-center justify-center rounded-full group-hover:opacity-0 group-focus-within:opacity-0" style={{ background: "rgba(123,197,143,0.16)" }} aria-label="In the composer" role="img">
                    <Check size={12} strokeWidth={2.4} style={{ color: g.green }} />
                </span>
            ) : null}
            {/* What waits for hover: the action, drawn over the card's corner on its own tone. */}
            <div className="absolute right-2 top-2 rounded-[9px] opacity-0 transition-opacity duration-150 group-hover:opacity-100 group-focus-within:opacity-100" style={{ background: "#2f2f2d", boxShadow: "0 6px 16px -6px rgba(8,8,6,0.8)" }}>
                <SendControl id={id} />
            </div>
        </article>
    );
}

export function VariantC() {
    const [open, setOpen] = useState(true);
    const { composer } = useStore();
    return (
        <section aria-label="Chat" className="flex h-full min-h-0 flex-col">
            <div className="flex shrink-0 items-center pr-3">
                <ChatTabs className="min-w-0 flex-1" />
                <button
                    type="button"
                    aria-expanded={open}
                    onClick={() => setOpen(!open)}
                    className="flex h-7 shrink-0 items-center gap-2 rounded-lg px-2.5 text-[13px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
                    style={{ color: open ? g.text : g.soft, background: open ? g.press : undefined }}
                >
                    <Database size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                    From the Data tab
                </button>
            </div>
            <ChatThread />
            {open ? (
                <div className="mx-auto w-full max-w-[1080px] shrink-0 px-7 pb-2">
                    <div className="rounded-[14px] p-1.5" style={{ background: "rgba(255,255,255,0.025)", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.04)" }}>
                        <div className="flex items-center gap-3 px-2 pb-2 pt-1">
                            <span className="text-[13px] font-medium" style={{ color: g.text }}>
                                Eight things to send
                            </span>
                            <span className="truncate text-[12.5px] @max-[640px]:hidden" style={{ color: g.mute }}>
                                {composer.length ? `${composer.length} in the message` : "Hover one, then Send to agent"}
                            </span>
                            <span className="ml-auto flex items-center gap-2">
                                <span className="text-[12.5px] @max-[720px]:hidden" style={{ color: g.mute }}>
                                    Rows on
                                </span>
                                <RowsFromSwitch />
                                <IconButton label="Close the tray" icon={X} size={26} onClick={() => setOpen(false)} />
                            </span>
                        </div>
                        <ul className="grid grid-cols-2 gap-1.5 @min-[900px]:grid-cols-4">
                            {sourceIds.map((id) => (
                                <li key={id} className="min-w-0">
                                    <CardC id={id} />
                                </li>
                            ))}
                        </ul>
                    </div>
                </div>
            ) : null}
            <Composer />
        </section>
    );
}

// D. Store tree ----------------------------------------------------------------------------------------------------------------

function TreeItem({ id }: { id: SourceId }) {
    const { selected, select } = useStore();
    const source = useSource(id);
    const on = selected === id;
    const sent = useInComposer(id);
    const Icon = sourceIcon[id];
    return (
        <li>
            <button
                type="button"
                aria-current={on || undefined}
                data-source={id}
                onClick={() => select(id)}
                className={`flex h-[30px] w-full items-center gap-2 rounded-[7px] pl-7 pr-2 text-left text-[13px] transition-colors duration-100 ${on ? "" : "hover:bg-[var(--tint)]"}`}
                style={{ background: on ? "rgba(255,255,255,0.075)" : undefined, color: on ? g.text : g.soft }}
            >
                <Icon size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                <span className="min-w-0 flex-1 overflow-hidden whitespace-nowrap" style={fade}>
                    {short[id][0]}
                </span>
                {sent ? <Check size={12} strokeWidth={2.2} className="shrink-0" style={{ color: g.green }} aria-label="In the composer" /> : null}
                {source.connection.tag === "production" ? <span className="size-[6px] shrink-0 rounded-full" style={{ background: g.red }} aria-label="From Production" role="img" /> : null}
                <span className="shrink-0 text-[12px]" style={{ color: g.mute }}>
                    {short[id][1]}
                </span>
            </button>
        </li>
    );
}

function SourceHeader({ id, children }: { id: SourceId; children?: React.ReactNode }) {
    const source = useSource(id);
    return (
        <div className="flex shrink-0 items-center gap-3 px-6 pb-3 pt-4">
            <SourceGlyph id={id} size={34} />
            <div className="min-w-0 flex-1">
                <h2 className="truncate text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                    {source.title}
                </h2>
                <div className="mt-0.5">
                    <Where source={source} product />
                </div>
            </div>
            {children}
        </div>
    );
}

export function VariantD() {
    const { selected, rowsFrom } = useStore();
    const production = selected === "rows" && rowsFrom === "production";
    return (
        <div className="flex h-full min-h-0 flex-col @min-[1180px]:flex-row">
            <div className="flex min-h-0 min-w-0 flex-1 @max-[1179px]:h-[52%] @max-[1179px]:flex-none">
                <nav aria-label="Stores" className="flex w-[240px] shrink-0 flex-col @max-[700px]:w-[200px]">
                    <DataTab />
                    <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3 [scrollbar-width:thin]">
                        {tree.map((group) => {
                            const connection = conn(group.connection);
                            return (
                                <div key={group.store} className="mb-2.5">
                                    <div className="flex h-[30px] items-center gap-2 px-2 text-[13px]">
                                        <span className="size-[6px] shrink-0 rounded-full" style={{ background: tagColor[connection.tag] }} aria-label={connection.tag} role="img" />
                                        <span className="min-w-0 flex-1 truncate font-medium" style={{ color: g.text }}>
                                            {connection.name}
                                        </span>
                                        <span className="shrink-0 text-[12px]" style={{ color: g.mute }}>
                                            {group.store}
                                        </span>
                                    </div>
                                    <ul>
                                        {group.items.map((id) => (
                                            <TreeItem key={id} id={id} />
                                        ))}
                                    </ul>
                                </div>
                            );
                        })}
                    </div>
                </nav>
                <Rule stacked="w-px" />
                <ProductionFrame on={production} className="min-w-0 flex-1">
                    <section aria-label="The thing to send" className="flex h-full min-h-0 flex-col">
                        <SourceHeader id={selected}>
                            {selected === "rows" ? <RowsFromSwitch /> : null}
                            <SendControl id={selected} size="md" />
                        </SourceHeader>
                        <div className="@container min-h-0 flex-1 overflow-y-auto px-6 pb-6 pt-2 [scrollbar-width:thin]">
                            <div className="max-w-[880px]">
                                <SourceFull id={selected} />
                            </div>
                        </div>
                    </section>
                </ProductionFrame>
            </div>
            <Rule stacked="h-px @min-[1180px]:h-auto @min-[1180px]:w-px" />
            <ChatPanel className="min-h-0 flex-1 @min-[1180px]:w-[36%] @min-[1180px]:flex-none" />
        </div>
    );
}

// E. Breadcrumb, chat below ---------------------------------------------------------------------------------------------------------

function Crumb({ children }: { children: React.ReactNode }) {
    return (
        <>
            <ChevronRight size={13} strokeWidth={stroke} className="shrink-0" style={{ color: g.faint }} aria-hidden />
            <span className="min-w-0 truncate">{children}</span>
        </>
    );
}

function Breadcrumb() {
    const { selected, select } = useStore();
    const source = useSource(selected);
    const index = sourceIds.indexOf(selected);
    const step = (by: number) => select(sourceIds[(index + by + sourceIds.length) % sourceIds.length]);
    return (
        <nav aria-label="Where it is" className="flex h-11 shrink-0 items-center gap-2 pl-2 pr-3 text-[13px]" style={{ color: g.soft }}>
            <MenuButton
                label="Choose what to send"
                className="h-7 pl-2 pr-1.5"
                width={300}
                menu={(close) =>
                    tree.map((group) => (
                        <div key={group.store}>
                            <MenuLabel>{group.store}</MenuLabel>
                            {group.items.map((id) => (
                                <MenuItem
                                    key={id}
                                    selected={id === selected}
                                    hint={short[id][1]}
                                    onClick={() => {
                                        select(id);
                                        close();
                                    }}
                                >
                                    {short[id][0]}
                                </MenuItem>
                            ))}
                        </div>
                    ))
                }
            >
                <Database size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                <span style={{ color: g.text }}>{source.store}</span>
                <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            </MenuButton>
            <Crumb>
                <span className="inline-flex items-center gap-2">
                    {source.connection.name}
                    <TagMark tag={source.connection.tag} size="sm" />
                </span>
            </Crumb>
            {source.path.map((part, i) => (
                <Crumb key={i}>
                    <span className={i === source.path.length - 1 ? "" : mono} style={{ color: i === source.path.length - 1 ? g.text : undefined, fontSize: i === source.path.length - 1 ? undefined : 12.5 }}>
                        {part}
                    </span>
                </Crumb>
            ))}
            <span className="ml-auto flex shrink-0 items-center gap-1 pl-3">
                <span className="mr-1 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {index + 1} of {sourceIds.length}
                </span>
                <IconButton label="Previous" icon={ChevronLeft} onClick={() => step(-1)} />
                <IconButton label="Next" icon={ChevronRight} onClick={() => step(1)} />
            </span>
        </nav>
    );
}

/** The bar that floats over the data: the tag exactly as it will sit in the composer, its size, and the action. */
function SendBar() {
    const { selected } = useStore();
    const source = useSource(selected);
    return (
        // The data dissolves under the bar, so the bar never sits on a line of code it could be mistaken for.
        <div className="pointer-events-none absolute inset-x-0 bottom-0 z-30 flex justify-center px-4 pb-4 pt-12" style={{ background: `linear-gradient(to bottom, transparent, ${g.sheet} 60%)` }}>
            <div className="pointer-events-auto flex max-w-full items-center gap-3 rounded-[12px] py-1.5 pl-2 pr-1.5" style={{ background: "#2E2E2C", boxShadow: source.connection.tag === "production" ? `0 0 0 1px rgba(229,133,123,0.45), ${floatShadow}` : floatShadow }}>
                <AgentTagChip tag={source.tag} />
                <span className="shrink-0 text-[12px] @max-[560px]:hidden" style={{ color: g.mute }}>
                    <PayloadSize id={selected} />
                </span>
                {selected === "rows" ? <RowsFromSwitch /> : null}
                <SendControl id={selected} />
            </div>
        </div>
    );
}

/** The name of the thing in view, above it: the breadcrumb says where, this says what. */
function Title({ id }: { id: SourceId }) {
    const source = useSource(id);
    return (
        <div className="mb-5 flex items-baseline gap-3">
            <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                {source.title}
            </h2>
            <span className="text-[12.5px]" style={{ color: g.mute }}>
                {source.fact}
            </span>
        </div>
    );
}

export function VariantE() {
    const { selected, rowsFrom } = useStore();
    const production = selected === "rows" && rowsFrom === "production";
    return (
        <div className="flex h-full min-h-0 flex-col">
            <ProductionFrame on={production} className="min-h-0 flex-[1_1_0%]">
                <section aria-label="The thing to send" className="relative flex h-full min-h-0 flex-col">
                    <Breadcrumb />
                    <div className="@container min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                        <div className="mx-auto max-w-[920px] px-6 pb-28 pt-3">
                            <Title id={selected} />
                            <SourceFull id={selected} />
                        </div>
                    </div>
                    <SendBar />
                </section>
            </ProductionFrame>
            <Rule stacked="h-px" />
            <ChatPanel className="min-h-0 flex-[1.18_1_0%]" />
        </div>
    );
}
