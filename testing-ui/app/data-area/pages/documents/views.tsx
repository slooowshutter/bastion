"use client";

// Pieces the variants share above the parts: the tabs, the switch of the three views, the documents in the view
// chosen, the result line, Find, and the header of each store.

import { useMemo } from "react";
import { dynamoTable, firestore } from "../../data";
import { Badge, Button, Segmented, SendToAgent, Source, TagMark, fmt, g, mono, useDataNav } from "../../kit";
import { gridFields } from "./logic";
import { DocCard, DocGrid, MoreRow, PlanWords, RawJson, readsWith, tagOf, useFields } from "./parts";
import { type DocsModel, type Tab, type View, docKey } from "./model";

export const tabs: { id: Tab; label: string }[] = [
    { id: "documents", label: "Documents" },
    { id: "aggregation", label: "Aggregation" },
    { id: "indexes", label: "Indexes" },
];

/** Text tabs: the open one in full white with a short bar under it. Schema opens the sibling page (13). */
export function TextTabs({ model, schema = true, size = "md", className = "" }: { model: DocsModel; schema?: boolean; size?: "sm" | "md"; className?: string }) {
    const nav = useDataNav();
    const item = size === "md" ? "h-9 px-1 text-[13px]" : "h-8 px-0.5 text-[12.5px]";
    return (
        <div role="tablist" aria-label="Collection" className={`flex items-center ${size === "md" ? "gap-5" : "gap-4"} ${className}`}>
            {tabs.map((tab) => {
                const on = model.tab === tab.id;
                return (
                    <button key={tab.id} type="button" role="tab" aria-selected={on} onClick={() => model.setTab(tab.id)} className={`relative ${item} transition-colors duration-150 ${on ? "font-medium text-[var(--text)]" : "text-[var(--mute)] hover:text-[var(--text)]"}`}>
                        {tab.label}
                        {on ? <span aria-hidden className="absolute inset-x-1 bottom-0 h-[2px] rounded-full" style={{ background: g.text }} /> : null}
                    </button>
                );
            })}
            {schema && model.collection === "strava_webhooks_raw" ? (
                <button type="button" onClick={() => nav.open("documents-shape")} className={`${item} text-[var(--mute)] transition-colors duration-150 hover:text-[var(--text)]`} title="The shape of the collection: every field, its types and its values">
                    Schema
                </button>
            ) : null}
        </div>
    );
}

export function ViewSwitch({ model, size = "sm" }: { model: DocsModel; size?: "sm" | "md" }) {
    return <Segmented size={size} label="View as" value={model.view} onChange={(view: View) => model.setView(view)} options={[{ id: "cards", label: "Cards" }, { id: "grid", label: "Grid" }, { id: "json", label: "JSON" }]} />;
}

export function FindButton({ model, size = "md" }: { model: DocsModel; size?: "sm" | "md" }) {
    return (
        <Button tone={model.dirty ? "primary" : "quiet"} size={size} onClick={() => model.run()}>
            Find
        </Button>
    );
}

/** "259 documents, 2 ms" and the plan in two words. */
export function ResultCount({ model, plan = true, className = "" }: { model: DocsModel; plan?: boolean; className?: string }) {
    const { matched, docs, ms } = model.result;
    const limited = docs.length < matched;
    return (
        <span className={`flex min-w-0 items-baseline gap-3 text-[12.5px] ${className}`}>
            <span className="shrink-0 tabular-nums" style={{ color: g.text }}>
                {limited ? `${fmt.int(docs.length)} of ${fmt.int(matched)}` : fmt.int(matched)} {matched === 1 ? "document" : "documents"}
            </span>
            <span className="shrink-0 tabular-nums" style={{ color: g.mute }}>
                {fmt.ms(ms)}
            </span>
            {plan ? <PlanWords plan={model.result.plan} className="min-w-0 truncate" /> : null}
        </span>
    );
}

/** The documents, in the view chosen: cards, the grid, or raw JSON. 200 at a time, more as it scrolls. */
export function DocumentsView({ model, density = "calm", board = false, padClass = "px-6", top = 5, toggle = true }: { model: DocsModel; density?: "calm" | "dense"; board?: boolean; padClass?: string; top?: number; /** A second click unselects; off where something always shows the selection. */ toggle?: boolean }) {
    const fields = useFields(model.collection);
    const columns = useMemo(() => gridFields(model.collection), [model.collection]);
    const total = model.result.docs.length;
    const select = (key: string) => model.setSelected(toggle && model.selected === key ? null : key);
    if (model.view === "grid")
        return (
            <DocGrid
                docs={model.docs}
                fields={fields}
                columns={columns}
                selected={model.selected}
                onSelect={select}
                nested={model.nested}
                setNested={model.setNested}
                onMore={model.loadMore}
                density={density}
                className="min-h-0 flex-1"
                footer={<MoreRow shown={model.docs.length} total={total} onMore={model.loadMore} className="pl-[64px]" />}
            />
        );
    if (model.view === "json") return <RawJson docs={model.docs} fields={fields} onMore={model.loadMore} more={model.docs.length < total} className="min-h-0 flex-1" />;
    return (
        <div className={`min-h-0 flex-1 overflow-y-auto pb-2 [scrollbar-width:thin] ${padClass}`}>
            <div className={board ? "columns-[300px] gap-3 [&>*]:mb-3 [&>*]:break-inside-avoid" : density === "calm" ? "space-y-2.5" : "space-y-1.5"}>
                {model.docs.map((doc, i) => (
                    <DocCard key={docKey(doc, i)} doc={doc} index={i} fields={fields} selected={model.selected === docKey(doc, i)} onSelect={select} density={density} top={top} />
                ))}
            </div>
            {!total ? <p className="py-10 text-center text-[13px]" style={{ color: g.mute }}>No document matches this filter.</p> : <MoreRow shown={model.docs.length} total={total} onMore={model.loadMore} />}
        </div>
    );
}

export function Send({ model, className = "", tone = "quiet" }: { model: DocsModel; className?: string; tone?: "quiet" | "ghost" }) {
    return <SendToAgent tagOf={() => tagOf(model)} production={model.connection.tag === "production"} className={className} tone={tone} />;
}

/** The title block of a store: its name, what it holds, its tag and where it came from. */
export function StoreTitle({ model, size = "md", source = true }: { model: DocsModel; size?: "sm" | "md"; source?: boolean }) {
    const title = model.store === "mongo" ? model.collection : model.store === "firestore" ? "fitfight-legacy" : dynamoTable.name;
    const facts = model.store === "mongo" ? `${fmt.int(model.info.documents)} documents, ${fmt.bytes(model.info.bytes)}` : model.store === "firestore" ? `${firestore.collections.length} collections, Native mode` : `${fmt.int(dynamoTable.items)} items, ${fmt.bytes(dynamoTable.bytes)}, ${dynamoTable.capacity.toLowerCase()}`;
    return (
        <div className="min-w-0">
            <h2 className={`${mono} truncate ${size === "md" ? "text-[15px]" : "text-[13.5px]"} font-medium tracking-[-0.01em]`} style={{ color: g.text }}>
                {title}
            </h2>
            <div className="mt-1 flex min-w-0 items-center gap-3 text-[12.5px]" style={{ color: g.mute }}>
                <span className="shrink-0 tabular-nums">{facts}</span>
                <TagMark tag={model.connection.tag} size="sm" />
                {source ? <Source connection={model.connection} className="min-w-0 truncate" /> : null}
            </div>
        </div>
    );
}

/** The Firestore admin key note: it skips the security rules, and the screen says so (12.8.2). */
export function AdminKeyNote({ compact = false }: { compact?: boolean }) {
    const note = readsWith("firestore");
    return (
        <p className={`flex items-start gap-2 text-[12.5px] leading-[1.5] ${compact ? "" : "max-w-[78ch]"}`} style={{ color: g.soft }}>
            <Badge tone="orange" className="mt-[-1px]">
                Admin key
            </Badge>
            <span>{note.text}</span>
        </p>
    );
}

export function DynamoKeys() {
    return (
        <span className="flex flex-wrap items-center gap-x-3 gap-y-1 text-[12.5px]" style={{ color: g.mute }}>
            <span>
                <span className={mono} style={{ color: g.soft }}>
                    {dynamoTable.partitionKey.name}
                </span>{" "}
                partition key
            </span>
            <span>
                <span className={mono} style={{ color: g.soft }}>
                    {dynamoTable.sortKey.name}
                </span>{" "}
                sort key
            </span>
            <span>
                index{" "}
                <span className={mono} style={{ color: g.soft }}>
                    {dynamoTable.indexes[0].name}
                </span>
            </span>
        </span>
    );
}
