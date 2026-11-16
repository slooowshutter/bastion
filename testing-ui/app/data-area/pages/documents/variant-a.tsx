"use client";

// A. Tree and cards: every store in a tree on the left, the collection read as calm cards, a nested object
// unfolding where it sits. The pipeline reads down the page, each stage with its preview under it (as Compass).

import { ChevronRight, Database, FileJson, Folder, KeyRound, Table2 } from "lucide-react";
import { connectionById, dynamoTable, firestore, mongoCollections } from "../../data";
import { Button, Meter, Switch, TagMark, fmt, g, mono, stroke } from "../../kit";
import { JsonText, AddStage, DocCard, DynamoForm, DynamoItems, FirestoreColumns, FirestoreQuery, LimitField, PlanFacts, QueryField, QueryProblem, RemoveStage, ScanSheet, StageInput, dynamoSummary, indexNote, readsWith, stageCount, useFields } from "./parts";
import { indexesOf } from "./logic";
import { docKey, type DocsModel } from "./model";
import { AdminKeyNote, DocumentsView, DynamoKeys, FindButton, ResultCount, Send, StoreTitle, TextTabs, ViewSwitch } from "./views";

export function VariantA({ model }: { model: DocsModel }) {
    return (
        <div className="flex h-full min-h-0">
            <Tree model={model} />
            <main className="flex min-w-0 flex-1 flex-col">
                {model.store === "mongo" ? <Mongo model={model} /> : model.store === "firestore" ? <Firestore model={model} /> : <Dynamo model={model} />}
            </main>
            <ScanSheet model={model} />
        </div>
    );
}

// The tree --------------------------------------------------------------------------------------------------------------

function Tree({ model }: { model: DocsModel }) {
    const group = (id: "mongo" | "firestore" | "dynamo", title: string, children: React.ReactNode) => {
        const connection = connectionById.get(id);
        return (
            <section className="mt-5 first:mt-1" aria-label={title}>
                <div className="flex h-7 items-center gap-2 px-3 text-[12.5px]" style={{ color: g.mute }}>
                    <span className="min-w-0 flex-1 truncate">{title}</span>
                    {connection ? <TagMark tag={connection.tag} size="sm" /> : null}
                </div>
                {children}
            </section>
        );
    };
    const row = (on: boolean) => `flex w-full items-center gap-2 rounded-[10px] text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`;
    return (
        <nav aria-label="Stores" className="w-[256px] shrink-0 overflow-y-auto px-2 pb-4 pt-3 [scrollbar-width:thin]" style={{ background: "rgba(0,0,0,0.14)" }}>
            {group(
                "mongo",
                "MongoDB Atlas",
                <>
                    <div className="flex h-7 items-center gap-1.5 px-3 text-[13px]" style={{ color: g.soft }}>
                        <ChevronRight size={13} strokeWidth={stroke} className="rotate-90" style={{ color: g.faint }} aria-hidden />
                        <Database size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                        fitfight_raw
                    </div>
                    {mongoCollections.map((collection) => {
                        const on = model.store === "mongo" && model.collection === collection.name;
                        return (
                            <button key={collection.name} type="button" aria-current={on || undefined} onClick={() => model.setCollection(collection.name)} className={`${row(on)} h-[46px] pl-[34px] pr-3`}>
                                <span className="min-w-0 flex-1">
                                    <span className={`${mono} block truncate text-[12.5px]`} style={{ color: on ? g.text : g.soft }}>
                                        {collection.name}
                                    </span>
                                    <span className="block text-[12px] tabular-nums" style={{ color: g.mute }}>
                                        {fmt.int(collection.documents)} documents, {fmt.bytes(collection.bytes)}
                                    </span>
                                </span>
                            </button>
                        );
                    })}
                </>,
            )}
            {group(
                "firestore",
                "Firestore",
                <>
                    <div className="flex h-7 items-center gap-1.5 px-3 text-[13px]" style={{ color: g.soft }}>
                        <ChevronRight size={13} strokeWidth={stroke} className="rotate-90" style={{ color: g.faint }} aria-hidden />
                        <Database size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                        fitfight-legacy
                    </div>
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
                                className={`${row(on)} h-8 pl-[34px] pr-3`}
                            >
                                <Folder size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                                <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`} style={{ color: on ? g.text : g.soft }}>
                                    {collection.name}
                                </span>
                                <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                                    {fmt.int(collection.documents)}
                                </span>
                            </button>
                        );
                    })}
                </>,
            )}
            {group(
                "dynamo",
                "DynamoDB",
                <>
                    <button
                        type="button"
                        aria-current={(model.store === "dynamo" && model.dynamoRead.index === "table") || undefined}
                        onClick={() => {
                            model.setStore("dynamo");
                            if (model.dynamoRead.index !== "table") model.setDynamoRead({ ...model.dynamoRead, index: "table", key: "", sortOp: "any", sortValue: "" });
                        }}
                        className={`${row(model.store === "dynamo" && model.dynamoRead.index === "table")} h-[46px] px-3`}
                    >
                        <Table2 size={14} strokeWidth={stroke} className="shrink-0 self-start mt-[7px]" style={{ color: g.mute }} aria-hidden />
                        <span className="min-w-0 flex-1">
                            <span className={`${mono} block truncate text-[12.5px]`} style={{ color: model.store === "dynamo" ? g.text : g.soft }}>
                                {dynamoTable.name}
                            </span>
                            <span className="block text-[12px] tabular-nums" style={{ color: g.mute }}>
                                {fmt.int(dynamoTable.items)} items, {fmt.bytes(dynamoTable.bytes)}
                            </span>
                        </span>
                    </button>
                    <div className="space-y-0.5 py-1 pl-[34px] pr-3 text-[12px]" style={{ color: g.mute }}>
                        <div className="flex h-6 items-center gap-2">
                            <KeyRound size={12} strokeWidth={stroke} aria-hidden />
                            <span className={mono} style={{ color: g.soft }}>
                                {dynamoTable.partitionKey.name}
                            </span>
                            <span className={mono} style={{ color: g.soft }}>
                                {dynamoTable.sortKey.name}
                            </span>
                        </div>
                        {dynamoTable.indexes.map((index) => (
                            <button
                                key={index.name}
                                type="button"
                                onClick={() => {
                                    model.setStore("dynamo");
                                    model.setDynamoRead({ index: "by-token", key: "", sortOp: "any", sortValue: "" });
                                }}
                                className={`-ml-2 flex h-6 w-[calc(100%+8px)] items-center gap-2 rounded-[7px] px-2 text-left transition-colors duration-150 ${model.store === "dynamo" && model.dynamoRead.index === "by-token" ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                            >
                                <FileJson size={12} strokeWidth={stroke} aria-hidden />
                                <span className={mono} style={{ color: g.soft }}>
                                    {index.name}
                                </span>
                                <span>index, keys only</span>
                            </button>
                        ))}
                    </div>
                </>,
            )}
        </nav>
    );
}

// MongoDB -----------------------------------------------------------------------------------------------------------

function Mongo({ model }: { model: DocsModel }) {
    return (
        <>
            <header className="flex shrink-0 items-start gap-4 px-6 pt-4">
                <StoreTitle model={model} />
                <Send model={model} className="ml-auto mt-0.5" />
            </header>
            <TextTabs model={model} className="mt-2 shrink-0 px-5" />
            <div className="mx-6 shrink-0" style={{ boxShadow: `inset 0 -1px 0 ${g.line}`, height: 1 }} />
            {model.tab === "documents" ? <Documents model={model} /> : model.tab === "aggregation" ? <Pipeline model={model} /> : <Indexes model={model} />}
        </>
    );
}

function Documents({ model }: { model: DocsModel }) {
    return (
        <>
            <div className="shrink-0 px-6 pt-4">
                <div className="rounded-[12px] p-1.5" style={{ background: "rgba(255,255,255,0.035)" }}>
                    <div className="flex items-start gap-2">
                        <span className="w-[52px] shrink-0 pl-2.5 pt-[7px] text-[12.5px]" style={{ color: g.mute }}>
                            Filter
                        </span>
                        <QueryField model={model} part="filter" mode="filter" label="Filter" placeholder='{ "field": "value" }' className="min-h-8 flex-1" />
                        <FindButton model={model} />
                    </div>
                    <div className="mt-1 flex flex-wrap items-start gap-x-2 gap-y-1">
                        <span className="w-[52px] shrink-0 pl-2.5 pt-[7px] text-[12.5px]" style={{ color: g.mute }}>
                            Sort
                        </span>
                        <QueryField model={model} part="sort" mode="sort" label="Sort" placeholder='{ "received_at": -1 }' className="min-h-8 min-w-[180px] flex-1" />
                        <span className="shrink-0 pl-1 pt-[7px] text-[12.5px]" style={{ color: g.mute }}>
                            Fields
                        </span>
                        <QueryField model={model} part="project" mode="project" label="Fields" placeholder="All fields" className="min-h-8 min-w-[140px] flex-1" />
                        <span className="shrink-0 pl-1 pt-[7px] text-[12.5px]" style={{ color: g.mute }}>
                            Limit
                        </span>
                        <LimitField model={model} className="w-[72px] !bg-transparent" />
                    </div>
                </div>
                <QueryProblem model={model} className="mt-2 px-1" />
                <div className="mt-3 flex items-center gap-3">
                    <ResultCount model={model} />
                    <Button tone="ghost" size="sm" aria-expanded={model.explaining} className="ml-auto" onClick={() => model.setExplaining(!model.explaining)}>
                        {model.explaining ? "Hide the plan" : "Explain"}
                    </Button>
                    <ViewSwitch model={model} />
                </div>
                {model.explaining ? (
                    <div className="mt-2.5 max-w-[620px] rounded-[12px] px-4 py-3" style={{ background: "rgba(255,255,255,0.035)" }}>
                        <PlanFacts plan={model.result.plan} total={model.total} />
                    </div>
                ) : null}
            </div>
            <div className={`mt-3 flex min-h-0 flex-1 flex-col ${model.view === "cards" ? "" : "mx-3 mb-3 overflow-hidden rounded-[12px]"}`} style={model.view === "cards" ? undefined : { background: "rgba(0,0,0,0.12)" }}>
                <DocumentsView model={model} />
            </div>
        </>
    );
}

function Pipeline({ model }: { model: DocsModel }) {
    const fields = useFields(model.collection);
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-6 pb-8 pt-5 [scrollbar-width:thin]">
            {model.pipeline.length === 0 ? (
                <div className="max-w-[52ch] py-10">
                    <p className="text-[14px] font-medium">No stage yet</p>
                    <p className="mt-1.5 text-[13px] leading-[1.55]" style={{ color: g.mute }}>
                        A pipeline runs its stages one after the other, and each stage shows what it outputs. Start with a <span className={mono}>$match</span> to keep the documents you want.
                    </p>
                </div>
            ) : null}
            <ol className="space-y-0">
                {model.pipeline.map((stage, i) => {
                    const out = model.outputs[i];
                    return (
                        <li key={stage.id} className="relative pb-6 pl-9">
                            {i < model.pipeline.length - 1 ? <span aria-hidden className="absolute bottom-0 left-[11px] top-[30px] w-px" style={{ background: g.line }} /> : null}
                            <span aria-hidden className="absolute left-0 top-[4px] flex size-6 items-center justify-center rounded-full text-[12px] tabular-nums" style={{ background: stage.on ? "rgba(255,255,255,0.08)" : "transparent", boxShadow: stage.on ? undefined : `inset 0 0 0 1px ${g.line}`, color: g.soft }}>
                                {i + 1}
                            </span>
                            <div className="group flex h-8 items-center gap-3">
                                <span className={`${mono} text-[13px] font-medium`} style={{ color: stage.on ? "#CB7676" : g.mute }}>
                                    {stage.stage}
                                </span>
                                <Switch on={stage.on} label={`Run ${stage.stage}`} onChange={(on) => model.editStages((list) => list.map((item) => (item.id === stage.id ? { ...item, on } : item)))} />
                                <span className="text-[12.5px] tabular-nums" style={{ color: out?.ok ? g.soft : g.apricot }}>
                                    {out?.ok ? stageCount(out.count, out.off) : out?.error}
                                </span>
                                {out?.ok && !out.off ? (
                                    <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                                        {fmt.ms(out.ms)}
                                    </span>
                                ) : null}
                                <span className="ml-auto opacity-0 transition-opacity duration-150 focus-within:opacity-100 group-hover:opacity-100">
                                    <RemoveStage model={model} stage={stage} />
                                </span>
                            </div>
                            <StageInput model={model} stage={stage} className="mt-1.5 min-h-8 max-w-[820px]" textClass="text-[12.5px] leading-[20px]" padClass="px-3 py-[6px]" />
                            {out?.ok && out.preview.length ? (
                                <div className="mt-3 grid gap-2.5 [grid-template-columns:repeat(auto-fill,minmax(280px,1fr))]" style={{ opacity: out.off ? 0.5 : 1 }}>
                                    {out.preview.slice(0, 3).map((doc, j) => (
                                        <DocCard key={docKey(doc, j)} doc={doc} index={j} fields={fields} selected={false} onSelect={() => undefined} density="dense" top={3} />
                                    ))}
                                </div>
                            ) : null}
                        </li>
                    );
                })}
            </ol>
            <div className="pl-7">
                <AddStage model={model} />
            </div>
        </div>
    );
}

function Indexes({ model }: { model: DocsModel }) {
    const indexes = indexesOf(model.collection);
    const max = Math.max(...indexes.map((index) => index.ops), 1);
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-6 pb-8 pt-4 [scrollbar-width:thin]">
            <ul className="max-w-[860px]">
                {indexes.map((index) => {
                    const unused = index.ops === 0;
                    return (
                        <li key={index.name} className="grid grid-cols-[minmax(0,1fr)_minmax(160px,240px)] items-center gap-x-8 gap-y-1 py-3.5" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                            <span className={`${mono} truncate text-[13px] font-medium`} style={{ color: unused ? g.apricot : g.text }}>
                                {index.name}
                            </span>
                            <Meter value={index.ops / max} color={g.soft} className="h-[5px]" />
                            <span className={`${mono} truncate text-[12.5px]`}>
                                <JsonText text={index.keys} />
                                <span className="ml-3 font-system text-[12px]" style={{ color: g.mute }}>
                                    {fmt.bytes(index.bytes)}
                                </span>
                            </span>
                            <span className="text-[12.5px] tabular-nums" style={{ color: unused ? g.apricot : g.mute }}>
                                {unused ? "Never used" : indexNote(index)}
                            </span>
                            {unused ? (
                                <span className="col-span-2 text-[12.5px] leading-[1.5]" style={{ color: g.apricot }}>
                                    {indexNote(index)}
                                </span>
                            ) : null}
                        </li>
                    );
                })}
            </ul>
            <p className="mt-4 max-w-[70ch] text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                Uses are counted by the server since it last started, on {indexes[0]?.since}. {readsWith("mongo").text}
            </p>
        </div>
    );
}

// Firestore and DynamoDB -------------------------------------------------------------------------------------------------

function Firestore({ model }: { model: DocsModel }) {
    return (
        <>
            <header className="flex shrink-0 items-start gap-4 px-6 pt-4">
                <StoreTitle model={model} />
                <Send model={model} className="ml-auto mt-0.5" />
            </header>
            <div className="shrink-0 px-6 pt-3">
                <AdminKeyNote />
            </div>
            <div className="mx-6 mt-4 shrink-0 rounded-[12px] px-3 py-2" style={{ background: "rgba(255,255,255,0.035)" }}>
                <FirestoreQuery model={model} />
            </div>
            <FirestoreColumns model={model} showRoot={false} className="mt-3 min-h-0 flex-1 px-3" />
        </>
    );
}

function Dynamo({ model }: { model: DocsModel }) {
    return (
        <>
            <header className="flex shrink-0 items-start gap-4 px-6 pt-4">
                <StoreTitle model={model} />
                <Send model={model} className="ml-auto mt-0.5" />
            </header>
            <div className="shrink-0 px-6 pt-2.5">
                <DynamoKeys />
            </div>
            <div className="mx-6 mt-4 shrink-0 rounded-[12px] px-4 py-3" style={{ background: "rgba(255,255,255,0.035)" }}>
                <DynamoForm model={model} />
            </div>
            <div className="flex shrink-0 items-center gap-3 px-6 pb-1 pt-4 text-[12.5px]">
                <span className="tabular-nums" style={{ color: g.text }}>
                    {dynamoSummary(model)}
                </span>
                <span style={{ color: g.mute }}>{readsWith("dynamo").text}</span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto px-3 pb-4 [scrollbar-width:thin]">
                <DynamoItems model={model} />
            </div>
        </>
    );
}

