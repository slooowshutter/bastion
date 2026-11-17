"use client";

// E, As code: the shape written like a type you would declare, `event_time: int | string`, an optional key with its
// `?`, objects that fold like code. Each line opens its charts under it. The documents of a click slide over the
// code from the right, so the shape stays in view behind them.

import { ChevronRight } from "lucide-react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Fragment, useEffect, useRef, useState } from "react";
import { ease, floatShadow, g, mono } from "../../kit";
import { driftColor, driftField, partFilter, typeColor, type DocFilter, type Field } from "./logic";
import {
    CollectionName,
    ConnectionLine,
    DocumentList,
    DriftSentence,
    FilterHead,
    PresenceWords,
    ShapeToAgent,
    TypeBar,
    TypeWords,
    ValuesChart,
    ValuesFact,
    ViewSwitch,
    fieldsWords,
    sizeWords,
    useShapePage,
} from "./parts";

const indent = (depth: number) => 44 + depth * 22;

function Union({ field, filter, pick }: { field: Field; filter: DocFilter | null; pick: (filter: DocFilter | null) => void }) {
    return (
        <>
            {field.types.map((item, index) => {
                const part = field.parts.find((p) => p.type === item.type);
                return (
                    <Fragment key={item.type}>
                        {index ? <span style={{ color: g.faint }}> | </span> : null}
                        {part?.drift ? (
                            <button
                                type="button"
                                aria-pressed={filter?.partId === part.id}
                                aria-label={`${field.path} is a ${item.type} in ${part.count} documents of the sample. Show these documents`}
                                onClick={(event) => {
                                    event.stopPropagation();
                                    pick(partFilter(field, part));
                                }}
                                className="rounded-[4px] px-0.5 decoration-[rgba(242,166,90,0.6)] underline-offset-[3px] hover:underline"
                                style={{ color: driftColor, background: filter?.partId === part.id ? "rgba(242,166,90,0.16)" : "rgba(242,166,90,0.08)" }}
                            >
                                {item.type}
                            </button>
                        ) : (
                            <span style={{ color: item.type === "object" ? g.soft : typeColor[item.type] }}>{item.type === "object" ? "{" : item.type}</span>
                        )}
                    </Fragment>
                );
            })}
        </>
    );
}

function Line({ field, open, folded, onToggle, filter, pick }: { field: Field; open: boolean; folded: boolean; onToggle: () => void; filter: DocFilter | null; pick: (filter: DocFilter | null) => void }) {
    const object = field.values.kind === "object";
    const lit = open || filter?.path === field.path;
    return (
        <div data-path={field.path} className="group grid min-h-[28px] cursor-default grid-cols-[minmax(0,1fr)_88px] items-center gap-x-5 pr-5 transition-colors duration-150 hover:bg-[var(--tint)] @min-[860px]:grid-cols-[minmax(0,1fr)_96px_150px]" style={{ background: lit ? "rgba(255,255,255,0.04)" : undefined }} onClick={onToggle}>
            <span className="flex min-w-0 items-center whitespace-pre" style={{ paddingLeft: indent(field.depth) - 16 }}>
                <ChevronRight size={12} strokeWidth={2} aria-hidden className={`mr-1 shrink-0 transition-[transform,opacity] duration-150 ${open || folded ? "opacity-100" : "opacity-0 group-hover:opacity-100"}`} style={{ color: g.mute, transform: object ? (folded ? undefined : "rotate(90deg)") : open ? "rotate(90deg)" : undefined }} />
                <button
                    type="button"
                    aria-expanded={object ? !folded : open}
                    onClick={(event) => {
                        event.stopPropagation();
                        onToggle();
                    }}
                    className="rounded-[4px] outline-offset-2"
                    style={{ color: field.drift ? driftColor : g.text }}
                >
                    {field.name}
                </button>
                <span style={{ color: g.mute }}>{field.always ? "" : "?"}: </span>
                <span className="min-w-0 truncate">
                    <Union field={field} filter={filter} pick={pick} />
                    {object && folded ? <span style={{ color: g.mute }}> … {"}"}</span> : null}
                </span>
            </span>
            <TypeBar field={field} filter={filter} onPick={pick} height={4} />
            <span className="hidden text-right font-system @min-[860px]:block">{field.always ? null : <PresenceWords field={field} />}</span>
        </div>
    );
}

function Expansion({ field, filter, pick }: { field: Field; filter: DocFilter | null; pick: (filter: DocFilter | null) => void }) {
    return (
        <div className="py-1.5 pr-5 font-system" style={{ paddingLeft: indent(field.depth) }}>
            <div className="max-w-[680px] rounded-[10px] px-4 pb-4 pt-3.5" style={{ background: "rgba(255,255,255,0.035)" }}>
                <div className="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-1">
                    <TypeWords field={field} filter={filter} onPick={pick} missing />
                    <PresenceWords field={field} />
                </div>
                {field.drift ? <DriftSentence field={field} className="mt-2.5" /> : null}
                <div className="mt-4">
                    <ValuesChart field={field} size="md" filter={filter} onPick={pick} mapWidth={440} />
                    <div className="mt-1">
                        <ValuesFact field={field} />
                    </div>
                </div>
            </div>
        </div>
    );
}

function Closing({ depth }: { depth: number }) {
    return (
        <div className="flex h-[28px] items-center" style={{ paddingLeft: indent(depth), color: g.soft }}>
            {"}"}
        </div>
    );
}

export function VariantE({ state }: { state: string | null }) {
    const { fields, filter, pick, focus } = useShapePage(state, driftField().path);
    const [open, setOpen] = useState<string | null>(focus);
    const [folded, setFolded] = useState<Set<string>>(() => new Set());
    const reduced = useReducedMotion();
    const code = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (focus) requestAnimationFrame(() => code.current?.querySelector(`[data-path="${focus}"]`)?.scrollIntoView({ block: focus === driftField().path ? "nearest" : "center" }));
    }, [focus]);
    useEffect(() => {
        if (!filter) return;
        const onKey = (event: KeyboardEvent) => event.key === "Escape" && pick(null);
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [filter, pick]);
    const rows: React.ReactNode[] = [];
    const toggleFold = (path: string) =>
        setFolded((current) => {
            const next = new Set(current);
            if (next.has(path)) next.delete(path);
            else next.add(path);
            return next;
        });
    const draw = (field: Field) => {
        const object = field.values.kind === "object";
        const isFolded = folded.has(field.path);
        rows.push(<Line key={field.path} field={field} open={open === field.path} folded={isFolded} filter={filter} pick={pick} onToggle={() => (object ? toggleFold(field.path) : setOpen((current) => (current === field.path ? null : field.path)))} />);
        if (object && !isFolded) {
            fields.filter((item) => item.parent === field.path).forEach(draw);
            rows.push(<Closing key={`${field.path}:end`} depth={field.depth} />);
        } else if (!object && open === field.path) rows.push(<Expansion key={`${field.path}:open`} field={field} filter={filter} pick={pick} />);
    };
    fields.filter((field) => field.parent === null).forEach(draw);
    return (
        <div className="@container relative h-full min-h-0">
            <div ref={code} className="h-full overflow-y-auto [scrollbar-width:thin]">
                <div className="mx-auto max-w-[940px] px-6 pb-16">
                    <header className="flex items-start gap-3 px-2 pb-5 pt-5">
                        <div className="min-w-0 flex-1">
                            <CollectionName />
                            <div className="mt-1.5 flex flex-wrap items-center gap-x-4 gap-y-1">
                                <ConnectionLine />
                                <span className="text-[12px]" style={{ color: g.mute }}>
                                    {sizeWords}
                                </span>
                            </div>
                        </div>
                        <ViewSwitch />
                        <ShapeToAgent filter={null} />
                    </header>
                    <p className="px-2 pb-3 text-[12.5px]" style={{ color: g.soft }}>
                        {fieldsWords(fields.length)}.{" "}
                        <span style={{ color: g.mute }}>A key with a ? is missing in some documents. A click on a line shows its values.</span>
                    </p>
                    <div role="list" aria-label="The shape of strava_webhooks_raw" className={`${mono} overflow-hidden rounded-[14px] py-2.5 text-[13px]`} style={{ background: "rgba(255,255,255,0.025)" }}>
                        <div className="flex h-[28px] items-center" style={{ paddingLeft: 20, color: g.soft }}>
                            {"{"}
                        </div>
                        {rows}
                        <div className="flex h-[28px] items-center" style={{ paddingLeft: 20, color: g.soft }}>
                            {"}"}
                        </div>
                    </div>
                </div>
            </div>
            <AnimatePresence>
                {filter ? (
                    <motion.aside
                        key="documents"
                        aria-label="Documents of the filter"
                        initial={reduced ? false : { opacity: 0, x: 24 }}
                        animate={{ opacity: 1, x: 0 }}
                        exit={reduced ? { opacity: 0 } : { opacity: 0, x: 24 }}
                        transition={{ duration: 0.18, ease }}
                        className="absolute bottom-3 right-3 top-3 z-30 flex w-[460px] max-w-[calc(100%-24px)] flex-col overflow-hidden rounded-[14px]"
                        style={{ background: "#252524", boxShadow: floatShadow }}
                    >
                        <FilterHead filter={filter} onClose={() => pick(null)} className="shrink-0 px-5 pb-3 pt-4" />
                        <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-3 pb-3 [scrollbar-width:thin]">
                            <DocumentList filter={filter} />
                        </div>
                    </motion.aside>
                ) : null}
            </AnimatePresence>
        </div>
    );
}
