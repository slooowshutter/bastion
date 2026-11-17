"use client";

// B. Workbench: a breadcrumb instead of a tree, the dense grid first, the query on one line, and an inspector on
// the right that always shows the selected document and how the query ran. Stages are a list beside the output
// of the one picked.

import { ChevronDown, Copy } from "lucide-react";
import { useEffect, useMemo } from "react";
import { dynamoTable, firestore, mongoCollections } from "../../data";
import { Badge, IconButton, MenuButton, MenuItem, MenuLabel, Segmented, Source, Switch, TagMark, fmt, g, mono, say, stroke, useDataNav } from "../../kit";
import { ejson, indexesOf, typeOf, type Doc, type FieldInfo } from "./logic";
import { AddStage, DocGrid, DynamoForm, DynamoItems, FirestoreColumns, FirestoreQuery, JsonText, JsonTree, LimitField, PlanFacts, QueryField, QueryProblem, RemoveStage, ScanSheet, StageInput, dynamoSummary, indexNote, readsWith, stageCount, stores, useFields } from "./parts";
import { docKey, type DocsModel, type Store } from "./model";
import { DocumentsView, FindButton, ResultCount, Send, tabs } from "./views";

export function VariantB({ model }: { model: DocsModel }) {
    // The inspector is never empty: with nothing picked, it reads the first document.
    const first = model.docs[0];
    useEffect(() => {
        if (model.store === "mongo" && model.tab === "documents" && !model.selected && first) model.setSelected(docKey(first, 0));
    }, [model, first]);
    return (
        <div className="flex h-full min-h-0 flex-col">
            <Bar model={model} />
            {model.store === "mongo" ? <Mongo model={model} /> : model.store === "firestore" ? <Firestore model={model} /> : <Dynamo model={model} />}
            <ScanSheet model={model} />
        </div>
    );
}

// The breadcrumb ----------------------------------------------------------------------------------------------------------

const crumb = "h-7 rounded-[7px] px-2 text-[12.5px]";

function Bar({ model }: { model: DocsModel }) {
    const nav = useDataNav();
    const product = model.store === "mongo" ? "MongoDB Atlas" : model.store === "firestore" ? "Firestore" : "DynamoDB";
    const switchTo = (store: Store) => {
        if (store === "mongo") model.setCollection(model.collection);
        else model.setStore(store);
    };
    return (
        <header className="flex h-11 shrink-0 items-center gap-1 pl-2.5 pr-3" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
            <MenuButton
                label={`Store: ${product}`}
                className={crumb}
                menu={(close) => (
                    <>
                        <MenuLabel>Documents in this workspace</MenuLabel>
                        {stores.map((store) => (
                            <MenuItem
                                key={store.id}
                                selected={store.id === model.store}
                                hint={store.id === "mongo" ? "3 collections" : store.id === "firestore" ? `${firestore.collections.length} collections` : "1 table"}
                                onClick={() => {
                                    close();
                                    switchTo(store.id);
                                }}
                            >
                                {store.label}
                            </MenuItem>
                        ))}
                    </>
                )}
            >
                <span style={{ color: g.soft }}>{product}</span>
                <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            </MenuButton>
            <Slash />
            {model.store === "mongo" ? (
                <>
                    <span className={`${mono} ${crumb} flex items-center`} style={{ color: g.soft }}>
                        fitfight_raw
                    </span>
                    <Slash />
                    <MenuButton
                        label={`Collection: ${model.collection}`}
                        className={crumb}
                        width={300}
                        menu={(close) =>
                            mongoCollections.map((collection) => (
                                <MenuItem
                                    key={collection.name}
                                    selected={collection.name === model.collection}
                                    hint={`${fmt.int(collection.documents)}, ${fmt.bytes(collection.bytes)}`}
                                    onClick={() => {
                                        close();
                                        model.setCollection(collection.name);
                                    }}
                                >
                                    <span className={mono}>{collection.name}</span>
                                </MenuItem>
                            ))
                        }
                    >
                        <span className={`${mono} font-medium`} style={{ color: g.text }}>
                            {model.collection}
                        </span>
                        <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                    </MenuButton>
                    <span className="ml-1 hidden text-[12px] tabular-nums min-[1100px]:inline" style={{ color: g.mute }}>
                        {fmt.int(model.info.documents)} documents, {fmt.bytes(model.info.bytes)}
                    </span>
                </>
            ) : model.store === "firestore" ? (
                <>
                    <span className={`${mono} ${crumb} flex items-center`} style={{ color: g.soft }}>
                        fitfight-legacy
                    </span>
                    {model.fsPath.map((part, i) => (
                        <span key={`${i}:${part}`} className="flex min-w-0 items-center">
                            <Slash />
                            <button type="button" onClick={() => model.openFs(model.fsPath.slice(0, i + 1))} className={`${mono} ${crumb} min-w-0 max-w-[150px] truncate transition-colors duration-150 hover:bg-[var(--tint)]`} style={{ color: i === model.fsPath.length - 1 ? g.text : g.soft }}>
                                {part}
                            </button>
                        </span>
                    ))}
                </>
            ) : (
                <span className={`${mono} ${crumb} flex items-center font-medium`} style={{ color: g.text }}>
                    {dynamoTable.name}
                </span>
            )}
            <span className="ml-auto flex min-w-0 items-center gap-3 pl-3">
                <TagMark tag={model.connection.tag} size="sm" />
                <Source connection={model.connection} className="hidden min-w-0 truncate min-[1300px]:inline" />
                {model.store === "mongo" && model.collection === "strava_webhooks_raw" ? (
                    <button type="button" onClick={() => nav.open("documents-shape")} className="h-7 rounded-[7px] px-2 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: g.soft }}>
                        Schema
                    </button>
                ) : null}
                <Send model={model} tone="ghost" />
            </span>
        </header>
    );
}

function Slash() {
    return (
        <span aria-hidden className="text-[12.5px]" style={{ color: g.faint }}>
            /
        </span>
    );
}

// MongoDB -----------------------------------------------------------------------------------------------------------------

function Mongo({ model }: { model: DocsModel }) {
    return (
        <>
            <div className="flex h-10 shrink-0 items-center gap-3 px-3">
                <Segmented size="sm" label="Collection" value={model.tab} onChange={model.setTab} options={tabs.map((tab) => ({ id: tab.id, label: tab.label }))} />
                {model.tab === "documents" ? (
                    <>
                        <ResultCount model={model} plan={false} className="ml-2" />
                        <span className="ml-auto">
                            <Segmented size="sm" label="View as" value={model.view} onChange={model.setView} options={[{ id: "grid", label: "Grid" }, { id: "cards", label: "Cards" }, { id: "json", label: "JSON" }]} />
                        </span>
                    </>
                ) : null}
            </div>
            {model.tab === "documents" ? <Documents model={model} /> : model.tab === "aggregation" ? <Pipeline model={model} /> : <Indexes model={model} />}
        </>
    );
}

function QueryLine({ model }: { model: DocsModel }) {
    const label = "shrink-0 pt-[5px] text-[12px]";
    const field = "min-h-7 rounded-[8px] bg-white/[0.045]";
    return (
        <div className="shrink-0 px-3 pb-2">
            <div className="flex flex-wrap items-start gap-x-2 gap-y-1.5">
                <span className={label} style={{ color: g.mute }}>
                    Filter
                </span>
                <QueryField model={model} part="filter" mode="filter" label="Filter" placeholder='{ "field": "value" }' className={`${field} min-w-[260px] flex-[3]`} padClass="px-2 py-[4px]" />
                <span className={label} style={{ color: g.mute }}>
                    Sort
                </span>
                <QueryField model={model} part="sort" mode="sort" label="Sort" placeholder="Stored order" className={`${field} min-w-[150px] flex-1`} padClass="px-2 py-[4px]" />
                <span className={label} style={{ color: g.mute }}>
                    Fields
                </span>
                <QueryField model={model} part="project" mode="project" label="Fields" placeholder="All" className={`${field} min-w-[110px] flex-1`} padClass="px-2 py-[4px]" />
                <span className={label} style={{ color: g.mute }}>
                    Limit
                </span>
                <LimitField model={model} className="!h-7 w-[64px]" />
                <FindButton model={model} size="sm" />
            </div>
            <QueryProblem model={model} className="mt-1.5" />
        </div>
    );
}

function Documents({ model }: { model: DocsModel }) {
    const fields = useFields(model.collection);
    const doc = model.result.docs.find((item, i) => docKey(item, i) === model.selected);
    return (
        <>
            <QueryLine model={model} />
            <div className="flex min-h-0 flex-1" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                <div className="flex min-w-0 flex-1 flex-col">
                    <DocumentsView model={model} density="dense" padClass="px-3 pt-2.5" top={4} toggle={false} />
                </div>
                <aside aria-label="Inspector" className="flex w-[360px] shrink-0 flex-col max-[1100px]:w-[300px]" style={{ background: "rgba(0,0,0,0.13)", boxShadow: `inset 1px 0 0 ${g.line}` }}>
                    <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-4 pt-3 [scrollbar-width:thin]">
                        {doc ? (
                            <>
                                <div className="flex h-7 items-center gap-2">
                                    <span className="text-[12.5px] font-medium">Document</span>
                                    <span className={`${mono} min-w-0 truncate text-[12px]`} style={{ color: g.mute }}>
                                        {docKey(doc, 0)}
                                    </span>
                                    <IconButton
                                        label="Copy as Extended JSON"
                                        icon={Copy}
                                        size={26}
                                        className="ml-auto"
                                        onClick={() => {
                                            void navigator.clipboard?.writeText(ejson(doc));
                                            say("Copied the document as Extended JSON");
                                        }}
                                    />
                                </div>
                                <div className="mt-1.5">
                                    <JsonTree key={docKey(doc, 0)} value={doc} fields={fields} dense allOpen />
                                </div>
                            </>
                        ) : (
                            <p className="py-4 text-[12.5px]" style={{ color: g.mute }}>
                                Pick a row to read the whole document here.
                            </p>
                        )}
                    </div>
                    <div className="shrink-0 px-4 pb-4 pt-3" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                        <div className="mb-2 text-[12.5px] font-medium">How it ran</div>
                        <PlanFacts plan={model.result.plan} total={model.total} dense />
                    </div>
                </aside>
            </div>
        </>
    );
}

/** The columns of a stage's output: its own fields, as they come. */
function outputColumns(docs: Doc[]): FieldInfo[] {
    const keys = [...new Set(docs.flatMap((doc) => Object.keys(doc)))].slice(0, 12);
    return keys.map((key) => {
        const value = docs.find((doc) => doc[key] !== undefined)?.[key];
        return { path: key, presence: 1, types: [{ type: typeOf(value), share: 1 }], indexed: false, top: [], sample: docs.length, depth: 0 };
    });
}

function Pipeline({ model }: { model: DocsModel }) {
    const fields = useFields(model.collection);
    const focus = Math.min(model.stageFocus, Math.max(0, model.pipeline.length - 1));
    const stage = model.pipeline[focus];
    const out = model.outputs[focus];
    const preview = useMemo(() => (out?.ok ? out.preview : []), [out]);
    const columns = useMemo(() => outputColumns(preview), [preview]);
    return (
        <div className="flex min-h-0 flex-1" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
            <div className="flex w-[420px] shrink-0 flex-col max-[1100px]:w-[320px]" style={{ boxShadow: `inset -1px 0 0 ${g.line}` }}>
                <ol className="min-h-0 flex-1 overflow-y-auto p-1.5 [scrollbar-width:thin]" aria-label="Stages">
                    {model.pipeline.map((item, i) => {
                        const result = model.outputs[i];
                        const on = i === focus;
                        return (
                            <li key={item.id} className={`group flex items-center gap-2.5 rounded-[8px] px-2.5 py-2 transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                <button type="button" onClick={() => model.setStageFocus(i)} aria-current={on || undefined} className="min-w-0 flex-1 text-left">
                                    <span className="flex items-center gap-2">
                                        <span className="w-4 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                            {i + 1}
                                        </span>
                                        <span className={`${mono} text-[12.5px]`} style={{ color: item.on ? "#CB7676" : g.mute }}>
                                            {item.stage}
                                        </span>
                                        <span className="ml-auto text-[12px] tabular-nums" style={{ color: result?.ok ? g.mute : g.apricot }}>
                                            {result?.ok ? (result.off ? "off" : fmt.int(result.count)) : "error"}
                                        </span>
                                    </span>
                                    <span className={`${mono} mt-0.5 block truncate pl-6 text-[12px]`} style={{ opacity: item.on ? 1 : 0.5 }}>
                                        <JsonText text={item.body} />
                                    </span>
                                </button>
                                <Switch on={item.on} label={`Run ${item.stage}`} onChange={(next) => model.editStages((list) => list.map((entry) => (entry.id === item.id ? { ...entry, on: next } : entry)))} />
                            </li>
                        );
                    })}
                </ol>
                <div className="shrink-0 p-2">
                    <AddStage model={model} />
                </div>
            </div>
            <div className="flex min-w-0 flex-1 flex-col">
                {stage ? (
                    <>
                        <div className="shrink-0 px-4 pt-3">
                            <div className="flex h-7 items-center gap-2.5">
                                <span className={`${mono} text-[13px] font-medium`} style={{ color: "#CB7676" }}>
                                    {stage.stage}
                                </span>
                                <span className="text-[12.5px] tabular-nums" style={{ color: out?.ok ? g.soft : g.apricot }}>
                                    {out?.ok ? stageCount(out.count, out.off) : out?.error}
                                </span>
                                <span className="ml-auto">
                                    <RemoveStage model={model} stage={stage} />
                                </span>
                            </div>
                            <StageInput key={stage.id} model={model} stage={stage} className="mt-1.5 min-h-8 bg-white/[0.045]" padClass="px-2.5 py-[6px]" />
                            <div className="mb-1.5 mt-3 text-[12px]" style={{ color: g.mute }}>
                                {out?.ok && out.count > preview.length ? `The first ${preview.length} of ${fmt.int(out.count)}` : "Output"}
                            </div>
                        </div>
                        <DocGrid docs={preview} fields={fields} columns={columns} selected={null} onSelect={() => undefined} nested={null} setNested={() => undefined} onMore={() => undefined} density="dense" className="min-h-0 flex-1" />
                    </>
                ) : (
                    <p className="p-6 text-[13px]" style={{ color: g.mute }}>
                        No stage yet. Add a <span className={mono}>$match</span> to start.
                    </p>
                )}
            </div>
        </div>
    );
}

function Indexes({ model }: { model: DocsModel }) {
    const indexes = indexesOf(model.collection);
    const max = Math.max(...indexes.map((index) => index.ops), 1);
    const grid = "grid grid-cols-[minmax(150px,1.1fr)_minmax(170px,1.4fr)_minmax(150px,1fr)_72px] items-center gap-x-4 px-3";
    return (
        <div className="min-h-0 flex-1 overflow-y-auto pb-6 [scrollbar-width:thin]" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
            <div role="table" aria-label={`Indexes of ${model.collection}`} className="px-1.5 pt-1">
                <div role="row" className={`${grid} h-8 text-[12px]`} style={{ color: g.mute }}>
                    <span role="columnheader">Name</span>
                    <span role="columnheader">Keys</span>
                    <span role="columnheader">Uses since {indexes[0]?.since}</span>
                    <span role="columnheader" className="text-right">
                        Size
                    </span>
                </div>
                {indexes.map((index) => {
                    const unused = index.ops === 0;
                    return (
                        <div key={index.name} role="row" title={unused ? indexNote(index) : undefined} className={`${grid} h-8 rounded-[7px] text-[12.5px]`} style={{ background: unused ? "rgba(242,166,90,0.07)" : undefined }}>
                            <span role="cell" className={`${mono} truncate`} style={{ color: unused ? g.apricot : g.text }}>
                                {index.name}
                            </span>
                            <span role="cell" className={`${mono} truncate`}>
                                <JsonText text={index.keys} />
                            </span>
                            <span role="cell" className="flex items-center gap-2.5">
                                <span className="h-[5px] w-[90px] shrink-0 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.06)" }}>
                                    <span className="block h-full rounded-full" style={{ width: `${(index.ops / max) * 100}%`, background: g.soft }} />
                                </span>
                                <span className="tabular-nums" style={{ color: unused ? g.apricot : g.soft }}>
                                    {unused ? "never" : fmt.int(index.ops)}
                                </span>
                            </span>
                            <span role="cell" className="text-right tabular-nums" style={{ color: g.mute }}>
                                {fmt.bytes(index.bytes)}
                            </span>
                        </div>
                    );
                })}
            </div>
            {indexes.some((index) => index.ops === 0) ? (
                <p className="mx-4 mt-3 flex items-center gap-2 text-[12.5px]" style={{ color: g.apricot }}>
                    <Badge tone="orange">Unused</Badge>
                    {indexes
                        .filter((index) => index.ops === 0)
                        .map((index) => `${index.name}: ${indexNote(index)}`)
                        .join(" ")}
                </p>
            ) : null}
            <p className="mx-4 mt-2 text-[12px]" style={{ color: g.mute }}>
                Counted by the server since it last started. {readsWith("mongo").text}
            </p>
        </div>
    );
}

// Firestore and DynamoDB ------------------------------------------------------------------------------------------------------

function Firestore({ model }: { model: DocsModel }) {
    return (
        <>
            <div className="flex shrink-0 flex-wrap items-center gap-x-4 gap-y-2 px-3 py-2">
                <FirestoreQuery model={model} />
            </div>
            <p className="flex shrink-0 items-center gap-2 px-3 pb-2 text-[12px]" style={{ color: g.soft }}>
                <Badge tone="orange">Admin key</Badge>
                {readsWith("firestore").text}
            </p>
            <FirestoreColumns model={model} width={236} docWidth={320} density="dense" className="min-h-0 flex-1" />
        </>
    );
}

function Dynamo({ model }: { model: DocsModel }) {
    return (
        <>
            <div className="shrink-0 px-3 pb-3 pt-2.5">
                <DynamoForm model={model} />
            </div>
            <div className="flex h-9 shrink-0 items-center gap-3 px-3 text-[12.5px]" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                <span className="tabular-nums">{dynamoSummary(model)}</span>
                <span className="ml-auto" style={{ color: g.mute }}>
                    {readsWith("dynamo").text}
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto px-1.5 pb-4 [scrollbar-width:thin]">
                <DynamoItems model={model} density="dense" />
            </div>
        </>
    );
}
