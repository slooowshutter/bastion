"use client";

// The parts the five variants of the Documents page are made of: a document as folding JSON, a card, the grid with
// its {…} that opens, raw JSON, the query bar with its completion, the plan, the Firestore columns and the
// DynamoDB reader. Variants arrange them; the content is the same in all five.

import { ChevronRight, CircleAlert, Database, FileJson, Folder, Plus, Trash2, X } from "lucide-react";
import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { connectionById, connectionSettings, dynamoTable, firestore, type AgentTag } from "../../data";
import { Button, CompletionMenu, Field, Grid, IconButton, Menu, MenuItem, Segmented, Sheet, SplitBar, Source, TagMark, completionKeys, dataVars, floatShadow, fmt, g, hues, mono, stroke, useDismiss, type CompletionItem, type GridColumn } from "../../kit";
import {
    code,
    driftOf,
    dynamoName,
    fieldsOf,
    getPath,
    gridFields as gridFieldsOf,
    ejson,
    fsCollection,
    fsOps,
    fsRun,
    fsTypeOf,
    shortId,
    stageKinds,
    suggest,
    tokens,
    typeOf,
    typeWord,
    type Doc,
    type DynamoItem,
    type FieldInfo,
    type FsDoc,
    type FsWhere,
    type Plan,
    type SortOp,
    type Stage,
    type SuggestAnswer,
    type SuggestMode,
    type Suggestion,
} from "./logic";
import { docKey, type DocsModel, type Store } from "./model";

export const stores: { id: Store; label: string; noun: string }[] = [
    { id: "mongo", label: "MongoDB", noun: "collection" },
    { id: "firestore", label: "Firestore", noun: "collection" },
    { id: "dynamo", label: "DynamoDB", noun: "table" },
];

const isObj = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null && !Array.isArray(value);
const dateOf = (value: unknown): string | null => (isObj(value) && typeof value.$date === "string" ? value.$date : isObj(value) && typeof value.__timestamp === "string" ? value.__timestamp : null);
const oidOf = (value: unknown): string | null => (isObj(value) && typeof value.$oid === "string" ? value.$oid : null);
const refOf = (value: unknown): string | null => (isObj(value) && typeof value.__ref === "string" ? value.__ref : null);
const primitive = (value: unknown) => value === null || ["string", "number", "boolean"].includes(typeof value);
/** An object or a list that folds; a short list of plain values reads inline. */
export const folds = (value: unknown) => (Array.isArray(value) ? !(value.length <= 4 && value.every(primitive)) : isObj(value) && !dateOf(value) && !oidOf(value) && !refOf(value));
const countWord = (value: unknown) => (Array.isArray(value) ? `${value.length} ${value.length === 1 ? "item" : "items"}` : isObj(value) ? `${Object.keys(value).length} ${Object.keys(value).length === 1 ? "field" : "fields"}` : "");
const fade = "linear-gradient(to right, #000 calc(100% - 24px), transparent)";

/** The code font of the page, carried into a portal that leaves the page's root. */
function carriedVars(element: Element | null): React.CSSProperties {
    if (!element) return dataVars;
    const style = getComputedStyle(element);
    return { ...dataVars, "--code-font": style.getPropertyValue("--code-font"), "--code-size": style.getPropertyValue("--code-size"), "--code-leading": style.getPropertyValue("--code-leading") } as React.CSSProperties;
}

// One value, colored as in the editor ----------------------------------------------------------------------------------

export function JsonValue({ value, drift = null }: { value: unknown; drift?: string | null }) {
    if (value === undefined)
        return (
            <span className="italic" style={{ color: g.faint }}>
                missing
            </span>
        );
    if (value === null) return <span style={{ color: code.lit }}>null</span>;
    if (typeof value === "string")
        return drift ? (
            <span title={drift} className="underline decoration-dotted decoration-1 underline-offset-[3px]" style={{ color: g.apricot }}>
                &quot;{value}&quot;
            </span>
        ) : (
            <span style={{ color: code.str }}>&quot;{value}&quot;</span>
        );
    if (typeof value === "number")
        return (
            <span title={drift ?? undefined} style={{ color: drift ? g.apricot : code.num }}>
                {value}
            </span>
        );
    if (typeof value === "boolean") return <span style={{ color: code.lit }}>{String(value)}</span>;
    const date = dateOf(value);
    if (date)
        return (
            <span title={fmt.utc(date)} style={{ color: code.plain }}>
                {fmt.local(date)}
            </span>
        );
    const oid = oidOf(value);
    if (oid)
        return (
            <span title={`ObjectId("${oid}")`} style={{ color: g.soft }}>
                {shortId(oid)}
            </span>
        );
    const ref = refOf(value);
    if (ref) return <span style={{ color: hues[0] }}>{ref}</span>;
    if (Array.isArray(value) && !folds(value))
        return (
            <span>
                <span style={{ color: code.punct }}>[</span>
                {value.map((item, i) => (
                    <Fragment key={i}>
                        {i ? <span style={{ color: code.punct }}>, </span> : null}
                        <JsonValue value={item} />
                    </Fragment>
                ))}
                <span style={{ color: code.punct }}>]</span>
            </span>
        );
    return <DocLine doc={value} />;
}

/** A document on one line: `{ status: "failed", attempts: 5, … }`, cut by a fade at the edge. */
export function DocLine({ doc, className = "" }: { doc: unknown; className?: string }) {
    if (Array.isArray(doc))
        return (
            <span className={className} style={{ color: g.mute }}>
                [{countWord(doc)}]
            </span>
        );
    const entries = isObj(doc) ? Object.entries(doc) : [];
    return (
        <span className={`${mono} ${className}`}>
            <span style={{ color: code.punct }}>{"{ "}</span>
            {entries.map(([key, value], i) => (
                <Fragment key={key}>
                    {i ? <span style={{ color: code.punct }}>, </span> : null}
                    <span style={{ color: code.key }}>{key}</span>
                    <span style={{ color: code.punct }}>: </span>
                    {folds(value) ? <span style={{ color: g.mute }}>{Array.isArray(value) ? "[…]" : "{…}"}</span> : <JsonValue value={value} />}
                </Fragment>
            ))}
            <span style={{ color: code.punct }}>{" }"}</span>
        </span>
    );
}

// A document as folding JSON ------------------------------------------------------------------------------------------

/**
 * Keys aligned in a column, values colored, objects folded with a line of what they hold. A value whose type drifts
 * from the one most documents have is orange (the event_time bug). `top` shows the first fields and folds the rest.
 */
export function JsonTree({ value, fields, prefix = "", open: openFirst = [], top, hide = [], dense = false, allOpen = false }: { value: Doc; fields: FieldInfo[]; prefix?: string; open?: string[]; top?: number; hide?: string[]; dense?: boolean; allOpen?: boolean }) {
    const [open, setOpen] = useState<Set<string>>(() => new Set(allOpen ? allPaths(value, prefix) : openFirst));
    const [more, setMore] = useState(false);
    const toggle = (path: string) =>
        setOpen((current) => {
            const next = new Set(current);
            if (next.has(path)) next.delete(path);
            else next.add(path);
            return next;
        });
    const entries = Object.entries(value).filter(([key]) => !hide.includes(key));
    // The plain fields first, then the folded ones: a card reads its facts before its nested objects.
    const ordered = top === undefined ? entries : [...entries.filter(([, v]) => !folds(v)), ...entries.filter(([, v]) => folds(v))];
    // One hidden field is not worth a button: show it.
    const plainCount = ordered.filter(([, v]) => !folds(v)).length;
    const cut = top === undefined || more || plainCount <= top + 1 ? null : top;
    const shown = cut === null ? ordered : [...ordered.filter(([, v]) => !folds(v)).slice(0, cut), ...ordered.filter(([, v]) => folds(v))];
    const hidden = ordered.length - shown.length;
    return (
        <div className={`${mono} min-w-0 text-[12.5px]`}>
            <Rows entries={shown} prefix={prefix} depth={0} fields={fields} open={open} toggle={toggle} dense={dense} />
            {hidden > 0 ? (
                <button type="button" onClick={() => setMore(true)} className="ml-3 mt-0.5 h-6 rounded-md px-1.5 font-system text-[12px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.mute }}>
                    {hidden} more {hidden === 1 ? "field" : "fields"}
                </button>
            ) : null}
        </div>
    );
}

function allPaths(value: unknown, prefix = ""): string[] {
    if (!isObj(value) && !Array.isArray(value)) return [];
    return Object.entries(value).flatMap(([key, inner]) => (folds(inner) ? [`${prefix}${key}`, ...allPaths(inner, `${prefix}${key}.`)] : []));
}

function Rows({ entries, prefix, depth, fields, open, toggle, dense }: { entries: [string, unknown][]; prefix: string; depth: number; fields: FieldInfo[]; open: Set<string>; toggle: (path: string) => void; dense: boolean }) {
    const keyWidth = Math.min(22, Math.max(4, ...entries.map(([key]) => key.length)));
    return (
        <>
            {entries.map(([key, value]) => {
                const path = `${prefix}${key}`;
                const folding = folds(value);
                const isOpen = open.has(path);
                return (
                    <Fragment key={path}>
                        <div className={`flex min-w-0 items-center ${dense ? "h-[22px]" : "h-[24px]"}`} style={{ paddingLeft: depth * 16 }}>
                            <span className="flex w-4 shrink-0 justify-center">
                                {folding ? (
                                    <button type="button" aria-label={`${isOpen ? "Fold" : "Unfold"} ${key}`} aria-expanded={isOpen} onClick={() => toggle(path)} className="flex size-[16px] items-center justify-center rounded-[4px] transition-colors duration-150 hover:bg-[var(--press)]" style={{ color: g.mute }}>
                                        <ChevronRight size={12} strokeWidth={2} className={`transition-transform duration-150 ${isOpen ? "rotate-90" : ""}`} />
                                    </button>
                                ) : null}
                            </span>
                            {folding ? (
                                <button type="button" onClick={() => toggle(path)} className="ml-1 shrink-0 truncate text-left" style={{ color: code.key, width: `${keyWidth}ch` }}>
                                    {key}
                                </button>
                            ) : (
                                <span className="ml-1 shrink-0 truncate" title={key} style={{ color: code.key, width: `${keyWidth}ch` }}>
                                    {key}
                                </span>
                            )}
                            <span className="ml-[2ch] min-w-0 flex-1 overflow-hidden whitespace-nowrap" style={{ maskImage: fade, WebkitMaskImage: fade }}>
                                {folding ? (
                                    isOpen ? (
                                        <span className="font-system text-[12px]" style={{ color: g.mute }}>
                                            {countWord(value)}
                                        </span>
                                    ) : (
                                        <button type="button" onClick={() => toggle(path)} className="text-left">
                                            <DocLine doc={value} className="text-[12px] opacity-80" />
                                        </button>
                                    )
                                ) : (
                                    <JsonValue value={value} drift={driftOf(fields, path, value)} />
                                )}
                            </span>
                        </div>
                        {folding && isOpen ? <Rows entries={Object.entries(value as Record<string, unknown>)} prefix={`${path}.`} depth={depth + 1} fields={fields} open={open} toggle={toggle} dense={dense} /> : null}
                    </Fragment>
                );
            })}
        </>
    );
}

/** The first date at the top of a document: when it arrived. Shown in a card's head, and not again in its body. */
export function headTime(doc: Doc): { key: string; iso: string } | null {
    for (const [key, value] of Object.entries(doc)) {
        const date = dateOf(value);
        if (date) return { key, iso: date };
    }
    return null;
}

/** The fields of a document whose value drifts from the type most documents have. */
export function driftsIn(doc: Doc, fields: FieldInfo[], prefix = ""): string[] {
    return Object.entries(doc).flatMap(([key, value]) => (isObj(value) && !dateOf(value) && !oidOf(value) ? driftsIn(value, fields, `${prefix}${key}.`) : driftOf(fields, `${prefix}${key}`, value) ? [`${prefix}${key}`] : []));
}

// A card -----------------------------------------------------------------------------------------------------------------

export function DocCard({ doc, index, fields, selected, onSelect, density = "calm", top = 5, className = "" }: { doc: Doc; index: number; fields: FieldInfo[]; selected: boolean; onSelect: (key: string) => void; density?: "calm" | "dense"; top?: number; className?: string }) {
    const key = docKey(doc, index);
    const time = headTime(doc);
    const oid = oidOf(doc._id);
    const drifts = driftsIn(doc, fields);
    return (
        <article
            aria-label={`Document ${oid ?? key}`}
            className={`group rounded-[12px] transition-[background-color,box-shadow] duration-150 ${density === "calm" ? "px-4 pb-3 pt-2.5" : "px-3 pb-2 pt-1.5"} ${className}`}
            style={{ background: selected ? "rgba(255,255,255,0.06)" : "rgba(255,255,255,0.028)", boxShadow: selected ? "inset 0 0 0 1px rgba(255,255,255,0.16)" : "inset 0 0 0 1px rgba(255,255,255,0.035)" }}
        >
            <button type="button" onClick={() => onSelect(key)} aria-pressed={selected} className={`-mx-1.5 flex w-[calc(100%+12px)] items-center gap-2.5 rounded-[7px] px-1.5 text-left transition-colors duration-150 hover:bg-[var(--tint)] ${density === "calm" ? "mb-1.5 h-7" : "mb-1 h-6"}`}>
                <span className={`${mono} text-[12px]`} style={{ color: g.soft }} title={oid ? `ObjectId("${oid}")` : undefined}>
                    {oid ? shortId(oid) : typeof doc._id === "number" ? `_id ${doc._id}` : `_id ${JSON.stringify(doc._id)}`}
                </span>
                {drifts.length ? (
                    <span className="inline-flex items-center gap-1 text-[11.5px]" style={{ color: g.apricot }} title={`${drifts.join(", ")}: not the type most documents have`}>
                        <span aria-hidden className="size-[6px] rounded-full" style={{ background: g.apricot }} />
                        {drifts.map((path) => `${path} is ${typeWord(typeOf(getPath(doc, path)))}`).join(", ")}
                    </span>
                ) : null}
                {time ? (
                    <span className="ml-auto text-[12px] tabular-nums" style={{ color: g.mute }} title={`${time.key}: ${fmt.utc(time.iso)}`}>
                        {fmt.local(time.iso)}
                    </span>
                ) : null}
            </button>
            <JsonTree value={doc} fields={fields} top={top} hide={["_id", ...(time ? [time.key] : [])]} dense={density === "dense"} />
        </article>
    );
}

// The grid: the fields most documents share, a nested value as {…} that opens ---------------------------------------------

const widthOf = (field: FieldInfo) => (field.path === "_id" ? 156 : field.types[0].type === "date" ? 128 : field.types[0].type === "object" ? 128 : field.types[0].type === "string" ? 124 : 132);

export function DocGrid({ docs, fields, columns: columnFields, selected, onSelect, nested, setNested, onMore, density = "calm", footer, className = "" }: { docs: Doc[]; fields: FieldInfo[]; columns: FieldInfo[]; selected: string | null; onSelect: (key: string) => void; nested: { key: string; field: string } | null; setNested: (value: { key: string; field: string } | null) => void; onMore: () => void; density?: "calm" | "dense"; footer?: React.ReactNode; className?: string }) {
    const [anchor, setAnchor] = useState<{ rect: DOMRect; vars: React.CSSProperties } | null>(null);
    const root = useRef<HTMLDivElement>(null);
    // A state opened from the URL has no click: find the cell it names.
    useLayoutEffect(() => {
        if (!nested || anchor) return;
        const element = root.current?.querySelector<HTMLElement>(`[data-nested="${nested.key}:${nested.field}"]`);
        if (element) setAnchor({ rect: element.getBoundingClientRect(), vars: carriedVars(element) });
    }, [nested, anchor]);
    const columns: GridColumn<Doc>[] = columnFields.map((field) => {
        const second = field.types[1];
        const drifting = field.types[0].share < 0.995 && second && second.type !== "null" && !(["int", "double"].includes(second.type) && ["int", "double"].includes(field.types[0].type));
        return {
            key: field.path,
            label: field.path,
            type: field.types[0].type === "object" ? "object" : typeWord(field.types[0].type),
            width: widthOf(field),
            mark: drifting ? <span role="img" aria-label={`${Math.round(second.share * 100)} percent ${typeWord(second.type)}s`} title={`${typeWord(field.types[0].type)} in ${Math.round(field.types[0].share * 100)} percent, ${typeWord(second.type)} in ${Math.round(second.share * 100)} percent`} className="mr-0.5 size-[6px] shrink-0 rounded-full" style={{ background: g.apricot }} /> : undefined,
            render: (doc, index) => {
                const value = doc[field.path];
                if (folds(value)) {
                    const key = docKey(doc, index);
                    const on = nested?.key === key && nested.field === field.path;
                    return (
                        <button
                            type="button"
                            data-nested={`${key}:${field.path}`}
                            aria-expanded={on}
                            aria-label={`Open ${field.path}, ${countWord(value)}`}
                            onClick={(event) => {
                                event.stopPropagation();
                                if (on) {
                                    setNested(null);
                                    setAnchor(null);
                                    return;
                                }
                                setNested({ key, field: field.path });
                                setAnchor({ rect: event.currentTarget.getBoundingClientRect(), vars: carriedVars(event.currentTarget) });
                            }}
                            className={`${mono} -ml-1 inline-flex h-[22px] items-center gap-1.5 rounded-[6px] px-1.5 text-[12px] transition-colors duration-150 hover:bg-white/[0.1]`}
                            style={{ background: on ? "rgba(255,255,255,0.12)" : "rgba(255,255,255,0.055)", color: g.soft }}
                        >
                            {Array.isArray(value) ? "[…]" : "{…}"}
                            <span className="font-system text-[11.5px]" style={{ color: g.mute }}>
                                {countWord(value)}
                            </span>
                        </button>
                    );
                }
                return (
                    <span className={`${mono} text-[12.5px]`}>
                        <JsonValue value={value} drift={driftOf(fields, field.path, value)} />
                    </span>
                );
            },
        };
    });
    const open = nested ? docs.find((doc, i) => docKey(doc, i) === nested.key) : null;
    return (
        <div ref={root} className={`flex min-h-0 flex-col ${className}`}>
            <Grid columns={columns} rows={docs} rowKey={(doc, i) => docKey(doc, i)} selected={selected} onSelect={(key) => onSelect(key)} density={density} numbered onEndReached={onMore} footer={footer} className="h-full" />
            {nested && anchor && open ? (
                <NestedPopover
                    anchor={anchor.rect}
                    vars={anchor.vars}
                    title={nested.field}
                    value={open[nested.field] as Doc}
                    fields={fields}
                    onClose={() => {
                        setNested(null);
                        setAnchor(null);
                    }}
                />
            ) : null}
        </div>
    );
}

function NestedPopover({ anchor, vars, title, value, fields, onClose }: { anchor: DOMRect; vars: React.CSSProperties; title: string; value: Doc; fields: FieldInfo[]; onClose: () => void }) {
    const ref = useDismiss<HTMLDivElement>(true, onClose);
    const width = 440;
    const left = Math.max(8, Math.min(anchor.left - 8, window.innerWidth - width - 8));
    const below = anchor.bottom + 6;
    const top = below + 300 > window.innerHeight ? Math.max(8, anchor.top - 306) : below;
    return createPortal(
        <div ref={ref} role="dialog" aria-label={title} className="fixed z-[200] rounded-[12px] p-1.5 font-system" style={{ ...vars, left, top, width, background: g.menu, boxShadow: floatShadow, color: g.text }}>
            <div className="flex h-8 items-center gap-2 pl-2.5">
                <span className={`${mono} text-[12.5px]`} style={{ color: code.key }}>
                    {title}
                </span>
                <span className="text-[12px]" style={{ color: g.mute }}>
                    {countWord(value)}
                </span>
                <IconButton label="Close" icon={X} onClick={onClose} size={26} className="ml-auto" />
            </div>
            <div className="max-h-[300px] overflow-auto px-2.5 pb-2">
                <JsonTree value={value} fields={fields} prefix={`${title}.`} allOpen />
            </div>
        </div>,
        document.body,
    );
}

// Raw JSON: the result as one array, only the lines in view drawn ---------------------------------------------------------

export function RawJson({ docs, fields, onMore, more, className = "" }: { docs: Doc[]; fields: FieldInfo[]; onMore: () => void; more: boolean; className?: string }) {
    const lines = useMemo(() => {
        const out: { text: string; drift: string | null }[] = [{ text: "[", drift: null }];
        docs.forEach((doc, i) => {
            const stack: string[] = [];
            const body = ejson(doc).split("\n");
            body.forEach((line, j) => {
                const match = /^(\s*)"([^"]+)": (.*?),?$/.exec(line);
                let drift: string | null = null;
                if (match) {
                    const depth = match[1].length / 2 - 1;
                    stack.length = Math.max(0, depth);
                    const raw = match[3];
                    if (raw.endsWith("{") || raw.endsWith("[")) stack[depth] = match[2];
                    else {
                        try {
                            drift = driftOf(fields, [...stack.slice(0, depth), match[2]].join("."), JSON.parse(raw) as unknown);
                        } catch {
                            drift = null;
                        }
                    }
                }
                out.push({ text: `  ${line}${j === body.length - 1 && i < docs.length - 1 ? "," : ""}`, drift });
            });
        });
        out.push({ text: "]", drift: null });
        return out;
    }, [docs, fields]);
    const scroller = useRef<HTMLDivElement>(null);
    const [view, setView] = useState({ top: 0, height: 800 });
    useLayoutEffect(() => {
        const element = scroller.current;
        if (!element) return;
        const update = () => setView({ top: element.scrollTop, height: element.clientHeight });
        update();
        element.addEventListener("scroll", update, { passive: true });
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => {
            element.removeEventListener("scroll", update);
            observer.disconnect();
        };
    }, []);
    const height = 20;
    const first = Math.max(0, Math.floor(view.top / height) - 30);
    const last = Math.min(lines.length, Math.ceil((view.top + view.height) / height) + 30);
    const near = last >= lines.length - 60;
    useEffect(() => {
        if (near && more) onMore();
    }, [near, more, onMore]);
    const gutter = String(lines.length).length;
    return (
        <div ref={scroller} role="region" aria-label="Raw JSON" tabIndex={0} className={`relative min-h-0 overflow-auto outline-none [scrollbar-width:thin] ${className}`}>
            <div className={`${mono} relative py-3 text-[12.5px]`} style={{ height: lines.length * height + 24 }}>
                {lines.slice(first, last).map((line, offset) => {
                    const index = first + offset;
                    return (
                        <div key={index} className="absolute left-0 right-0 flex whitespace-pre" style={{ top: 12 + index * height, height, lineHeight: `${height}px`, background: line.drift ? "rgba(242,166,90,0.07)" : undefined }} title={line.drift ?? undefined}>
                            <span className="sticky left-0 shrink-0 select-none pl-4 pr-4 text-right tabular-nums" style={{ width: `calc(${gutter}ch + 32px)`, color: g.faint, background: line.drift ? "#2a2520" : g.sheet }}>
                                {index + 1}
                            </span>
                            <JsonText text={line.text} drift={Boolean(line.drift)} />
                        </div>
                    );
                })}
            </div>
        </div>
    );
}

/** JSON text, colored token by token. A drifting line has its value in orange. */
export function JsonText({ text, drift = false }: { text: string; drift?: boolean }) {
    return (
        <>
            {tokens(text).map((token, i) => (
                <span key={i} style={{ color: token.kind === "space" ? undefined : drift && token.kind === "str" ? g.apricot : code[token.kind] }}>
                    {token.text}
                </span>
            ))}
        </>
    );
}

// The query bar's input, with the completion menu of 12.7 ---------------------------------------------------------------

type MenuState = { answer: SuggestAnswer; index: number; left: number; top: number; vars: React.CSSProperties };

const kindOf: Record<Suggestion["kind"], CompletionItem["kind"]> = { field: "field", operator: "operator", value: "value" };
const typeColors: Record<string, string> = { int: hues[0], double: hues[6], string: hues[2], date: hues[3], object: hues[7], array: hues[1], null: g.faint, objectId: hues[4], bool: hues[5] };

function detailOf(item: Suggestion): React.ReactNode {
    if (item.kind === "field" && item.field) {
        const field = item.field;
        return (
            <div className="space-y-2.5">
                <div className={`${mono} break-all text-[12.5px]`} style={{ color: code.key }}>
                    {field.path}
                </div>
                <SplitBar label={`Types of ${field.path}`} parts={field.types.map((type) => ({ label: typeWord(type.type), share: type.share, color: field.types.length > 1 && type !== field.types[0] && type.type !== "null" ? g.apricot : (typeColors[type.type] ?? g.soft) }))} />
                <div className="space-y-0.5 text-[12px]">
                    {field.types.map((type) => (
                        <div key={type.type} className="flex justify-between gap-3">
                            <span style={{ color: field.types.length > 1 && type !== field.types[0] && type.type !== "null" ? g.apricot : g.soft }}>{typeWord(type.type)}</span>
                            <span className="tabular-nums" style={{ color: g.mute }}>
                                {(type.share * 100).toFixed(type.share < 0.1 ? 1 : 0)} percent
                            </span>
                        </div>
                    ))}
                </div>
                <p className="text-[12px]" style={{ color: g.mute }}>
                    {field.presence >= 0.995 ? "In every document of the sample." : `Missing in ${Math.round((1 - field.presence) * 100)} percent of the sample.`}
                    {field.indexed ? " Indexed." : ""}
                </p>
                {field.top.length ? (
                    <div className={`${mono} space-y-0.5 text-[12px]`}>
                        {field.top.slice(0, 3).map((value) => (
                            <div key={JSON.stringify(value.value)} className="flex justify-between gap-3">
                                <span className="truncate">
                                    <JsonValue value={value.value} />
                                </span>
                                <span className="font-system tabular-nums" style={{ color: g.mute }}>
                                    {fmt.int(value.count)}
                                </span>
                            </div>
                        ))}
                    </div>
                ) : null}
            </div>
        );
    }
    if (item.kind === "operator")
        return (
            <div className="space-y-1.5">
                <div className={`${mono} text-[12.5px]`} style={{ color: code.op }}>
                    {item.label}
                </div>
                <p>{item.doc}</p>
            </div>
        );
    if (item.share !== undefined && item.field)
        return (
            <div className="space-y-2">
                <div className={`${mono} text-[12.5px]`}>
                    <JsonValue value={JSON.parse(item.label) as unknown} />
                </div>
                <p>
                    {item.why}, for <span className={mono}>{item.field.path}</span>.
                </p>
            </div>
        );
    return item.doc ? <p>{item.doc}</p> : null;
}

/**
 * A part of the query (filter, sort, fields): JSON in the editor's colors, with the completion menu of 12.7.
 * The menu opens after a letter, a quote or a comma; ctrl-Space opens it anywhere; up and down move; Tab and Return
 * take a row; Escape closes. Taking a field offers its values next. Return with the menu closed runs the query.
 */
export function QueryInput({
    value,
    onChange,
    onRun,
    mode,
    fields,
    label,
    placeholder,
    invalid = false,
    complete = true,
    textClass = "text-[12.5px] leading-[20px]",
    padClass = "px-2.5 py-[6px]",
    className = "",
    openAt = null,
}: {
    value: string;
    onChange: (text: string) => void;
    onRun: () => void;
    mode: SuggestMode;
    fields: FieldInfo[];
    label: string;
    placeholder?: string;
    invalid?: boolean;
    complete?: boolean;
    textClass?: string;
    padClass?: string;
    className?: string;
    /** Opens the menu at the end of the text when the page opens (for a screenshot of the menu). */
    openAt?: boolean | null;
}) {
    const area = useRef<HTMLTextAreaElement>(null);
    const mirror = useRef<HTMLSpanElement>(null);
    const [menu, setMenu] = useState<MenuState | null>(null);
    const pending = useRef<{ cursor: number; chain: boolean } | null>(null);

    const place = useCallback(
        (text: string, cursor: number, force: boolean) => {
            if (!complete) return setMenu(null);
            const answer = suggest(text, cursor, fields, mode);
            const last = text[cursor - 1] ?? "";
            const wanted = answer && answer.items.length && (force || answer.typed.replace(/"/g, "").length > 0 || /[{,:"[\s]/.test(last)) && !/[}\]]/.test(last);
            if (!answer || !wanted) return setMenu(null);
            const element = area.current;
            const marker = mirror.current;
            if (!element || !marker) return;
            marker.textContent = text.slice(0, answer.from);
            const probe = document.createElement("span");
            probe.textContent = "​";
            marker.appendChild(probe);
            const rect = probe.getBoundingClientRect();
            marker.textContent = "";
            const width = window.innerWidth > 900 ? 340 + 6 + 260 : 340;
            const left = Math.max(8, Math.min(rect.left - 31, window.innerWidth - width - 8));
            const below = rect.bottom + 6;
            const top = below + 310 > window.innerHeight ? Math.max(8, rect.top - 316) : below;
            setMenu({ answer, index: 0, left, top, vars: carriedVars(element) });
        },
        [complete, fields, mode],
    );

    useLayoutEffect(() => {
        const next = pending.current;
        const element = area.current;
        if (!next || !element) return;
        pending.current = null;
        element.setSelectionRange(next.cursor, next.cursor);
        if (next.chain) place(value, next.cursor, true);
        else setMenu(null);
    }, [value, place]);

    // A screenshot state: the cursor at the end, the menu open.
    useEffect(() => {
        if (!openAt) return;
        const element = area.current;
        if (!element) return;
        element.focus();
        element.setSelectionRange(value.length, value.length);
        const id = requestAnimationFrame(() => place(value, value.length, true));
        return () => cancelAnimationFrame(id);
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [openAt]);

    const pick = (item: Suggestion) => {
        if (!menu) return;
        const { from, to } = menu.answer;
        const next = value.slice(0, from) + item.insert + (item.after ?? "") + value.slice(to);
        pending.current = { cursor: from + item.insert.length, chain: item.kind !== "value" };
        onChange(next);
    };

    const items: CompletionItem[] = (menu?.answer.items ?? []).slice(0, 40).map((item) => ({ id: item.id, kind: kindOf[item.kind], label: item.label, insert: item.insert, fact: item.fact, indexed: item.indexed, why: item.why, detail: detailOf(item) }));

    return (
        <div className={`relative min-w-0 ${className}`}>
            <div aria-hidden className={`${mono} ${textClass} ${padClass} pointer-events-none min-h-full whitespace-pre-wrap break-words`}>
                <JsonText text={value} />
                {"​"}
            </div>
            <span ref={mirror} aria-hidden className={`${mono} ${textClass} ${padClass} pointer-events-none invisible absolute inset-0 whitespace-pre-wrap break-words`} />
            <textarea
                ref={area}
                aria-label={label}
                aria-invalid={invalid || undefined}
                aria-autocomplete="list"
                aria-expanded={Boolean(menu)}
                spellCheck={false}
                autoCapitalize="off"
                autoCorrect="off"
                rows={1}
                value={value}
                placeholder={placeholder}
                onChange={(event) => {
                    onChange(event.target.value);
                    place(event.target.value, event.target.selectionStart, false);
                }}
                onKeyDown={(event) => {
                    const element = event.currentTarget;
                    const handled = completionKeys(event, {
                        open: Boolean(menu),
                        count: items.length,
                        index: menu?.index ?? 0,
                        setIndex: (index) => setMenu((current) => (current ? { ...current, index } : current)),
                        pick: () => {
                            const item = menu?.answer.items[menu.index];
                            if (item) pick(item);
                        },
                        close: () => setMenu(null),
                        openMenu: () => place(value, element.selectionStart, true),
                    });
                    if (handled) return;
                    if (event.key === "Enter" && !event.shiftKey) {
                        event.preventDefault();
                        setMenu(null);
                        onRun();
                    }
                }}
                onClick={() => setMenu(null)}
                onBlur={() => setMenu(null)}
                className={`${mono} ${textClass} ${padClass} absolute inset-0 h-full w-full resize-none overflow-hidden whitespace-pre-wrap break-words bg-transparent outline-none placeholder:[-webkit-text-fill-color:var(--mute)]`}
                style={{ color: "transparent", caretColor: g.text, WebkitTextFillColor: "transparent" }}
            />
            {menu && items.length
                ? createPortal(
                      <div data-completion className="font-system" style={{ ...menu.vars, position: "fixed", left: menu.left, top: menu.top, zIndex: 220 }}>
                          <CompletionMenu items={items} index={menu.index} typed={menu.answer.typed} onPick={(item) => pick(menu.answer.items.find((entry) => entry.id === item.id) ?? menu.answer.items[0])} onHover={(index) => setMenu((current) => (current ? { ...current, index } : current))} side={window.innerWidth > 900} />
                      </div>,
                      document.body,
                  )
                : null}
        </div>
    );
}

/** A part of the query, framed: a quiet field, orange when it is not valid. */
export function QueryField({ model, part, mode, label, placeholder, className = "", textClass, padClass, frame = true }: { model: DocsModel; part: "filter" | "sort" | "project"; mode: SuggestMode; label: string; placeholder: string; className?: string; textClass?: string; padClass?: string; frame?: boolean }) {
    const fields = useFields(model.collection);
    const invalid = model.error?.part === part;
    return (
        <QueryInput
            value={model.draft[part]}
            onChange={(text) => model.setPart(part, text)}
            onRun={() => model.run()}
            mode={mode}
            fields={fields}
            label={label}
            placeholder={placeholder}
            invalid={invalid}
            textClass={textClass}
            padClass={padClass}
            openAt={model.initialTyping?.part === part ? true : null}
            className={`${frame ? "rounded-[9px] transition-shadow duration-150 focus-within:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.18)]" : ""} ${className}`}
        />
    );
}

/** The limit: a number, or empty for none. */
export function LimitField({ model, className = "" }: { model: DocsModel; className?: string }) {
    const invalid = model.error?.part === "limit";
    return (
        <input
            aria-label="Limit"
            aria-invalid={invalid || undefined}
            inputMode="numeric"
            value={model.draft.limit}
            placeholder="None"
            onChange={(event) => model.setPart("limit", event.target.value)}
            onKeyDown={(event) => {
                if (event.key === "Enter") model.run();
            }}
            className={`${mono} h-8 rounded-[9px] bg-transparent px-2.5 text-[12.5px] tabular-nums outline-none transition-shadow duration-150 placeholder:text-[var(--mute)] focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.18)] ${className}`}
            style={{ color: code.num, background: "rgba(255,255,255,0.05)", boxShadow: invalid ? `inset 0 0 0 1px ${g.apricot}` : undefined }}
        />
    );
}

export function useFields(collection: string) {
    return useMemo(() => fieldsOf(collection), [collection]);
}
export const gridFields = gridFieldsOf;

/** What is wrong with the query, said once, where it is. */
export function QueryProblem({ model, className = "" }: { model: DocsModel; className?: string }) {
    if (!model.error) return null;
    const where = model.error.part === "project" ? "Fields" : model.error.part === "filter" ? "Filter" : model.error.part === "sort" ? "Sort" : "Limit";
    return (
        <p role="alert" className={`flex items-center gap-1.5 text-[12.5px] ${className}`} style={{ color: g.apricot }}>
            <CircleAlert size={13} strokeWidth={stroke} aria-hidden />
            {where}: {model.error.message}. The documents below are from the last query that ran.
        </p>
    );
}

// The plan of the query ---------------------------------------------------------------------------------------------------

/** "Uses processing.status_1" or, in orange, "Reads every document". */
export function PlanWords({ plan, className = "" }: { plan: Plan; className?: string }) {
    if (plan.warn)
        return (
            <span className={`inline-flex items-center gap-1.5 ${className}`} style={{ color: g.apricot }} title={plan.hint}>
                <span aria-hidden className="size-[6px] rounded-full" style={{ background: g.apricot }} />
                Reads every document
            </span>
        );
    return (
        <span className={className} style={{ color: g.mute }} title={plan.hint}>
            {plan.index ? (
                <>
                    Uses <span className={mono}>{plan.index}</span>
                </>
            ) : (
                "No filter"
            )}
        </span>
    );
}

/** The plan in full: the stage, what it read for what it returned, and why. A full scan is orange (12.8.2). */
export function PlanFacts({ plan, total, dense = false }: { plan: Plan; total: number; dense?: boolean }) {
    const color = plan.warn ? g.apricot : g.soft;
    return (
        <div className={dense ? "space-y-2" : "space-y-3"}>
            <div className="flex items-baseline gap-2.5">
                <span className={`${mono} text-[12.5px] font-medium`} style={{ color }}>
                    {plan.stage}
                </span>
                {plan.index ? (
                    <span className={`${mono} text-[12px]`} style={{ color: g.mute }}>
                        {plan.index}
                    </span>
                ) : null}
                <span className="ml-auto text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {fmt.ms(plan.ms)}
                </span>
            </div>
            <div className="space-y-1">
                <div className="flex h-[6px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.06)" }} role="img" aria-label={`Read ${fmt.int(plan.examined)} of ${fmt.int(total)} documents, returned ${fmt.int(plan.returned)}`}>
                    <span className="h-full" style={{ width: `${(plan.returned / total) * 100}%`, background: g.text }} />
                    <span className="h-full" style={{ width: `${(Math.max(0, plan.examined - plan.returned) / total) * 100}%`, background: plan.warn ? g.apricot : "rgba(255,255,255,0.28)" }} />
                </div>
                <div className="flex justify-between text-[12px] tabular-nums" style={{ color: g.mute }}>
                    <span>
                        Read {fmt.int(plan.examined)}, returned {fmt.int(plan.returned)}
                    </span>
                    <span>of {fmt.int(total)}</span>
                </div>
            </div>
            <p className="text-[12.5px] leading-[1.5]" style={{ color: plan.warn ? g.apricot : g.soft }}>
                {plan.hint}
            </p>
        </div>
    );
}

// Indexes ----------------------------------------------------------------------------------------------------------------

/** How an index is read: its keys on one line, and whether it is used. Unused ones are orange (12.8.2). */
export function indexNote(index: { ops: number; since: string; bytes: number }) {
    return index.ops === 0 ? `Not used once since ${index.since}. It takes ${fmt.bytes(index.bytes)}, and every insert updates it.` : `${fmt.int(index.ops)} ${index.ops === 1 ? "use" : "uses"} since ${index.since}`;
}

// Stages of the aggregation ------------------------------------------------------------------------------------------------

export const stageMode = (stage: string): SuggestMode | null => (stage === "$match" ? "filter" : stage === "$sort" ? "sort" : stage === "$project" ? "project" : null);

export function StageInput({ model, stage, className = "", textClass, padClass }: { model: DocsModel; stage: Stage; className?: string; textClass?: string; padClass?: string }) {
    const fields = useFields(model.collection);
    const mode = stageMode(stage.stage);
    return (
        <QueryInput
            value={stage.body}
            onChange={(body) => model.editStages((list) => list.map((item) => (item.id === stage.id ? { ...item, body } : item)))}
            onRun={() => undefined}
            mode={mode ?? "filter"}
            complete={mode !== null}
            fields={fields}
            label={`Body of ${stage.stage}`}
            textClass={textClass}
            padClass={padClass}
            className={`rounded-[9px] transition-shadow duration-150 focus-within:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.18)] ${className}`}
        />
    );
}

export function AddStage({ model, compact = false }: { model: DocsModel; compact?: boolean }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    return (
        <>
            <Button tone="ghost" size="sm" icon={Plus} aria-haspopup="menu" aria-expanded={Boolean(anchor)} onClick={(event) => setAnchor(event.currentTarget.getBoundingClientRect())}>
                {compact ? "Stage" : "Add a stage"}
            </Button>
            {anchor ? (
                <Menu anchor={anchor} onClose={() => setAnchor(null)} width={300}>
                    {stageKinds.map((kind) => (
                        <MenuItem
                            key={kind.stage}
                            hint={kind.doc}
                            onClick={() => {
                                setAnchor(null);
                                model.editStages((list) => [...list, { id: `s${Date.now()}`, stage: kind.stage, body: kind.body, on: true }]);
                                model.setStageFocus(model.pipeline.length);
                            }}
                        >
                            <span className={mono}>{kind.stage}</span>
                        </MenuItem>
                    ))}
                </Menu>
            ) : null}
        </>
    );
}

export function RemoveStage({ model, stage }: { model: DocsModel; stage: Stage }) {
    return <IconButton label={`Remove ${stage.stage}`} icon={Trash2} size={26} onClick={() => model.editStages((list) => list.filter((item) => item.id !== stage.id))} />;
}

export const stageCount = (count: number, off: boolean) => (off ? "Off: passes every document on" : `${fmt.int(count)} ${count === 1 ? "document" : "documents"} out`);

// Send to agent ------------------------------------------------------------------------------------------------------------

export function tagOf(model: DocsModel): AgentTag {
    if (model.store === "firestore") {
        const docPath = model.fsPath.length % 2 === 0 ? model.fsPath : model.fsPath.slice(0, -1);
        if (!docPath.length) return { kind: "rows", label: `${model.fsRoot.name}: ${Math.min(20, model.fsRoot.docs.length)} documents`, detail: "The first documents of the collection, as JSON" };
        const id = docPath[docPath.length - 1];
        return { kind: "rows", label: `${docPath[docPath.length - 2]}/${id.length > 14 ? id.slice(0, 8) : id}: document`, detail: `The fields of ${docPath.join("/")}, read with the admin key` };
    }
    if (model.store === "dynamo") {
        const n = model.dynamoResult.items.length;
        return { kind: "rows", label: `${dynamoTable.name}: ${fmt.int(Math.min(n, 50))} ${n === 1 ? "item" : "items"}`, detail: model.dynamoResult.kind === "scan" ? "The first 50 items of the scan, as JSON" : "The key condition and the items, as JSON" };
    }
    if (model.tab === "aggregation") return { kind: "query", label: `${model.collection}: pipeline, ${model.pipeline.length} stages`, detail: "The stages and the first documents each one outputs" };
    if (model.tab === "indexes") return { kind: "structure", label: `${model.collection}: indexes`, detail: "Each index with its keys, size and uses since the server started" };
    if (model.selected) return { kind: "rows", label: `${model.collection}: 1 document`, detail: "As Extended JSON, from a Remote connection" };
    const n = Math.min(20, model.result.docs.length);
    return { kind: "rows", label: `${model.collection}: ${n} ${n === 1 ? "document" : "documents"}`, detail: `The filter ${model.applied.filter.trim() || "{}"} and the first ${n} documents, as Extended JSON` };
}

// The connection ------------------------------------------------------------------------------------------------------------

/** What the page reads with, said plainly: the read-only user, or the Firestore admin key that skips the rules (12.8.2). */
export function readsWith(store: Store): { text: string; warn: boolean } {
    if (store === "mongo") return { text: `Reads as ${connectionSettings.mongo?.readOnlyUser ?? "a read-only user"}, from ${connectionSettings.mongo?.readOnlySource ?? ".env.local"}. Edits are off for this Remote connection.`, warn: false };
    if (store === "firestore") return { text: "Read with the admin key of the service account. It skips the project's security rules: you see every document, even the ones the app cannot read.", warn: true };
    return { text: "Get, query and scan only. Edits are off for this Remote connection.", warn: false };
}

export function ConnectionLine({ model, className = "" }: { model: DocsModel; className?: string }) {
    const connection = model.connection;
    return (
        <div className={`flex min-w-0 items-center gap-3 ${className}`}>
            <TagMark tag={connection.tag} size="sm" />
            <Source connection={connection} className="truncate" />
        </div>
    );
}

/** The facts of what is open: a collection's documents and size, a table's items. */
export function openFacts(model: DocsModel): string {
    if (model.store === "mongo") return `${fmt.int(model.info.documents)} documents, ${fmt.bytes(model.info.bytes)}`;
    if (model.store === "firestore") return `${firestore.collections.length} collections`;
    return `${fmt.int(dynamoTable.items)} items, ${fmt.bytes(dynamoTable.bytes)}`;
}

export const connectionOf = (store: Store) => connectionById.get(store);

// Firestore: where, orderBy and limit rows, then the columns ----------------------------------------------------------------------

export function FirestoreQuery({ model, layout = "row" }: { model: DocsModel; layout?: "row" | "stack" }) {
    const root = model.fsRoot;
    const fieldNames = useMemo(() => [...new Set(root.docs.slice(0, 200).flatMap((doc) => Object.keys(doc.fields)))], [root]);
    const query = model.fsQuery;
    const set = (next: Partial<typeof query>) => model.setFsQuery({ ...query, ...next });
    const setWhere = (id: string, change: Partial<FsWhere>) => set({ where: query.where.map((rule) => (rule.id === id ? { ...rule, ...change } : rule)) });
    const select = "h-8 rounded-[8px] bg-white/[0.05] px-2 text-[12.5px] outline-none hover:bg-white/[0.08] focus-visible:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]";
    return (
        <div className={layout === "row" ? "flex flex-wrap items-center gap-x-4 gap-y-2" : "space-y-2"} aria-label={`Query ${root.name}`} role="group">
            {query.where.map((rule) => (
                <div key={rule.id} className="flex items-center gap-1.5">
                    <span className="w-[52px] text-[12.5px]" style={{ color: g.mute }}>
                        where
                    </span>
                    <select aria-label="Field" value={rule.field} onChange={(event) => setWhere(rule.id, { field: event.target.value })} className={`${select} ${mono}`} style={{ colorScheme: "dark", color: code.key }}>
                        {fieldNames.map((name) => (
                            <option key={name} value={name}>
                                {name}
                            </option>
                        ))}
                    </select>
                    <select aria-label="Operator" value={rule.op} onChange={(event) => setWhere(rule.id, { op: event.target.value as FsWhere["op"] })} className={`${select} ${mono}`} style={{ colorScheme: "dark", color: code.op }}>
                        {fsOps.map((op) => (
                            <option key={op} value={op}>
                                {op}
                            </option>
                        ))}
                    </select>
                    <Field icon={null} aria-label="Value" value={rule.value} onChange={(event) => setWhere(rule.id, { value: event.target.value })} placeholder="value" className="w-[150px]" inputClassName={mono} />
                    <IconButton label="Remove this condition" icon={X} size={26} onClick={() => set({ where: query.where.filter((item) => item.id !== rule.id) })} />
                </div>
            ))}
            <div className="flex flex-wrap items-center gap-1.5">
                <Button tone="ghost" size="sm" icon={Plus} onClick={() => set({ where: [...query.where, { id: `w${Date.now()}`, field: fieldNames.includes("visibility") ? "visibility" : (fieldNames[0] ?? ""), op: "==", value: fieldNames.includes("visibility") ? "public" : "" }] })}>
                    where
                </Button>
                <span className="ml-2 text-[12.5px]" style={{ color: g.mute }}>
                    order by
                </span>
                <select aria-label="Order by" value={query.orderBy?.field ?? ""} onChange={(event) => set({ orderBy: event.target.value ? { field: event.target.value, dir: query.orderBy?.dir ?? "asc" } : null })} className={`${select} ${mono}`} style={{ colorScheme: "dark", color: query.orderBy ? code.key : g.mute }}>
                    <option value="">document id</option>
                    {fieldNames.map((name) => (
                        <option key={name} value={name}>
                            {name}
                        </option>
                    ))}
                </select>
                {query.orderBy ? (
                    <Segmented size="sm" label="Direction" value={query.orderBy.dir} onChange={(dir) => set({ orderBy: query.orderBy ? { ...query.orderBy, dir } : null })} options={[{ id: "asc", label: "asc" }, { id: "desc", label: "desc" }]} />
                ) : null}
                <span className="ml-2 text-[12.5px]" style={{ color: g.mute }}>
                    limit
                </span>
                <Field icon={null} aria-label="Limit" value={query.limit} onChange={(event) => set({ limit: event.target.value })} placeholder="None" className="w-[72px]" inputClassName={`${mono} tabular-nums`} />
            </div>
        </div>
    );
}

const fsValueColor = (value: unknown) => {
    const type = fsTypeOf(value);
    return type === "string" ? code.str : type === "number" ? code.num : type === "boolean" || type === "null" ? code.lit : type === "reference" ? hues[0] : code.plain;
};

function FsValue({ value, onOpen }: { value: unknown; onOpen: (path: string[]) => void }) {
    const type = fsTypeOf(value);
    if (type === "reference") {
        const ref = refOf(value) ?? "";
        return (
            <button type="button" onClick={() => onOpen(ref.split("/"))} className="truncate rounded-[4px] text-left underline decoration-[rgba(143,184,232,0.4)] underline-offset-[3px] hover:decoration-[rgba(143,184,232,0.9)]" style={{ color: hues[0] }} title={`Open ${ref}`}>
                {ref}
            </button>
        );
    }
    if (type === "timestamp") {
        const date = dateOf(value) ?? "";
        return (
            <span title={fmt.utc(date)} style={{ color: code.plain }}>
                {fmt.local(date)}
            </span>
        );
    }
    if (type === "array" || type === "map") return <JsonValue value={value} />;
    return <span style={{ color: fsValueColor(value) }}>{type === "string" ? `"${String(value)}"` : String(value)}</span>;
}

type FsColumn = { kind: "root" } | { kind: "docs"; path: string } | { kind: "doc"; path: string };

/**
 * Firestore's nesting as columns, like Finder (12.8.2): collections, the documents of one, a document's fields and
 * sub-collections, the documents of a sub-collection, and so on to the right. A reference opens where it points.
 */
export function FirestoreColumns({ model, width = 264, docWidth = 340, density = "calm", showRoot = true, className = "" }: { model: DocsModel; width?: number; docWidth?: number; density?: "calm" | "dense"; showRoot?: boolean; className?: string }) {
    const path = model.fsPath;
    const columns: FsColumn[] = [{ kind: "root" }];
    for (let i = 0; i < path.length; i++) columns.push(i % 2 === 0 ? { kind: "docs", path: path.slice(0, i + 1).join("/") } : { kind: "doc", path: path.slice(0, i + 1).join("/") });
    const strip = useRef<HTMLDivElement>(null);
    useLayoutEffect(() => {
        strip.current?.scrollTo({ left: strip.current.scrollWidth });
    }, [path.length]);
    const [pages, setPages] = useState<Record<string, number>>({});
    const row = density === "calm" ? "h-8" : "h-7";
    return (
        <div ref={strip} className={`flex min-h-0 overflow-x-auto [scrollbar-width:thin] ${className}`}>
            {columns.map((column, i) => {
                if (!showRoot && column.kind === "root") return null;
                const selectedChild = path[i];
                const shell = (title: React.ReactNode, aside: React.ReactNode, body: React.ReactNode, w: number) => (
                    <section key={`${i}:${column.kind}:${"path" in column ? column.path : ""}`} aria-label={typeof title === "string" ? title : undefined} className="flex h-full shrink-0 flex-col" style={{ width: w, boxShadow: `inset -1px 0 0 ${g.line}` }}>
                        <header className="flex h-10 shrink-0 items-center gap-2 px-3">
                            <span className={`${mono} min-w-0 truncate text-[12.5px] font-medium`} style={{ color: g.text }}>
                                {title}
                            </span>
                            <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                {aside}
                            </span>
                        </header>
                        <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-3 [scrollbar-width:thin]">{body}</div>
                    </section>
                );
                const itemClass = (on: boolean) => `flex ${row} w-full items-center gap-2 rounded-[8px] px-2 text-left text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`;
                if (column.kind === "root")
                    return shell(
                        "fitfight-legacy",
                        "",
                        firestore.collections.map((item) => (
                            <button key={item.name} type="button" aria-current={selectedChild === item.name || undefined} onClick={() => model.openFs([item.name])} className={itemClass(selectedChild === item.name)}>
                                <Folder size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                                <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`}>{item.name}</span>
                                <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                    {fmt.int(item.documents)}
                                </span>
                            </button>
                        )),
                        width - 24,
                    );
                if (column.kind === "docs") {
                    const collection = fsCollection(column.path);
                    const docs = i === 1 ? fsRun(collection.docs, model.fsQuery) : collection.docs;
                    const page = pages[column.path] ?? 50;
                    const filtered = i === 1 && (model.fsQuery.where.length > 0 || model.fsQuery.limit.trim() !== "");
                    return shell(
                        collection.name,
                        filtered ? `${fmt.int(docs.length)} found` : fmt.int(collection.total),
                        <>
                            {docs.slice(0, page).map((doc) => (
                                <button key={doc.id} type="button" aria-current={selectedChild === doc.id || undefined} onClick={() => model.openFs([...column.path.split("/"), doc.id])} className={itemClass(selectedChild === doc.id)}>
                                    <FileJson size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                                    <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`}>{doc.id}</span>
                                    {typeof doc.fields.name === "string" || typeof doc.fields.displayName === "string" || typeof doc.fields.title === "string" ? (
                                        <span className="max-w-[45%] shrink-0 truncate text-[12px]" style={{ color: g.mute }}>
                                            {String(doc.fields.displayName ?? doc.fields.title ?? (doc.id.includes(String(doc.fields.name).toLowerCase().slice(0, 4)) ? "" : doc.fields.name))}
                                        </span>
                                    ) : null}
                                </button>
                            ))}
                            {docs.length > page ? (
                                <button type="button" onClick={() => setPages((all) => ({ ...all, [column.path]: page + 50 }))} className="mt-1 flex h-8 w-full items-center rounded-[8px] px-2 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: g.soft }}>
                                    Load more
                                    <span className="ml-auto tabular-nums" style={{ color: g.mute }}>
                                        {fmt.int(page)} of {fmt.int(i === 1 && !filtered ? collection.total : docs.length)}
                                    </span>
                                </button>
                            ) : null}
                            {!docs.length ? (
                                <p className="px-2 py-3 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                                    No document matches these conditions.
                                </p>
                            ) : null}
                        </>,
                        width,
                    );
                }
                const parts = column.path.split("/");
                const parent = fsCollection(parts.slice(0, -1).join("/"));
                const doc: FsDoc | undefined = parent.docs.find((item) => item.id === parts[parts.length - 1]);
                if (!doc) return shell(parts[parts.length - 1], "", <p className="px-2 py-3 text-[12.5px]" style={{ color: g.mute }}>This document is not in the first pages of {parent.name}.</p>, docWidth);
                return shell(
                    doc.id,
                    `${Object.keys(doc.fields).length} fields`,
                    <>
                        <dl className="px-2 pt-0.5">
                            {Object.entries(doc.fields).map(([name, value]) => (
                                <div key={name} className="grid min-h-7 grid-cols-[minmax(0,0.9fr)_minmax(0,1.6fr)_auto] items-center gap-x-3 py-[3px]">
                                    <dt className={`${mono} truncate text-[12.5px]`} style={{ color: code.key }} title={name}>
                                        {name}
                                    </dt>
                                    <dd className={`${mono} min-w-0 truncate text-[12.5px]`}>
                                        <FsValue value={value} onOpen={model.openFs} />
                                    </dd>
                                    <span className="text-[11.5px]" style={{ color: g.faint }}>
                                        {fsTypeOf(value)}
                                    </span>
                                </div>
                            ))}
                        </dl>
                        {doc.subcollections.length ? (
                            <div className="mt-3 px-0.5">
                                <h4 className="px-1.5 pb-1 text-[12px]" style={{ color: g.mute }}>
                                    Sub-collections
                                </h4>
                                {doc.subcollections.map((name) => (
                                    <button key={name} type="button" aria-current={selectedChild === name || undefined} onClick={() => model.openFs([...parts, name])} className={itemClass(selectedChild === name)}>
                                        <Folder size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                                        <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`}>{name}</span>
                                        <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                            {fmt.int(fsCollection([...parts, name].join("/")).total)}
                                        </span>
                                        <ChevronRight size={13} strokeWidth={stroke} className="shrink-0" style={{ color: g.faint }} aria-hidden />
                                    </button>
                                ))}
                            </div>
                        ) : null}
                    </>,
                    docWidth,
                );
            })}
            <div className="min-w-6 flex-1" aria-hidden />
        </div>
    );
}

// DynamoDB: read by key or by index, the warning before a scan, items grouped by partition key -------------------------------

const sortOps: { id: SortOp; label: string }[] = [
    { id: "any", label: "any" },
    { id: "=", label: "=" },
    { id: "begins_with", label: "begins with" },
    { id: "<", label: "<" },
    { id: ">", label: ">" },
];

export function DynamoForm({ model, layout = "row" }: { model: DocsModel; layout?: "row" | "stack" }) {
    const read = model.dynamoRead;
    const set = (change: Partial<typeof read>) => model.setDynamoRead({ ...read, ...change });
    const byToken = read.index === "by-token";
    const run = () => model.readDynamo(read);
    const select = `h-8 rounded-[8px] bg-white/[0.05] px-2 text-[12.5px] outline-none hover:bg-white/[0.08] focus-visible:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)] ${mono}`;
    const stack = layout === "stack";
    const label = (text: React.ReactNode) => (
        <span className={`shrink-0 text-[12.5px] ${stack ? "block pb-1" : ""}`} style={{ color: g.mute }}>
            {text}
        </span>
    );
    return (
        <form
            onSubmit={(event) => {
                event.preventDefault();
                run();
            }}
            className={stack ? "space-y-3" : "flex flex-wrap items-end gap-x-3 gap-y-2.5"}
            aria-label="Read by key"
        >
            <div className={stack ? "" : "flex flex-col"}>
                {label("Read from")}
                <Segmented size="sm" label="Read from" value={read.index} onChange={(index) => set({ index, key: "", sortOp: "any", sortValue: "" })} options={[{ id: "table", label: "Table" }, { id: "by-token", label: "Index by-token" }]} />
            </div>
            <label className={`${stack ? "block" : "flex min-w-[220px] flex-1 flex-col"}`}>
                {label(
                    <>
                        Partition key <span className={mono} style={{ color: code.key }}>{byToken ? "token" : dynamoTable.partitionKey.name}</span>
                    </>,
                )}
                <Field icon={null} aria-label={byToken ? "token" : dynamoTable.partitionKey.name} value={read.key} onChange={(event) => set({ key: event.target.value })} placeholder={byToken ? "A device token" : "A user_id"} inputClassName={`${mono} text-[12.5px]`} />
            </label>
            {byToken ? null : (
                <div className={stack ? "" : "flex flex-col"}>
                    {label(
                        <>
                            Sort key <span className={mono} style={{ color: code.key }}>{dynamoTable.sortKey.name}</span>
                        </>,
                    )}
                    <div className="flex items-center gap-1.5">
                        <select aria-label="Sort key condition" value={read.sortOp} onChange={(event) => set({ sortOp: event.target.value as SortOp })} className={select} style={{ colorScheme: "dark", color: code.op }}>
                            {sortOps.map((op) => (
                                <option key={op.id} value={op.id}>
                                    {op.label}
                                </option>
                            ))}
                        </select>
                        <Field icon={null} aria-label={dynamoTable.sortKey.name} disabled={read.sortOp === "any"} value={read.sortOp === "any" ? "" : read.sortValue} onChange={(event) => set({ sortValue: event.target.value })} placeholder={read.sortOp === "any" ? "every device" : "ios-"} className={stack ? "flex-1" : "w-[140px]"} inputClassName={`${mono} text-[12.5px]`} />
                    </div>
                </div>
            )}
            <div className={`flex items-center gap-1.5 ${stack ? "pt-1" : ""}`}>
                <Button type="submit" tone="primary" size="md">
                    Query
                </Button>
                <Button tone="ghost" onClick={() => model.setScanAsk(true)}>
                    Scan
                </Button>
            </div>
            {byToken ? (
                <p className={`text-[12px] ${stack ? "" : "basis-full"}`} style={{ color: g.mute }}>
                    by-token keeps only the keys: token, user_id and device_id. {fmt.int(dynamoTable.indexes[0].items)} items.
                </p>
            ) : null}
        </form>
    );
}

export function ScanSheet({ model }: { model: DocsModel }) {
    if (!model.scanAsk) return null;
    return (
        <Sheet
            title={`Scan reads all ${fmt.int(dynamoTable.items)} items, about ${fmt.int(dynamoTable.scanReadUnits)} read units`}
            detail={
                <>
                    A scan reads every item of {dynamoTable.name}, {fmt.bytes(dynamoTable.bytes)}, and the table is billed {dynamoTable.capacity.toLowerCase()} for each read unit. A query by <span className={mono}>user_id</span> reads only the items of one user, for half a read unit.
                </>
            }
            onClose={() => model.setScanAsk(false)}
            width={500}
            actions={
                <>
                    <Button tone="ghost" onClick={() => model.setScanAsk(false)}>
                        Cancel
                    </Button>
                    <Button tone="primary" onClick={model.scanDynamo}>
                        Scan {fmt.int(dynamoTable.items)} items
                    </Button>
                </>
            }
        />
    );
}

export function dynamoSummary(model: DocsModel): string {
    const result = model.dynamoResult;
    const units = result.readUnits === 0.5 ? "half a read unit" : `${fmt.int(result.readUnits)} read units`;
    return result.kind === "scan" ? `Scanned ${fmt.int(result.items.length)} items, ${units}, in ${fmt.ms(result.ms)}` : `${fmt.int(result.items.length)} ${result.items.length === 1 ? "item" : "items"}, ${units}, ${fmt.ms(result.ms)}`;
}

/** The items grouped by partition key, as NoSQL Workbench does. A group can be queried on its own. */
export function DynamoItems({ model, density = "calm" }: { model: DocsModel; density?: "calm" | "dense" }) {
    const result = model.dynamoResult;
    const groups = useMemo(() => {
        const map = new Map<string, DynamoItem[]>();
        for (const item of result.items) map.set(item.user_id, [...(map.get(item.user_id) ?? []), item]);
        return [...map.entries()];
    }, [result]);
    const keysOnly = model.dynamoRead.index === "by-token" && result.kind === "query";
    const columns = keysOnly ? ["device_id", "token"] : ["device_id", "platform", "app_version", "locale", "updated_at", "invalid_since", "token"];
    const widths: Record<string, string> = { device_id: "minmax(140px,1.1fr)", platform: "80px", app_version: "92px", locale: "64px", updated_at: "116px", invalid_since: "112px", token: "minmax(160px,1.6fr)" };
    const template = columns.map((column) => widths[column]).join(" ");
    const rowH = density === "calm" ? "h-9" : "h-7";
    if (!result.items.length)
        return (
            <p className="px-1 py-6 text-[13px] leading-[1.6]" style={{ color: g.mute }}>
                No item has this key. A partition key must match exactly: a <span className={mono}>user_id</span> is a uuid like <span className={mono}>{model.dynamoRead.index === "table" ? "2c835484-f3e3-4224-ac1e-89af9ed02560" : "the 64 letters of an iOS token"}</span>.
            </p>
        );
    return (
        <div className="min-w-[760px]" role="table" aria-label="Items by partition key">
            <div role="row" className={`grid items-center gap-x-4 px-3 ${density === "calm" ? "h-9" : "h-8"} text-[12px]`} style={{ gridTemplateColumns: template, color: g.mute }}>
                {columns.map((column) => (
                    <span key={column} role="columnheader" className={`${mono} truncate`}>
                        {column}
                    </span>
                ))}
            </div>
            {groups.slice(0, model.dynamoShown).map(([user, items]) => (
                <div key={user} role="rowgroup" className="mb-2">
                    <div className="group flex h-8 items-center gap-2.5 px-3">
                        <Database size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                        <span className={`${mono} text-[12.5px]`} style={{ color: code.str }}>
                            {user}
                        </span>
                        <span className="text-[12px]" style={{ color: g.mute }}>
                            {items.length} {items.length === 1 ? "item" : "items"}
                        </span>
                        {result.kind === "scan" ? (
                            <Button tone="ghost" size="sm" className="ml-auto opacity-0 transition-opacity duration-150 focus-visible:opacity-100 group-hover:opacity-100" onClick={() => model.readDynamo({ index: "table", key: user, sortOp: "any", sortValue: "" })}>
                                Query this key
                            </Button>
                        ) : null}
                    </div>
                    {items.map((item) => {
                        const key = `${item.user_id}/${item.device_id}`;
                        const on = model.dynamoSelected === key;
                        return (
                            <Fragment key={key}>
                                <button type="button" role="row" aria-expanded={on} onClick={() => model.setDynamoSelected(on ? null : key)} className={`grid w-full items-center gap-x-4 rounded-[8px] px-3 text-left text-[12.5px] transition-colors duration-150 ${rowH} ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`} style={{ gridTemplateColumns: template }}>
                                    {columns.map((column) => {
                                        const value = item[column];
                                        const date = column.endsWith("_at") || column === "invalid_since";
                                        return (
                                            <span key={column} role="cell" className={`${date ? "" : mono} min-w-0 truncate`} style={{ color: value === undefined ? g.faint : column === "invalid_since" ? g.red : column === "device_id" ? g.text : g.soft }} title={date && value ? fmt.utc(value) : value}>
                                                {value === undefined ? "" : date ? fmt.local(value) : value}
                                            </span>
                                        );
                                    })}
                                </button>
                                {on ? (
                                    <dl className="mx-3 mb-2 mt-1 grid grid-cols-[132px_minmax(0,1fr)_28px] gap-x-3 gap-y-1 rounded-[10px] px-3 py-2.5 text-[12.5px]" style={{ background: "rgba(255,255,255,0.03)" }}>
                                        {Object.entries(item).map(([name, value]) => (
                                            <Fragment key={name}>
                                                <dt className={`${mono} truncate`} style={{ color: code.key }}>
                                                    {name}
                                                    {name === dynamoTable.partitionKey.name ? <span className="ml-2 font-system text-[11.5px]" style={{ color: g.mute }}>partition key</span> : name === dynamoTable.sortKey.name ? <span className="ml-2 font-system text-[11.5px]" style={{ color: g.mute }}>sort key</span> : null}
                                                </dt>
                                                <dd className={`${mono} min-w-0 break-all`} style={{ color: code.str }}>
                                                    &quot;{value}&quot;
                                                </dd>
                                                <span className={`${mono} text-[11.5px]`} style={{ color: g.faint }}>
                                                    S
                                                </span>
                                            </Fragment>
                                        ))}
                                    </dl>
                                ) : null}
                            </Fragment>
                        );
                    })}
                </div>
            ))}
            {groups.length > model.dynamoShown ? (
                <div className="flex items-center gap-3 px-3 py-2">
                    <Button tone="quiet" size="sm" onClick={() => model.setDynamoShown(model.dynamoShown + 40)}>
                        Load more
                    </Button>
                    <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {fmt.int(model.dynamoShown)} of {fmt.int(groups.length)} users
                    </span>
                </div>
            ) : null}
        </div>
    );
}

/** The display name behind a user_id, when the profiles know it: shown beside the key, never sent as part of it. */
export const userName = dynamoName;

// Loading more as the list scrolls --------------------------------------------------------------------------------------------

/** At the end of a list: loads the next 200 when it comes into view, and says how many there are. */
export function MoreRow({ shown, total, onMore, noun = "documents", className = "" }: { shown: number; total: number; onMore: () => void; noun?: string; className?: string }) {
    const ref = useRef<HTMLDivElement>(null);
    useEffect(() => {
        const element = ref.current;
        if (!element || shown >= total) return;
        const observer = new IntersectionObserver((entries) => entries.some((entry) => entry.isIntersecting) && onMore(), { rootMargin: "400px" });
        observer.observe(element);
        return () => observer.disconnect();
    }, [shown, total, onMore]);
    return (
        <div ref={ref} className={`flex items-center gap-3 py-4 text-[12.5px] ${className}`} style={{ color: g.mute }}>
            {shown < total ? (
                <>
                    <Button tone="quiet" size="sm" onClick={onMore}>
                        Load more
                    </Button>
                    <span className="tabular-nums">
                        {fmt.int(shown)} of {fmt.int(total)} {noun}
                    </span>
                </>
            ) : (
                <span className="tabular-nums">
                    {total === 1 ? `The one ${noun.replace(/s$/, "")}` : `All ${fmt.int(total)} ${noun}`}
                </span>
            )}
        </div>
    );
}

export { typeOf };
