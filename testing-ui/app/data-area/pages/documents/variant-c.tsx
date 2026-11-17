"use client";

// C. Columns: every store walked the way Firestore's console and Finder walk it. A column of stores, then the
// documents, then the document, then each nested object in its own column. Stages run left to right, each column
// with its output; DynamoDB reads as partition keys, then items, then attributes.

import { ChevronRight, Database, FileJson, Folder, Table2 } from "lucide-react";
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { connectionById, dynamoTable, firestore, mongoCollections } from "../../data";
import { Badge, Segmented, Switch, TagMark, Source, fmt, g, mono, stroke } from "../../kit";
import { code, getPath, indexesOf, shortId, type Doc, type DynamoItem } from "./logic";
import { AddStage, DocLine, DynamoForm, FirestoreColumns, FirestoreQuery, JsonText, JsonValue, LimitField, MoreRow, PlanWords, QueryField, QueryProblem, RemoveStage, ScanSheet, StageInput, driftsIn, dynamoSummary, folds, headTime, indexNote, readsWith, stageCount, useFields } from "./parts";
import { driftOf } from "./logic";
import { docKey, type DocsModel } from "./model";
import { DocumentsView, FindButton, Send, TextTabs } from "./views";

const rowClass = (on: boolean, h = "h-8") => `flex ${h} w-full items-center gap-2 rounded-[8px] px-2 text-left text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`;

function Column({ title, aside, width, children, label }: { title: React.ReactNode; aside?: React.ReactNode; width: number; children: React.ReactNode; label: string }) {
    return (
        <section aria-label={label} className="flex h-full shrink-0 flex-col" style={{ width, boxShadow: `inset -1px 0 0 ${g.line}` }}>
            <header className="flex h-10 shrink-0 items-center gap-2 px-3">
                <span className="min-w-0 truncate text-[12.5px] font-medium" style={{ color: g.text }}>
                    {title}
                </span>
                {aside ? (
                    <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {aside}
                    </span>
                ) : null}
            </header>
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-3 [scrollbar-width:thin]">{children}</div>
        </section>
    );
}

/** A row of columns that scrolls sideways and keeps the newest column in view. */
function Strip({ children, depth, className = "" }: { children: React.ReactNode; depth: number; className?: string }) {
    const ref = useRef<HTMLDivElement>(null);
    useLayoutEffect(() => {
        ref.current?.scrollTo({ left: ref.current.scrollWidth });
    }, [depth]);
    return (
        <div ref={ref} className={`flex min-h-0 min-w-0 flex-1 overflow-x-auto [scrollbar-width:thin] ${className}`}>
            {children}
            <div aria-hidden className="min-w-6 flex-1" />
        </div>
    );
}

export function VariantC({ model }: { model: DocsModel }) {
    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="flex h-12 shrink-0 items-center gap-3 px-4" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                <span className="text-[13.5px] font-medium">{model.connection.product}</span>
                <span className={`${mono} text-[12.5px]`} style={{ color: g.soft }}>
                    {model.connection.name}
                </span>
                <TagMark tag={model.connection.tag} size="sm" />
                <Source connection={model.connection} className="hidden min-w-0 truncate min-[1200px]:inline" />
                <Send model={model} className="ml-auto" />
            </header>
            <div className="flex min-h-0 flex-1">
                <Stores model={model} />
                <div className="flex min-w-0 flex-1 flex-col">{model.store === "mongo" ? <Mongo model={model} /> : model.store === "firestore" ? <Firestore model={model} /> : <Dynamo model={model} />}</div>
            </div>
            <ScanSheet model={model} />
        </div>
    );
}

function Stores({ model }: { model: DocsModel }) {
    const heading = (id: "mongo" | "firestore" | "dynamo", text: string) => (
        <div className="flex h-8 items-center gap-2 px-2 pt-2 text-[12px]" style={{ color: g.mute }}>
            <Database size={13} strokeWidth={stroke} aria-hidden />
            <span className="min-w-0 flex-1 truncate">{text}</span>
            <span aria-label={connectionById.get(id)?.tag} className="size-[6px] rounded-full" style={{ background: g.apricot }} />
        </div>
    );
    return (
        <Column title="Stores" width={236} label="Stores">
            {heading("mongo", "MongoDB, fitfight_raw")}
            {mongoCollections.map((collection) => {
                const on = model.store === "mongo" && model.collection === collection.name;
                return (
                    <button key={collection.name} type="button" aria-current={on || undefined} onClick={() => model.setCollection(collection.name)} className={rowClass(on, "h-[42px]")}>
                        <span className="min-w-0 flex-1">
                            <span className={`${mono} block truncate text-[12.5px]`}>{collection.name}</span>
                            <span className="block text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                                {fmt.int(collection.documents)}, {fmt.bytes(collection.bytes)}
                            </span>
                        </span>
                        <ChevronRight size={13} strokeWidth={stroke} style={{ color: on ? g.soft : g.faint }} aria-hidden />
                    </button>
                );
            })}
            {heading("firestore", "Firestore, fitfight-legacy")}
            {firestore.collections.map((collection) => {
                const on = model.store === "firestore" && model.fsPath[0] === collection.name;
                return (
                    <button
                        key={collection.name}
                        type="button"
                        aria-current={on || undefined}
                        onClick={() => {
                            model.setStore("firestore");
                            if (model.fsPath[0] !== collection.name) model.openFs([collection.name]);
                        }}
                        className={rowClass(on)}
                    >
                        <Folder size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                        <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`}>{collection.name}</span>
                        <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                            {fmt.int(collection.documents)}
                        </span>
                    </button>
                );
            })}
            {heading("dynamo", "DynamoDB, eu-west-3")}
            <button type="button" aria-current={model.store === "dynamo" || undefined} onClick={() => model.setStore("dynamo")} className={rowClass(model.store === "dynamo", "h-[42px]")}>
                <Table2 size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                <span className="min-w-0 flex-1">
                    <span className={`${mono} block truncate text-[12.5px]`}>{dynamoTable.name}</span>
                    <span className="block text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                        {fmt.int(dynamoTable.items)} items, keys {dynamoTable.partitionKey.name} and {dynamoTable.sortKey.name}
                    </span>
                </span>
            </button>
        </Column>
    );
}

// MongoDB -----------------------------------------------------------------------------------------------------------------

function Mongo({ model }: { model: DocsModel }) {
    return (
        <>
            <div className="flex h-11 shrink-0 items-center gap-3 pl-4 pr-3">
                <TextTabs model={model} size="sm" />
                {model.tab === "documents" ? (
                    <span className="ml-auto">
                        <Segmented size="sm" label="View as" value={model.view} onChange={model.setView} options={[{ id: "cards", label: "Columns" }, { id: "grid", label: "Grid" }, { id: "json", label: "JSON" }]} />
                    </span>
                ) : null}
            </div>
            {model.tab === "documents" ? <Documents model={model} /> : model.tab === "aggregation" ? <Lanes model={model} /> : <Indexes model={model} />}
        </>
    );
}

function Documents({ model }: { model: DocsModel }) {
    const fields = useFields(model.collection);
    const first = model.docs[0];
    useEffect(() => {
        if (!model.selected && first) model.setSelected(docKey(first, 0));
    }, [model, first]);
    const doc = model.result.docs.find((item, i) => docKey(item, i) === model.selected) ?? null;
    const [trail, setTrail] = useState<string[]>([]);
    useEffect(() => setTrail([]), [model.selected]);
    const field = "min-h-7 rounded-[8px] bg-white/[0.045]";
    return (
        <>
            <div className="shrink-0 px-4 pb-2.5">
                <div className="flex flex-wrap items-start gap-1.5">
                    <QueryField model={model} part="filter" mode="filter" label="Filter" placeholder='Filter: { "field": "value" }' className={`${field} min-w-[240px] flex-[3]`} padClass="px-2.5 py-[4px]" />
                    <QueryField model={model} part="sort" mode="sort" label="Sort" placeholder="Sort" className={`${field} min-w-[150px] flex-1`} padClass="px-2.5 py-[4px]" />
                    <QueryField model={model} part="project" mode="project" label="Fields" placeholder="Fields" className={`${field} min-w-[100px] flex-1`} padClass="px-2.5 py-[4px]" />
                    <LimitField model={model} className="!h-7 w-[64px]" />
                    <FindButton model={model} size="sm" />
                </div>
                <QueryProblem model={model} className="mt-1.5" />
            </div>
            {model.view !== "cards" ? (
                <div className="flex min-h-0 flex-1 flex-col" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                    <DocumentsView model={model} density="dense" toggle={false} />
                </div>
            ) : (
                <Strip depth={trail.length + (doc ? 1 : 0)} className="" >
                    <div className="flex h-full" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                        <Column
                            label="Documents"
                            title={
                                <span className="flex items-baseline gap-2 font-normal">
                                    <span className="font-medium tabular-nums">{fmt.int(model.result.matched)} documents</span>
                                    <PlanWords plan={model.result.plan} className="text-[12px]" />
                                </span>
                            }
                            width={312}
                        >
                            {model.docs.map((item, i) => {
                                const key = docKey(item, i);
                                const on = key === model.selected;
                                const time = headTime(item);
                                const drifts = driftsIn(item, fields);
                                const summary = Object.fromEntries(Object.entries(item).filter(([name, value]) => name !== "_id" && name !== time?.key && !folds(value)).slice(0, 3));
                                return (
                                    <button key={key} type="button" aria-current={on || undefined} onClick={() => model.setSelected(key)} className={`${rowClass(on, "h-auto")} flex-col !items-stretch !gap-0.5 py-2`}>
                                        <span className="flex items-center gap-2">
                                            <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>
                                                {typeof item._id === "object" && item._id && "$oid" in item._id ? shortId(String((item._id as { $oid: string }).$oid)) : JSON.stringify(item._id)}
                                            </span>
                                            {drifts.length ? <span aria-label="A field drifts" title={`${drifts.join(", ")}: not the type most documents have`} className="size-[6px] rounded-full" style={{ background: g.apricot }} /> : null}
                                            {time ? (
                                                <span className="ml-auto text-[12px] tabular-nums" style={{ color: g.mute }} title={time.iso}>
                                                    {fmt.local(time.iso)}
                                                </span>
                                            ) : null}
                                        </span>
                                        <span className="overflow-hidden whitespace-nowrap" style={{ maskImage: "linear-gradient(to right, #000 85%, transparent)", WebkitMaskImage: "linear-gradient(to right, #000 85%, transparent)" }}>
                                            <DocLine doc={summary} className="text-[12px]" />
                                        </span>
                                    </button>
                                );
                            })}
                            <MoreRow shown={model.docs.length} total={model.result.docs.length} onMore={model.loadMore} className="px-2" />
                        </Column>
                        {doc ? <Fields value={doc} title={docKey(doc, 0).length > 20 ? shortId(docKey(doc, 0)) : docKey(doc, 0)} prefix="" fields={fields} open={trail[0] ?? null} onOpen={(name) => setTrail(name ? [name] : [])} /> : null}
                        {doc
                            ? trail.map((name, depth) => {
                                  const path = trail.slice(0, depth + 1).join(".");
                                  const value = getPath(doc, path);
                                  return <Fields key={path} value={value as Doc} title={path} prefix={`${path}.`} fields={fields} open={trail[depth + 1] ?? null} onOpen={(next) => setTrail(next ? [...trail.slice(0, depth + 1), next] : trail.slice(0, depth + 1))} />;
                              })
                            : null}
                    </div>
                </Strip>
            )}
        </>
    );
}

/** A document or a nested object as a column: plain values in place, objects and lists open the next column. */
function Fields({ value, title, prefix, fields, open, onOpen }: { value: Doc; title: string; prefix: string; fields: ReturnType<typeof useFields>; open: string | null; onOpen: (name: string | null) => void }) {
    const entries = Object.entries(value ?? {});
    return (
        <Column label={title} title={<span className={mono}>{title}</span>} aside={`${entries.length} ${Array.isArray(value) ? "items" : "fields"}`} width={336}>
            {entries.map(([name, inner]) => {
                const folding = folds(inner);
                const on = open === name;
                const body = (
                    <>
                        <span className={`${mono} w-[42%] shrink-0 truncate text-[12.5px]`} style={{ color: code.key }} title={name}>
                            {name}
                        </span>
                        <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`}>{folding ? <span style={{ color: g.mute }}>{Array.isArray(inner) ? `[${(inner as unknown[]).length} items]` : `{${Object.keys(inner as Doc).length} fields}`}</span> : <JsonValue value={inner} drift={driftOf(fields, `${prefix}${name}`, inner)} />}</span>
                        {folding ? <ChevronRight size={13} strokeWidth={stroke} className="shrink-0" style={{ color: on ? g.soft : g.faint }} aria-hidden /> : null}
                    </>
                );
                return folding ? (
                    <button key={name} type="button" aria-expanded={on} onClick={() => onOpen(on ? null : name)} className={rowClass(on, "h-7")}>
                        {body}
                    </button>
                ) : (
                    <div key={name} className="flex h-7 items-center gap-2 px-2">
                        {body}
                    </div>
                );
            })}
        </Column>
    );
}

function Lanes({ model }: { model: DocsModel }) {
    return (
        <Strip depth={model.pipeline.length} className="" >
            <div className="flex h-full" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                <Column label="Source" title={model.collection} aside={fmt.int(model.total)} width={220}>
                    <p className="px-2 pt-1 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                        Every document of the collection goes into the first stage. Each column after it is one stage, with what it outputs.
                    </p>
                </Column>
                {model.pipeline.map((stage, i) => {
                    const out = model.outputs[i];
                    return (
                        <Column
                            key={stage.id}
                            label={`Stage ${i + 1}`}
                            width={330}
                            title={
                                <span className="flex items-center gap-2">
                                    <span className="tabular-nums" style={{ color: g.mute }}>
                                        {i + 1}
                                    </span>
                                    <span className={mono} style={{ color: stage.on ? code.op : g.mute }}>
                                        {stage.stage}
                                    </span>
                                </span>
                            }
                            aside={
                                <span className="flex items-center gap-1">
                                    <Switch on={stage.on} label={`Run ${stage.stage}`} onChange={(on) => model.editStages((list) => list.map((item) => (item.id === stage.id ? { ...item, on } : item)))} />
                                    <RemoveStage model={model} stage={stage} />
                                </span>
                            }
                        >
                            <StageInput model={model} stage={stage} className="mx-1.5 min-h-8 bg-white/[0.045]" padClass="px-2.5 py-[6px]" />
                            <p className="px-2.5 pb-1.5 pt-3 text-[12px] tabular-nums" style={{ color: out?.ok ? g.soft : g.apricot }}>
                                {out?.ok ? stageCount(out.count, out.off) : out?.error}
                            </p>
                            {out?.ok
                                ? out.preview.slice(0, 12).map((doc, j) => (
                                      <div key={j} className="mx-1.5 overflow-hidden whitespace-nowrap rounded-[7px] px-2 py-1.5 text-[12px]" style={{ opacity: out.off ? 0.5 : 1, maskImage: "linear-gradient(to right, #000 85%, transparent)", WebkitMaskImage: "linear-gradient(to right, #000 85%, transparent)" }}>
                                          <DocLine doc={doc} />
                                      </div>
                                  ))
                                : null}
                        </Column>
                    );
                })}
                <div className="flex shrink-0 items-start px-3 pt-2">
                    <AddStage model={model} />
                </div>
            </div>
        </Strip>
    );
}

function Indexes({ model }: { model: DocsModel }) {
    const indexes = indexesOf(model.collection);
    const [picked, setPicked] = useState(indexes[0]?.name ?? "");
    const index = indexes.find((item) => item.name === picked) ?? indexes[0];
    const max = Math.max(...indexes.map((item) => item.ops), 1);
    return (
        <Strip depth={1}>
            <div className="flex h-full" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                <Column label="Indexes" title="Indexes" aside={`uses since ${indexes[0]?.since}`} width={340}>
                    {indexes.map((item) => {
                        const unused = item.ops === 0;
                        return (
                            <button key={item.name} type="button" aria-current={item.name === index?.name || undefined} onClick={() => setPicked(item.name)} className={rowClass(item.name === index?.name, "h-[46px]")}>
                                <span className="min-w-0 flex-1">
                                    <span className={`${mono} block truncate text-[12.5px]`} style={{ color: unused ? g.apricot : g.text }}>
                                        {item.name}
                                    </span>
                                    <span className="mt-1 block h-[4px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.06)" }}>
                                        <span className="block h-full rounded-full" style={{ width: `${(item.ops / max) * 100}%`, background: g.soft }} />
                                    </span>
                                </span>
                                <span className="w-[54px] shrink-0 text-right text-[12px] tabular-nums" style={{ color: unused ? g.apricot : g.mute }}>
                                    {unused ? "never" : fmt.int(item.ops)}
                                </span>
                            </button>
                        );
                    })}
                </Column>
                {index ? (
                    <Column label={index.name} title={<span className={mono}>{index.name}</span>} width={380}>
                        <div className="space-y-4 px-2 pt-1">
                            <div className={`${mono} text-[12.5px]`}>
                                <JsonText text={index.keys} />
                            </div>
                            <div>
                                <div className="text-[22px] font-medium tabular-nums tracking-[-0.01em]" style={{ color: index.ops ? g.text : g.apricot }}>
                                    {index.ops ? fmt.int(index.ops) : "Never used"}
                                </div>
                                <div className="text-[12.5px]" style={{ color: g.mute }}>
                                    {index.ops ? `uses since ${index.since}, when the server last started` : `since ${index.since}, when the server last started`}
                                </div>
                            </div>
                            <div className="text-[12.5px]" style={{ color: g.soft }}>
                                {fmt.bytes(index.bytes)} on disk
                            </div>
                            {index.ops === 0 ? (
                                <p className="flex items-start gap-2 text-[12.5px] leading-[1.55]" style={{ color: g.apricot }}>
                                    <Badge tone="orange">Unused</Badge>
                                    <span>{indexNote(index)}</span>
                                </p>
                            ) : null}
                            <p className="text-[12px] leading-[1.55]" style={{ color: g.mute }}>
                                {readsWith("mongo").text}
                            </p>
                        </div>
                    </Column>
                ) : null}
            </div>
        </Strip>
    );
}

// Firestore and DynamoDB ------------------------------------------------------------------------------------------------------

function Firestore({ model }: { model: DocsModel }) {
    return (
        <>
            <div className="shrink-0 space-y-2 px-4 py-2.5" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                <FirestoreQuery model={model} />
                <p className="flex items-center gap-2 text-[12px]" style={{ color: g.soft }}>
                    <Badge tone="orange">Admin key</Badge>
                    <span className="min-w-0 truncate" title={readsWith("firestore").text}>
                        {readsWith("firestore").text}
                    </span>
                </p>
            </div>
            <FirestoreColumns model={model} showRoot={false} width={260} docWidth={340} className="min-h-0 flex-1" />
        </>
    );
}

function Dynamo({ model }: { model: DocsModel }) {
    const groups = useMemo(() => {
        const map = new Map<string, DynamoItem[]>();
        for (const item of model.dynamoResult.items) map.set(item.user_id, [...(map.get(item.user_id) ?? []), item]);
        return [...map.entries()];
    }, [model.dynamoResult]);
    const [user, setUser] = useState<string | null>(null);
    const current = groups.find(([key]) => key === user) ?? groups[0];
    const items = current?.[1] ?? [];
    const item = items.find((entry) => `${entry.user_id}/${entry.device_id}` === model.dynamoSelected) ?? items[0];
    return (
        <>
            <div className="shrink-0 px-4 pb-3 pt-1" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                <DynamoForm model={model} />
                <p className="mt-2.5 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    <span style={{ color: g.text }}>{dynamoSummary(model)}</span>. {readsWith("dynamo").text}
                </p>
            </div>
            <Strip depth={item ? 3 : 2}>
                <Column label="Partition keys" title={dynamoTable.partitionKey.name} aside={fmt.int(groups.length)} width={320}>
                    {groups.slice(0, model.dynamoShown).map(([key, list]) => (
                        <button key={key} type="button" aria-current={key === current?.[0] || undefined} onClick={() => setUser(key)} className={rowClass(key === current?.[0])}>
                            <span className={`${mono} min-w-0 flex-1 truncate text-[12px]`} style={{ color: code.str }}>
                                {key}
                            </span>
                            <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                                {list.length}
                            </span>
                        </button>
                    ))}
                    {groups.length > model.dynamoShown ? (
                        <button type="button" onClick={() => model.setDynamoShown(model.dynamoShown + 40)} className={`${rowClass(false)} text-[12.5px]`} style={{ color: g.soft }}>
                            Load more
                            <span className="ml-auto tabular-nums" style={{ color: g.mute }}>
                                {fmt.int(model.dynamoShown)} of {fmt.int(groups.length)}
                            </span>
                        </button>
                    ) : null}
                    {!groups.length ? (
                        <p className="px-2 py-3 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                            No item has this key. A partition key must match exactly.
                        </p>
                    ) : null}
                </Column>
                {current ? (
                    <Column label="Items" title={dynamoTable.sortKey.name} aside={`${items.length} ${items.length === 1 ? "item" : "items"}`} width={260}>
                        {items.map((entry) => {
                            const key = `${entry.user_id}/${entry.device_id}`;
                            return (
                                <button key={key} type="button" aria-current={entry === item || undefined} onClick={() => model.setDynamoSelected(key)} className={rowClass(entry === item)}>
                                    <FileJson size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                                    <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`}>{entry.device_id}</span>
                                    {entry.platform ? (
                                        <span className="text-[12px]" style={{ color: g.mute }}>
                                            {entry.platform}
                                        </span>
                                    ) : null}
                                </button>
                            );
                        })}
                    </Column>
                ) : null}
                {item ? (
                    <Column label="Attributes" title="Attributes" aside={`${Object.keys(item).length}`} width={420}>
                        {Object.entries(item).map(([name, value]) => (
                            <div key={name} className="flex min-h-7 items-start gap-2 px-2 py-1">
                                <span className={`${mono} w-[34%] shrink-0 truncate text-[12.5px]`} style={{ color: code.key }}>
                                    {name}
                                </span>
                                <span className={`${mono} min-w-0 flex-1 break-all text-[12.5px]`} style={{ color: name === "invalid_since" ? g.red : code.str }} title={name.endsWith("_at") || name === "invalid_since" ? `${fmt.local(value)} in Paris` : undefined}>
                                    &quot;{value}&quot;
                                </span>
                                <span className={`${mono} text-[11.5px]`} style={{ color: g.faint }}>
                                    S
                                </span>
                            </div>
                        ))}
                    </Column>
                ) : null}
            </Strip>
        </>
    );
}
