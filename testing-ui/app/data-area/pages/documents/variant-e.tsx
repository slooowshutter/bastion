"use client";

// E. Board and sheet: almost nothing shows until asked. The query reads as a sentence, and its JSON opens when
// it is clicked; documents sit on a board of cards; a document opens in a sheet over the page. Stages are steps,
// one in focus at a time; indexes read as sentences.

import { ChevronDown, ChevronRight, Pencil } from "lucide-react";
import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { dynamoTable, firestore, mongoCollections } from "../../data";
import { Badge, Button, MenuButton, MenuItem, MenuLabel, Segmented, Sheet, Source, Switch, TagMark, floatShadow, fmt, g, mono, say, stroke, useDataNav } from "../../kit";
import { ejson, indexesOf, queryInWords } from "./logic";
import { AddStage, DocCard, DynamoForm, DynamoItems, FirestoreColumns, FirestoreQuery, JsonText, JsonTree, LimitField, PlanWords, QueryField, QueryProblem, RawJson, RemoveStage, ScanSheet, StageInput, dynamoSummary, readsWith, stageCount, useFields } from "./parts";
import { docKey, type DocsModel } from "./model";
import { DocumentsView, Send, tabs } from "./views";

export function VariantE({ model }: { model: DocsModel }) {
    return (
        <div className="flex h-full min-h-0 flex-col">
            <Head model={model} />
            {model.store === "mongo" ? <Mongo model={model} /> : model.store === "firestore" ? <Firestore model={model} /> : <Dynamo model={model} />}
            <ScanSheet model={model} />
            {model.store === "mongo" && model.tab === "documents" ? <DocumentSheet model={model} /> : null}
        </div>
    );
}

// The title: what is open, and a menu to every other store ----------------------------------------------------------------

function Head({ model }: { model: DocsModel }) {
    const title = model.store === "mongo" ? model.collection : model.store === "firestore" ? "fitfight-legacy" : dynamoTable.name;
    const facts = model.store === "mongo" ? `${fmt.int(model.info.documents)} documents, ${fmt.bytes(model.info.bytes)}` : model.store === "firestore" ? `${firestore.collections.length} collections in Firestore` : `${fmt.int(dynamoTable.items)} items in DynamoDB, ${fmt.bytes(dynamoTable.bytes)}`;
    return (
        <header className="flex shrink-0 items-start gap-4 px-7 pb-2 pt-5">
            <div className="min-w-0">
                <MenuButton
                    label={`Open: ${title}`}
                    className="-ml-2 h-9 px-2"
                    width={320}
                    menu={(close) => (
                        <>
                            <MenuLabel>MongoDB, fitfight_raw</MenuLabel>
                            {mongoCollections.map((collection) => (
                                <MenuItem
                                    key={collection.name}
                                    selected={model.store === "mongo" && model.collection === collection.name}
                                    hint={fmt.int(collection.documents)}
                                    onClick={() => {
                                        close();
                                        model.setCollection(collection.name);
                                    }}
                                >
                                    <span className={mono}>{collection.name}</span>
                                </MenuItem>
                            ))}
                            <MenuLabel>Firestore</MenuLabel>
                            <MenuItem
                                selected={model.store === "firestore"}
                                hint={`${firestore.collections.length} collections`}
                                onClick={() => {
                                    close();
                                    model.setStore("firestore");
                                }}
                            >
                                <span className={mono}>fitfight-legacy</span>
                            </MenuItem>
                            <MenuLabel>DynamoDB</MenuLabel>
                            <MenuItem
                                selected={model.store === "dynamo"}
                                hint={fmt.int(dynamoTable.items)}
                                onClick={() => {
                                    close();
                                    model.setStore("dynamo");
                                }}
                            >
                                <span className={mono}>{dynamoTable.name}</span>
                            </MenuItem>
                        </>
                    )}
                >
                    <span className={`${mono} truncate text-[16px] font-medium tracking-[-0.01em]`}>{title}</span>
                    <ChevronDown size={15} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                </MenuButton>
                <div className="mt-0.5 flex min-w-0 items-center gap-3 text-[12.5px]" style={{ color: g.mute }}>
                    <span className="shrink-0 tabular-nums">{facts}</span>
                    <TagMark tag={model.connection.tag} size="sm" />
                    <Source connection={model.connection} className="min-w-0 truncate" />
                </div>
            </div>
            <Send model={model} className="ml-auto mt-1" />
        </header>
    );
}

// MongoDB ------------------------------------------------------------------------------------------------------------------

function Mongo({ model }: { model: DocsModel }) {
    const nav = useDataNav();
    return (
        <>
            <div className="flex shrink-0 items-center gap-5 px-7 pt-1">
                {tabs.map((tab) => {
                    const on = model.tab === tab.id;
                    return (
                        <button key={tab.id} type="button" role="tab" aria-selected={on} onClick={() => model.setTab(tab.id)} className={`h-8 text-[13px] transition-colors duration-150 ${on ? "font-medium text-[var(--text)]" : "text-[var(--mute)] hover:text-[var(--text)]"}`}>
                            {tab.label}
                        </button>
                    );
                })}
                {model.collection === "strava_webhooks_raw" ? (
                    <button type="button" onClick={() => nav.open("documents-shape")} className="h-8 text-[13px] text-[var(--mute)] transition-colors duration-150 hover:text-[var(--text)]">
                        Schema
                    </button>
                ) : null}
            </div>
            {model.tab === "documents" ? <Documents model={model} /> : model.tab === "aggregation" ? <Steps model={model} /> : <Indexes model={model} />}
        </>
    );
}

function Documents({ model }: { model: DocsModel }) {
    const sentence = useRef<HTMLButtonElement>(null);
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    // The states that show the completion open the editor by themselves.
    useLayoutEffect(() => {
        if (model.initialTyping && sentence.current) setAnchor(sentence.current.getBoundingClientRect());
    }, [model.initialTyping]);
    const views = [
        { id: "cards", label: "Cards" },
        { id: "grid", label: "Grid" },
        { id: "json", label: "JSON" },
    ] as const;
    return (
        <>
            <div className="flex shrink-0 flex-wrap items-center gap-x-4 gap-y-2 px-7 pb-4 pt-3">
                <button
                    ref={sentence}
                    type="button"
                    aria-haspopup="dialog"
                    aria-expanded={Boolean(anchor)}
                    onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                    className="group -ml-3 flex min-w-0 max-w-full items-center gap-2.5 rounded-[10px] px-3 py-2 text-left text-[14px] leading-[1.45] transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)]"
                    style={{ color: g.text }}
                >
                    <span className="min-w-0">{queryInWords(model.applied)}</span>
                    <Pencil size={13} strokeWidth={stroke} className="shrink-0 opacity-60 transition-opacity duration-150 group-hover:opacity-100" style={{ color: g.soft }} aria-label="Edit the query" />
                </button>
                <span className="flex items-baseline gap-3 text-[12.5px]">
                    <span className="tabular-nums" style={{ color: g.soft }}>
                        {fmt.int(model.result.matched)} {model.result.matched === 1 ? "document" : "documents"}, {fmt.ms(model.result.ms)}
                    </span>
                    <PlanWords plan={model.result.plan} />
                </span>
                <MenuButton
                    label="View as"
                    className="ml-auto h-8 px-2.5 text-[12.5px]"
                    width={180}
                    align="right"
                    menu={(close) =>
                        views.map((view) => (
                            <MenuItem
                                key={view.id}
                                selected={model.view === view.id}
                                onClick={() => {
                                    close();
                                    model.setView(view.id);
                                }}
                            >
                                {view.label}
                            </MenuItem>
                        ))
                    }
                >
                    <span style={{ color: g.mute }}>View as</span>
                    <span style={{ color: g.text }}>{views.find((view) => view.id === model.view)?.label}</span>
                    <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                </MenuButton>
            </div>
            {anchor ? <QueryPopover model={model} anchor={anchor} onClose={() => setAnchor(null)} /> : null}
            <div className={`flex min-h-0 flex-1 flex-col ${model.view === "cards" ? "" : "mx-4 mb-4 overflow-hidden rounded-[12px]"}`} style={model.view === "cards" ? undefined : { background: "rgba(0,0,0,0.12)" }}>
                <DocumentsView model={model} board padClass="px-7" top={4} />
            </div>
        </>
    );
}

/** The JSON of the query, opened from its sentence. The completion menu belongs to it, so a click there keeps it open. */
function QueryPopover({ model, anchor, onClose }: { model: DocsModel; anchor: DOMRect; onClose: () => void }) {
    const ref = useRef<HTMLDivElement>(null);
    useEffect(() => {
        const onPointer = (event: PointerEvent) => {
            const target = event.target as Element | null;
            if (ref.current?.contains(target as Node) || target?.closest("[data-completion]")) return;
            onClose();
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape" && !event.defaultPrevented) onClose();
        };
        window.addEventListener("pointerdown", onPointer, true);
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("pointerdown", onPointer, true);
            window.removeEventListener("keydown", onKey);
        };
    }, [onClose]);
    const width = Math.min(680, window.innerWidth - 32);
    const left = Math.max(16, Math.min(anchor.left, window.innerWidth - width - 16));
    const [vars, setVars] = useState<React.CSSProperties>({});
    useLayoutEffect(() => {
        const root = document.querySelector("main");
        if (root) setVars({ "--code-font": getComputedStyle(root).getPropertyValue("--code-font") } as React.CSSProperties);
    }, []);
    const label = "w-[52px] shrink-0 pt-[8px] text-[12.5px]";
    const field = "min-h-9 flex-1 rounded-[9px] bg-white/[0.05]";
    return createPortal(
        <div ref={ref} role="dialog" aria-label="Query" className="fixed z-[180] rounded-[14px] p-4 font-system" style={{ ...vars, left, top: anchor.bottom + 6, width, background: g.menu, boxShadow: floatShadow, color: g.text }}>
            <div className="space-y-2">
                {(
                    [
                        ["filter", "filter", "Filter", '{ "field": "value" }'],
                        ["sort", "sort", "Sort", "Stored order"],
                        ["project", "project", "Fields", "All fields"],
                    ] as const
                ).map(([part, mode, name, placeholder]) => (
                    <div key={part} className="flex items-start gap-2">
                        <span className={label} style={{ color: g.mute }}>
                            {name}
                        </span>
                        <QueryField model={model} part={part} mode={mode} label={name} placeholder={placeholder} className={field} padClass="px-3 py-[8px]" />
                    </div>
                ))}
                <div className="flex items-center gap-2">
                    <span className={label.replace("pt-[8px]", "")} style={{ color: g.mute }}>
                        Limit
                    </span>
                    <LimitField model={model} className="!h-9 w-[96px]" />
                    <Button tone="ghost" className="ml-auto" onClick={onClose}>
                        Close
                    </Button>
                    <Button
                        tone="primary"
                        onClick={() => {
                            if (model.run()) onClose();
                        }}
                    >
                        Find
                    </Button>
                </div>
                <QueryProblem model={model} />
            </div>
        </div>,
        document.body,
    );
}

function DocumentSheet({ model }: { model: DocsModel }) {
    const fields = useFields(model.collection);
    const [raw, setRaw] = useState<"tree" | "json">("tree");
    const doc = model.selected ? model.result.docs.find((item, i) => docKey(item, i) === model.selected) : null;
    if (!doc) return null;
    const key = docKey(doc, 0);
    return (
        <Sheet
            title={`Document ${key.length === 24 ? key : ""}`.trim()}
            detail={<span className="text-[12.5px]">{model.collection}</span>}
            onClose={() => model.setSelected(null)}
            width={680}
            actions={
                <>
                    <Segmented size="sm" label="Show as" value={raw} onChange={setRaw} options={[{ id: "tree", label: "Fields" }, { id: "json", label: "JSON" }]} />
                    <span className="flex-1" />
                    <Button
                        tone="ghost"
                        onClick={() => {
                            void navigator.clipboard?.writeText(ejson(doc));
                            say("Copied the document as Extended JSON");
                        }}
                    >
                        Copy
                    </Button>
                    <Send model={model} />
                </>
            }
        >
            {raw === "tree" ? (
                <div className="pb-2">
                    <JsonTree key={key} value={doc} fields={fields} allOpen />
                </div>
            ) : (
                <RawJson docs={[doc]} fields={fields} onMore={() => undefined} more={false} className="h-[46vh] rounded-[10px]" />
            )}
        </Sheet>
    );
}

function Steps({ model }: { model: DocsModel }) {
    const fields = useFields(model.collection);
    const focus = Math.min(model.stageFocus, Math.max(0, model.pipeline.length - 1));
    const stage = model.pipeline[focus];
    const out = model.outputs[focus];
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-7 pb-8 pt-4 [scrollbar-width:thin]">
            <ol className="flex flex-wrap items-center gap-1.5" aria-label="Stages">
                {model.pipeline.map((item, i) => {
                    const result = model.outputs[i];
                    const on = i === focus;
                    return (
                        <li key={item.id} className="flex items-center gap-1.5">
                            {i ? <ChevronRight size={14} strokeWidth={stroke} style={{ color: g.faint }} aria-hidden /> : null}
                            <button type="button" aria-current={on || undefined} onClick={() => model.setStageFocus(i)} className={`flex h-9 items-center gap-2 rounded-[10px] px-3 text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                <span className={mono} style={{ color: item.on ? "#CB7676" : g.mute }}>
                                    {item.stage}
                                </span>
                                <span className="text-[12px] tabular-nums" style={{ color: result?.ok ? g.mute : g.apricot }}>
                                    {result?.ok ? (result.off ? "off" : fmt.int(result.count)) : "error"}
                                </span>
                            </button>
                        </li>
                    );
                })}
                <li className="ml-1.5">
                    <AddStage model={model} compact />
                </li>
            </ol>
            {stage ? (
                <section className="mt-6" aria-label={`Stage ${focus + 1}`}>
                    <div className="flex items-center gap-3">
                        <h3 className="text-[14px] font-medium">
                            Stage {focus + 1}, <span className={mono}>{stage.stage}</span>
                        </h3>
                        <Switch on={stage.on} label={`Run ${stage.stage}`} onChange={(on) => model.editStages((list) => list.map((item) => (item.id === stage.id ? { ...item, on } : item)))} />
                        <span className="ml-auto">
                            <RemoveStage model={model} stage={stage} />
                        </span>
                    </div>
                    <StageInput key={stage.id} model={model} stage={stage} className="mt-3 min-h-10 max-w-[760px] bg-white/[0.05]" padClass="px-3.5 py-[9px]" textClass="text-[13px] leading-[22px]" />
                    <p className="mt-5 text-[13px] tabular-nums" style={{ color: out?.ok ? g.soft : g.apricot }}>
                        {out?.ok ? stageCount(out.count, out.off) : out?.error}
                    </p>
                    {out?.ok ? (
                        <div className="mt-3 columns-[300px] gap-3 [&>*]:mb-3 [&>*]:break-inside-avoid" style={{ opacity: out.off ? 0.5 : 1 }}>
                            {out.preview.slice(0, 6).map((doc, j) => (
                                <DocCard key={docKey(doc, j)} doc={doc} index={j} fields={fields} selected={false} onSelect={() => undefined} top={4} />
                            ))}
                        </div>
                    ) : null}
                </section>
            ) : (
                <p className="mt-6 text-[13px]" style={{ color: g.mute }}>
                    No stage yet. Start with a <span className={mono}>$match</span>.
                </p>
            )}
        </div>
    );
}

function Indexes({ model }: { model: DocsModel }) {
    const indexes = indexesOf(model.collection);
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-7 pb-8 pt-5 [scrollbar-width:thin]">
            <ul className="max-w-[72ch] space-y-5">
                {indexes.map((index) => {
                    const unused = index.ops === 0;
                    return (
                        <li key={index.name}>
                            <p className="text-[14px] leading-[1.55]" style={{ color: unused ? g.apricot : g.text }}>
                                <span className={`${mono} text-[13px] font-medium`}>{index.name}</span> {unused ? `was never used since ${index.since}.` : `was used ${fmt.int(index.ops)} times since ${index.since}.`}
                            </p>
                            <p className="mt-0.5 text-[12.5px]" style={{ color: unused ? g.apricot : g.mute }}>
                                <span className={mono}>
                                    <JsonText text={index.keys} />
                                </span>
                                <span className="ml-2.5">{unused ? `It takes ${fmt.bytes(index.bytes)}, and every insert updates it.` : fmt.bytes(index.bytes)}</span>
                            </p>
                            {unused ? (
                                <Badge tone="orange" className="mt-1.5">
                                    Unused
                                </Badge>
                            ) : null}
                        </li>
                    );
                })}
            </ul>
            <p className="mt-8 max-w-[72ch] text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                The server counts uses since it last started. {readsWith("mongo").text}
            </p>
        </div>
    );
}

// Firestore and DynamoDB -------------------------------------------------------------------------------------------------------

function Firestore({ model }: { model: DocsModel }) {
    return (
        <>
            <div className="shrink-0 px-7 pb-3 pt-1">
                <p className="max-w-[86ch] text-[13px] leading-[1.55]" style={{ color: g.soft }}>
                    <span style={{ color: g.apricot }}>Admin key.</span> {readsWith("firestore").text}
                </p>
                <div className="mt-3">
                    <FirestoreQuery model={model} />
                </div>
            </div>
            <FirestoreColumns model={model} width={264} docWidth={360} className="mx-4 mb-4 min-h-0 flex-1 rounded-[12px]" />
        </>
    );
}

function Dynamo({ model }: { model: DocsModel }) {
    return (
        <>
            <div className="shrink-0 px-7 pb-2 pt-2">
                <DynamoForm model={model} />
                <p className="mt-3 text-[13px] tabular-nums" style={{ color: g.text }}>
                    {dynamoSummary(model)}
                    <span className="ml-3 text-[12.5px]" style={{ color: g.mute }}>
                        {readsWith("dynamo").text}
                    </span>
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-auto px-4 pb-4 [scrollbar-width:thin]">
                <DynamoItems model={model} />
            </div>
        </>
    );
}

