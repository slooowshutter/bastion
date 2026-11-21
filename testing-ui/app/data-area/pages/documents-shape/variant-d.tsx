"use client";

// D, Findings: the page reads like a diagnosis. The field that changes type comes first, large, with its documents;
// then what the sample says in short lines (often missing, often null, always the same, always different); then
// every field, quiet, each opening its chart in place.

import { ChevronRight } from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import { Button, fmt, g } from "../../kit";
import { docs, findings, matching, partFilter, percent, type DocFilter, type Field } from "./logic";
import {
    CollectionName,
    ConnectionLine,
    DocumentList,
    DriftSentence,
    FieldPath,
    MatchCount,
    PresenceWords,
    QueryLine,
    ShapeToAgent,
    TypeBar,
    TypeLegend,
    TypeWords,
    ValuesChart,
    ValuesFact,
    ViewSwitch,
    fieldsWords,
    sizeWords,
    useShapePage,
} from "./parts";

const words = ["No", "One", "Two", "Three", "Four", "Five", "Six"];
const count = (n: number) => words[n] ?? fmt.int(n);

function DriftCard({ field, filter, pick }: { field: Field; filter: DocFilter | null; pick: (filter: DocFilter | null) => void }) {
    const odd = field.parts.find((part) => part.drift);
    const own = filter?.path === field.path ? filter : null;
    const total = odd ? matching(partFilter(field, odd)).total : 0;
    return (
        <article data-path={field.path} className="rounded-[16px] px-6 pb-5 pt-5" style={{ background: "rgba(242,166,90,0.055)", boxShadow: "inset 0 0 0 1px rgba(242,166,90,0.16)" }}>
            <div className="flex flex-wrap items-baseline gap-x-3 gap-y-1">
                <FieldPath field={field} size={15} className="font-medium" />
                <span className="text-[13px]" style={{ color: g.soft }}>
                    changes type
                </span>
                <PresenceWords field={field} className="ml-auto" />
            </div>
            <TypeBar field={field} filter={filter} onPick={pick} height={10} className="mt-4" />
            <TypeWords field={field} filter={filter} onPick={pick} className="mt-1" />
            <DriftSentence field={field} className="mt-4 max-w-[70ch]" />
            <div className="mt-5 max-w-[620px]">
                <ValuesChart field={field} size="md" filter={filter} onPick={pick} />
            </div>
            <div className="mt-5 flex flex-wrap items-center gap-2">
                {odd && !own ? (
                    <Button tone="primary" size="sm" onClick={() => pick(partFilter(field, odd))}>
                        Show the {fmt.int(total)} documents
                    </Button>
                ) : null}
                <ShapeToAgent filter={own ?? (odd ? partFilter(field, odd) : null)} />
                {own ? (
                    <Button tone="ghost" size="sm" onClick={() => pick(null)}>
                        Hide the documents
                    </Button>
                ) : null}
            </div>
            {own ? (
                <div className="mt-5">
                    <QueryLine filter={own} />
                    <MatchCount filter={own} className="mt-2" />
                    <div className="mt-3 max-h-[560px] overflow-y-auto rounded-[12px] [scrollbar-width:thin]">
                        <DocumentList filter={own} />
                    </div>
                </div>
            ) : null}
        </article>
    );
}

/** One line of a finding: the field, its small bar, and the fact. A click opens the field in the list below. */
function FindingRow({ field, fact, onOpen }: { field: Field; fact: React.ReactNode; onOpen: (path: string) => void }) {
    return (
        <li>
            <button type="button" onClick={() => onOpen(field.path)} className="grid w-full grid-cols-[minmax(0,1fr)_96px] items-center gap-x-4 rounded-[8px] px-2 py-1.5 text-left transition-colors duration-150 hover:bg-[var(--tint)] @min-[760px]:grid-cols-[minmax(0,240px)_96px_minmax(0,1fr)]">
                <FieldPath field={field} size={12.5} />
                <TypeBar field={field} filter={null} height={4} />
                <span className="col-span-2 truncate text-[12.5px] @min-[760px]:col-span-1" style={{ color: g.soft }}>
                    {fact}
                </span>
            </button>
        </li>
    );
}

function Finding({ title, children }: { title: string; children: React.ReactNode }) {
    return (
        <div className="grid grid-cols-1 gap-x-8 gap-y-1.5 py-3.5 @min-[760px]:grid-cols-[180px_minmax(0,1fr)]">
            <h3 className="pt-1.5 text-[13px] font-medium" style={{ color: g.text }}>
                {title}
            </h3>
            <ul className="-mx-2 min-w-0">{children}</ul>
        </div>
    );
}

function ListRow({ field, open, onToggle, filter, pick }: { field: Field; open: boolean; onToggle: () => void; filter: DocFilter | null; pick: (filter: DocFilter | null) => void }) {
    const own = filter?.path === field.path && !field.drift ? filter : null;
    return (
        <div data-path={field.path} className="rounded-[10px] transition-colors duration-150" style={{ background: open ? "rgba(255,255,255,0.03)" : undefined }}>
            <button type="button" aria-expanded={open} onClick={onToggle} className="grid w-full grid-cols-[16px_minmax(0,1fr)_120px] items-center gap-x-3 rounded-[10px] px-2 py-2 text-left hover:bg-[var(--tint)] @min-[760px]:grid-cols-[16px_minmax(0,1fr)_120px_150px]">
                <ChevronRight size={13} strokeWidth={2} className="transition-transform duration-150" style={{ color: g.mute, transform: open ? "rotate(90deg)" : undefined }} aria-hidden />
                <FieldPath field={field} size={12.5} />
                <TypeBar field={field} filter={null} height={4} />
                <span className="hidden text-right @min-[760px]:block">
                    <PresenceWords field={field} onlyMissing />
                </span>
            </button>
            {open ? (
                <div className="px-9 pb-4 pt-1">
                    <TypeBar field={field} filter={filter} onPick={pick} height={6} />
                    <div className="mt-1 flex flex-wrap items-baseline justify-between gap-x-4">
                        <TypeWords field={field} filter={filter} onPick={pick} missing />
                    </div>
                    <div className="mt-4 max-w-[560px]">
                        <ValuesChart field={field} size="md" filter={filter} onPick={pick} />
                        <div className="mt-1">
                            <ValuesFact field={field} />
                        </div>
                    </div>
                    {field.drift ? (
                        <p className="mt-3 text-[12.5px]" style={{ color: g.mute }}>
                            Its documents are in the finding at the top.
                        </p>
                    ) : null}
                    {own ? (
                        <div className="mt-4">
                            <div className="flex items-center gap-2">
                                <QueryLine filter={own} className="min-w-0 flex-1" />
                                <ShapeToAgent filter={own} />
                            </div>
                            <MatchCount filter={own} className="mt-2" />
                            <div className="mt-3 max-h-[480px] overflow-y-auto [scrollbar-width:thin]">
                                <DocumentList filter={own} />
                            </div>
                        </div>
                    ) : null}
                </div>
            ) : null}
        </div>
    );
}

export function VariantD({ state }: { state: string | null }) {
    const { fields, filter, pick, focus } = useShapePage(state);
    const found = useMemo(findings, []);
    const [open, setOpen] = useState<Set<string>>(() => new Set(focus && !fields.find((field) => field.path === focus)?.drift ? [focus] : []));
    const scroller = useRef<HTMLDivElement>(null);
    const reveal = (path: string) => {
        setOpen((current) => new Set(current).add(path));
        requestAnimationFrame(() => scroller.current?.querySelector(`[data-list="${path}"]`)?.scrollIntoView({ block: "start", behavior: "smooth" }));
    };
    useEffect(() => {
        if (focus && !fields.find((field) => field.path === focus)?.drift) requestAnimationFrame(() => scroller.current?.querySelector(`[data-list="${focus}"]`)?.scrollIntoView({ block: "start" }));
    }, [focus, fields]);
    const drift = found.drift[0];
    const headline = `${count(found.drift.length)} ${found.drift.length === 1 ? "field changes" : "fields change"} type, ${count(found.missing.length).toLowerCase()} ${found.missing.length === 1 ? "is" : "are"} often missing`;
    return (
        <div ref={scroller} className="@container h-full min-h-0 overflow-y-auto [scrollbar-width:thin]">
            <div className="mx-auto max-w-[920px] px-8 pb-16">
                <header className="flex items-start gap-3 pb-6 pt-5">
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
                <h2 className="text-balance text-[19px] font-medium tracking-[-0.015em]" style={{ color: g.text }}>
                    {headline}
                </h2>
                <p className="mt-1.5 text-[13px]" style={{ color: g.mute }}>
                    {fieldsWords(fields.length)}.
                </p>
                {drift ? (
                    <div className="mt-6">
                        <DriftCard field={drift} filter={filter} pick={pick} />
                    </div>
                ) : null}
                <div className="mt-6">
                    <Finding title="Often missing">
                        {found.missing.map((field) => (
                            <FindingRow key={field.path} field={field} onOpen={reveal} fact={`Missing in ${percent(1 - field.presence)}`} />
                        ))}
                    </Finding>
                    <Finding title="Often null">
                        {found.nulls.map((field) => {
                            const nulls = field.types.find((item) => item.type === "null")?.count ?? 0;
                            return <FindingRow key={field.path} field={field} onOpen={reveal} fact={`null in ${docs(nulls)}, ${percent(nulls / 1000)}`} />;
                        })}
                    </Finding>
                    <Finding title="Always the same">
                        {found.same.map((field) => (
                            <FindingRow key={field.path} field={field} onOpen={reveal} fact={field.values.kind === "single" ? field.values.value : ""} />
                        ))}
                    </Finding>
                    <Finding title="Always different">
                        {found.unique.map((field) => (
                            <FindingRow key={field.path} field={field} onOpen={reveal} fact={`${fmt.int(field.present)} distinct values`} />
                        ))}
                    </Finding>
                </div>
                <div className="mt-10 flex flex-wrap items-baseline gap-x-6 gap-y-2">
                    <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        Every field
                    </h2>
                    <TypeLegend fields={fields} className="ml-auto" />
                </div>
                <div className="mt-3 flex flex-col gap-0.5">
                    {fields.map((field) => (
                        <div key={field.path} data-list={field.path} className="scroll-mt-4">
                            <ListRow
                                field={field}
                                open={open.has(field.path)}
                                filter={filter}
                                pick={pick}
                                onToggle={() =>
                                    setOpen((current) => {
                                        const next = new Set(current);
                                        if (next.has(field.path)) next.delete(field.path);
                                        else next.add(field.path);
                                        return next;
                                    })
                                }
                            />
                        </div>
                    ))}
                </div>
            </div>
        </div>
    );
}
