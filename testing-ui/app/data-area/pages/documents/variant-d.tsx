"use client";

// D. Query first: the question sits in its own column on the left, roomy, with how it runs and the indexes it can
// use always in view; the answer fills the right. The pipeline is written on the left and read on the right,
// each stage's output beside the next.

import { ChevronDown } from "lucide-react";
import { dynamoTable, firestore, mongoCollections } from "../../data";
import { Badge, Button, MenuButton, MenuItem, Segmented, Source, Switch, TagMark, fmt, g, mono, stroke, useDataNav } from "../../kit";
import { indexesOf } from "./logic";
import { AddStage, DocCard, DynamoForm, DynamoItems, FirestoreColumns, FirestoreQuery, JsonText, LimitField, PlanFacts, QueryField, QueryProblem, RemoveStage, ScanSheet, StageInput, dynamoSummary, indexNote, readsWith, stageCount, stores, useFields } from "./parts";
import { docKey, type DocsModel, type Store } from "./model";
import { DocumentsView, ResultCount, Send, ViewSwitch } from "./views";

const pane = "flex w-[420px] shrink-0 flex-col max-[1100px]:w-[340px]";

export function VariantD({ model }: { model: DocsModel }) {
    return (
        <div className="flex h-full min-h-0">
            <aside aria-label="Query" className={pane} style={{ background: "rgba(255,255,255,0.025)", boxShadow: `inset -1px 0 0 ${g.line}` }}>
                <div className="shrink-0 px-5 pt-4">
                    <Segmented
                        label="Store"
                        value={model.store}
                        onChange={(store: Store) => (store === "mongo" ? model.setCollection(model.collection) : model.setStore(store))}
                        options={stores.map((store) => ({ id: store.id, label: store.label }))}
                    />
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-6 pt-4 [scrollbar-width:thin]">{model.store === "mongo" ? <MongoQuery model={model} /> : model.store === "firestore" ? <FirestoreAsk model={model} /> : <DynamoAsk model={model} />}</div>
            </aside>
            <main className="flex min-w-0 flex-1 flex-col">{model.store === "mongo" ? <MongoAnswer model={model} /> : model.store === "firestore" ? <FirestoreColumns model={model} width={256} docWidth={340} className="min-h-0 flex-1 pt-2" /> : <DynamoAnswer model={model} />}</main>
            <ScanSheet model={model} />
        </div>
    );
}

function Where({ model }: { model: DocsModel }) {
    return (
        <div className="mb-4 flex min-w-0 items-center gap-2.5 text-[12.5px]" style={{ color: g.mute }}>
            <TagMark tag={model.connection.tag} size="sm" />
            <Source connection={model.connection} className="min-w-0 truncate" />
        </div>
    );
}

// MongoDB: the question ---------------------------------------------------------------------------------------------------

function MongoQuery({ model }: { model: DocsModel }) {
    const nav = useDataNav();
    const aggregate = model.tab === "aggregation";
    return (
        <>
            <Where model={model} />
            <MenuButton
                label={`Collection: ${model.collection}`}
                className="-ml-2 h-9 px-2"
                width={320}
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
                <span className={`${mono} text-[15px] font-medium tracking-[-0.01em]`}>{model.collection}</span>
                <ChevronDown size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            </MenuButton>
            <div className="mt-0.5 flex items-center gap-3 text-[12.5px]" style={{ color: g.mute }}>
                <span className="tabular-nums">
                    {fmt.int(model.info.documents)} documents, {fmt.bytes(model.info.bytes)}
                </span>
                {model.collection === "strava_webhooks_raw" ? (
                    <button type="button" onClick={() => nav.open("documents-shape")} className="rounded-md px-1 transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]">
                        Schema
                    </button>
                ) : null}
            </div>
            <div className="mt-4">
                <Segmented label="Mode" value={aggregate ? "aggregation" : "documents"} onChange={(tab) => model.setTab(tab)} options={[{ id: "documents", label: "Find" }, { id: "aggregation", label: "Aggregate" }]} />
            </div>
            {aggregate ? <Stages model={model} /> : <Find model={model} />}
        </>
    );
}

function Find({ model }: { model: DocsModel }) {
    const label = "text-[12.5px] pb-1.5 block";
    const field = "min-h-9 rounded-[10px] bg-white/[0.05]";
    const pad = "px-3 py-[8px]";
    const text = "text-[13px] leading-[20px]";
    const indexes = indexesOf(model.collection);
    const max = Math.max(...indexes.map((index) => index.ops), 1);
    const used = model.result.plan.index;
    return (
        <>
            <div className="mt-5 space-y-3.5">
                <div>
                    <span className={label} style={{ color: g.mute }}>
                        Filter
                    </span>
                    <QueryField model={model} part="filter" mode="filter" label="Filter" placeholder='{ "field": "value" }' className={field} padClass={pad} textClass={text} />
                </div>
                <div className="grid grid-cols-2 gap-3">
                    <div>
                        <span className={label} style={{ color: g.mute }}>
                            Sort
                        </span>
                        <QueryField model={model} part="sort" mode="sort" label="Sort" placeholder="Stored order" className={field} padClass={pad} textClass={text} />
                    </div>
                    <div>
                        <span className={label} style={{ color: g.mute }}>
                            Fields
                        </span>
                        <QueryField model={model} part="project" mode="project" label="Fields" placeholder="All fields" className={field} padClass={pad} textClass={text} />
                    </div>
                </div>
                <div className="flex items-end gap-3">
                    <div>
                        <span className={label} style={{ color: g.mute }}>
                            Limit
                        </span>
                        <LimitField model={model} className="!h-9 w-[96px] !rounded-[10px]" />
                    </div>
                    <Button tone={model.dirty ? "primary" : "quiet"} className="ml-auto !h-9 px-4" onClick={() => model.run()}>
                        Find
                    </Button>
                </div>
                <QueryProblem model={model} />
            </div>
            <section aria-label="How it runs" className="mt-6">
                <h3 className="mb-2.5 text-[13px] font-medium">How it runs</h3>
                <PlanFacts plan={model.result.plan} total={model.total} />
            </section>
            <section aria-label="Indexes" className="mt-6">
                <h3 className="mb-1 flex items-baseline text-[13px] font-medium">
                    Indexes
                    <span className="ml-auto text-[12px] font-normal" style={{ color: g.mute }}>
                        uses since {indexes[0]?.since}
                    </span>
                </h3>
                <ul>
                    {indexes.map((index) => {
                        const unused = index.ops === 0;
                        const lit = index.name === used;
                        return (
                            <li key={index.name} className="py-2" title={indexNote(index)}>
                                <div className="flex items-baseline gap-2">
                                    <span className={`${mono} min-w-0 truncate text-[12.5px]`} style={{ color: unused ? g.apricot : lit ? g.text : g.soft }}>
                                        {index.name}
                                    </span>
                                    {lit ? <Badge>this query</Badge> : null}
                                    <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: unused ? g.apricot : g.mute }}>
                                        {unused ? "never used" : fmt.int(index.ops)}
                                    </span>
                                </div>
                                <div className="mt-1.5 h-[4px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.06)" }}>
                                    <span className="block h-full rounded-full" style={{ width: `${(index.ops / max) * 100}%`, background: lit ? g.text : "rgba(255,255,255,0.32)" }} />
                                </div>
                                {unused || model.tab === "indexes" ? (
                                    <p className="mt-1.5 text-[12px] leading-[1.5]" style={{ color: unused ? g.apricot : g.mute }}>
                                        <span className={mono}>
                                            <JsonText text={index.keys} />
                                        </span>
                                        <span className="ml-2">{unused ? indexNote(index) : fmt.bytes(index.bytes)}</span>
                                    </p>
                                ) : null}
                            </li>
                        );
                    })}
                </ul>
                <button type="button" onClick={() => model.setTab(model.tab === "indexes" ? "documents" : "indexes")} className="mt-1 rounded-md px-1 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.mute }}>
                    {model.tab === "indexes" ? "Hide keys and sizes" : "Show keys and sizes"}
                </button>
            </section>
        </>
    );
}

function Stages({ model }: { model: DocsModel }) {
    return (
        <ol className="mt-5 space-y-5">
            {model.pipeline.map((stage, i) => {
                const out = model.outputs[i];
                return (
                    <li key={stage.id} className="group">
                        <div className="flex h-7 items-center gap-2.5">
                            <span className="w-4 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                {i + 1}
                            </span>
                            <span className={`${mono} text-[13px] font-medium`} style={{ color: stage.on ? "#CB7676" : g.mute }}>
                                {stage.stage}
                            </span>
                            <Switch on={stage.on} label={`Run ${stage.stage}`} onChange={(on) => model.editStages((list) => list.map((item) => (item.id === stage.id ? { ...item, on } : item)))} />
                            <span className="ml-auto opacity-0 transition-opacity duration-150 focus-within:opacity-100 group-hover:opacity-100">
                                <RemoveStage model={model} stage={stage} />
                            </span>
                        </div>
                        <StageInput model={model} stage={stage} className="ml-6 mt-1 min-h-9 bg-white/[0.05]" padClass="px-3 py-[8px]" textClass="text-[13px] leading-[20px]" />
                        <p className="ml-6 mt-1.5 text-[12.5px] tabular-nums" style={{ color: out?.ok ? g.mute : g.apricot }}>
                            {out?.ok ? stageCount(out.count, out.off) : out?.error}
                        </p>
                    </li>
                );
            })}
            <li>
                <AddStage model={model} />
            </li>
        </ol>
    );
}

// MongoDB: the answer ----------------------------------------------------------------------------------------------------

function MongoAnswer({ model }: { model: DocsModel }) {
    const fields = useFields(model.collection);
    if (model.tab === "aggregation")
        return (
            <>
                <header className="flex h-14 shrink-0 items-center gap-3 px-6">
                    <h2 className="text-[14px] font-medium">What each stage outputs</h2>
                    <Send model={model} className="ml-auto" />
                </header>
                <div className="min-h-0 flex-1 overflow-y-auto px-6 pb-8 [scrollbar-width:thin]">
                    {model.pipeline.map((stage, i) => {
                        const out = model.outputs[i];
                        return (
                            <section key={stage.id} aria-label={`After ${stage.stage}`} className="mb-7">
                                <h3 className="mb-2.5 flex items-baseline gap-2.5 text-[13px]">
                                    <span style={{ color: g.mute }}>After</span>
                                    <span className={mono} style={{ color: "#CB7676" }}>
                                        {stage.stage}
                                    </span>
                                    <span className="tabular-nums" style={{ color: out?.ok ? g.soft : g.apricot }}>
                                        {out?.ok ? stageCount(out.count, out.off) : out?.error}
                                    </span>
                                </h3>
                                {out?.ok ? (
                                    <div className="grid gap-2.5 [grid-template-columns:repeat(auto-fill,minmax(300px,1fr))]" style={{ opacity: out.off ? 0.5 : 1 }}>
                                        {out.preview.slice(0, 2).map((doc, j) => (
                                            <DocCard key={docKey(doc, j)} doc={doc} index={j} fields={fields} selected={false} onSelect={() => undefined} density="dense" top={4} />
                                        ))}
                                    </div>
                                ) : null}
                            </section>
                        );
                    })}
                </div>
            </>
        );
    return (
        <>
            <header className="flex h-14 shrink-0 items-center gap-3 px-6">
                <ResultCount model={model} plan={false} className="text-[13px]" />
                <span className="ml-auto flex items-center gap-2">
                    <ViewSwitch model={model} />
                    <Send model={model} />
                </span>
            </header>
            <div className={`flex min-h-0 flex-1 flex-col ${model.view === "cards" ? "" : "mx-3 mb-3 overflow-hidden rounded-[12px]"}`} style={model.view === "cards" ? undefined : { background: "rgba(0,0,0,0.12)" }}>
                <DocumentsView model={model} top={6} />
            </div>
        </>
    );
}

// Firestore and DynamoDB ---------------------------------------------------------------------------------------------------

function FirestoreAsk({ model }: { model: DocsModel }) {
    return (
        <>
            <Where model={model} />
            <h2 className={`${mono} text-[15px] font-medium`}>fitfight-legacy</h2>
            <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                {firestore.collections.length} collections, Native mode
            </p>
            <h3 className="mb-2.5 mt-6 text-[13px] font-medium">
                Query <span className={mono}>{model.fsRoot.name}</span>
            </h3>
            <FirestoreQuery model={model} layout="stack" />
            <div className="mt-6 rounded-[12px] px-3.5 py-3 text-[12.5px] leading-[1.55]" style={{ background: "rgba(242,166,90,0.07)", color: g.soft }}>
                <Badge tone="orange" className="mb-1.5">
                    Admin key
                </Badge>
                <p>{readsWith("firestore").text}</p>
            </div>
            <div className="mt-6">
                <Send model={model} />
            </div>
        </>
    );
}

function DynamoAsk({ model }: { model: DocsModel }) {
    return (
        <>
            <Where model={model} />
            <h2 className={`${mono} text-[15px] font-medium`}>{dynamoTable.name}</h2>
            <p className="mt-0.5 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                {fmt.int(dynamoTable.items)} items, {fmt.bytes(dynamoTable.bytes)}, {dynamoTable.capacity.toLowerCase()}
            </p>
            <div className="mt-6">
                <DynamoForm model={model} layout="stack" />
            </div>
            <p className="mt-6 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                A query reads the items of one partition key. A scan reads all {fmt.int(dynamoTable.items)} items and costs about {fmt.int(dynamoTable.scanReadUnits)} read units; it asks first. {readsWith("dynamo").text}
            </p>
        </>
    );
}

function DynamoAnswer({ model }: { model: DocsModel }) {
    return (
        <>
            <header className="flex h-14 shrink-0 items-center gap-3 px-6">
                <span className="text-[13px] tabular-nums">{dynamoSummary(model)}</span>
                <Send model={model} className="ml-auto" />
            </header>
            <div className="min-h-0 flex-1 overflow-auto px-3 pb-4 [scrollbar-width:thin]">
                <DynamoItems model={model} />
            </div>
        </>
    );
}
