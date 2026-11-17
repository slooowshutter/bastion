"use client";

// B, Outline: the fields as a tree on the left, each with a small bar; one field at a time in depth on the right,
// with its large chart and, after a click on a part, its documents under it. Up and down move through the tree.

import { ChevronRight } from "lucide-react";
import { useCallback, useMemo, useRef, useState } from "react";
import { Button, fmt, g } from "../../kit";
import type { DocFilter, Field } from "./logic";
import { driftField, matching, partFilter, percent } from "./logic";
import {
    CollectionName,
    ConnectionLine,
    DocumentList,
    DriftSentence,
    FieldPath,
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

function TreeRow({ field, selected, folded, onSelect, onFold }: { field: Field; selected: boolean; folded: boolean | null; onSelect: () => void; onFold: () => void }) {
    return (
        <div
            role="treeitem"
            aria-selected={selected}
            aria-expanded={folded === null ? undefined : !folded}
            data-path={field.path}
            tabIndex={selected ? 0 : -1}
            onClick={onSelect}
            className={`group flex h-8 cursor-default items-center gap-1.5 rounded-lg pr-2.5 outline-none transition-colors duration-150 focus-visible:shadow-[inset_0_0_0_1px_var(--focus)] ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
            style={{ paddingLeft: 6 + field.depth * 14 }}
        >
            {folded !== null ? (
                <button
                    type="button"
                    aria-label={folded ? `Open ${field.path}` : `Fold ${field.path}`}
                    tabIndex={-1}
                    onClick={(event) => {
                        event.stopPropagation();
                        onFold();
                    }}
                    className="flex size-4 shrink-0 items-center justify-center rounded text-[var(--mute)] hover:text-[var(--text)]"
                >
                    <ChevronRight size={12} strokeWidth={2} className="transition-transform duration-150" style={{ transform: folded ? undefined : "rotate(90deg)" }} aria-hidden />
                </button>
            ) : (
                <span className="w-4 shrink-0" />
            )}
            <FieldPath field={field} size={12.5} full={false} className="flex-1" />
            <span className="w-[52px] shrink-0">
                <TypeBar field={field} filter={null} height={4} />
            </span>
        </div>
    );
}

function Detail({ field, filter, pick }: { field: Field; filter: DocFilter | null; pick: (filter: DocFilter | null) => void }) {
    const own = filter?.path === field.path ? filter : null;
    const odd = field.parts.find((part) => part.drift);
    return (
        <div className="max-w-[900px] px-10 pb-12 pt-6">
            <div className="flex items-start gap-3">
                <div className="min-w-0 flex-1">
                    <FieldPath field={field} size={16} className="block font-medium" />
                    <p className="mt-1 text-[12.5px]" style={{ color: g.mute }}>
                        {field.types.length > 1 ? `${field.types.length} types` : `${field.types[0].type === "object" ? "An object" : `Always ${field.types[0].type === "int" || field.types[0].type === "array" || field.types[0].type === "objectId" ? "an" : "a"} ${field.types[0].type}`}`}
                        {", "}
                        {field.present === 1000 ? "in every document" : `missing in ${percent(1 - field.presence)}`}
                    </p>
                </div>
                <ShapeToAgent filter={own} />
            </div>
            <TypeBar field={field} filter={filter} onPick={pick} height={10} className="mt-5" />
            <div className="mt-1.5 flex flex-wrap items-baseline justify-between gap-x-6 gap-y-1">
                <TypeWords field={field} filter={filter} onPick={pick} missing />
                <PresenceWords field={field} />
            </div>
            {field.drift ? <DriftSentence field={field} className="mt-4 max-w-[68ch]" /> : null}
            {odd && !own ? (
                <Button tone="primary" size="sm" className="mt-4" onClick={() => pick(partFilter(field, odd))}>
                    Show the {fmt.int(matching(partFilter(field, odd)).total)} documents
                </Button>
            ) : null}
            <div className="mt-8">
                <ValuesChart field={field} size="lg" filter={filter} onPick={pick} />
                <ValuesFact field={field} />
            </div>
            {own ? (
                <section className="mt-9" aria-label="Documents of the filter">
                    <FilterHead filter={own} onClose={() => pick(null)} />
                    <DocumentList filter={own} className="mt-4" />
                </section>
            ) : (
                <p className="mt-8 text-[12.5px]" style={{ color: g.mute }}>
                    A click on a part of the bar, a value or a column lists those documents here.
                </p>
            )}
        </div>
    );
}

export function VariantB({ state }: { state: string | null }) {
    const { fields, filter, pick, focus, setFocus } = useShapePage(state, driftField().path);
    const [folded, setFolded] = useState<Set<string>>(() => new Set());
    const visible = useMemo(() => fields.filter((field) => ![...folded].some((path) => field.path.startsWith(`${path}.`))), [fields, folded]);
    const field = fields.find((item) => item.path === focus) ?? fields[0];
    const tree = useRef<HTMLDivElement>(null);
    const select = useCallback(
        (path: string) => {
            setFocus(path);
            if (filter && filter.path !== path) pick(null);
            requestAnimationFrame(() => tree.current?.querySelector<HTMLElement>(`[data-path="${path}"]`)?.focus());
        },
        [filter, pick, setFocus],
    );
    const fold = (path: string) =>
        setFolded((current) => {
            const next = new Set(current);
            if (next.has(path)) next.delete(path);
            else next.add(path);
            return next;
        });
    const onKey = (event: React.KeyboardEvent) => {
        const at = visible.findIndex((item) => item.path === field.path);
        if (event.key === "ArrowDown" || event.key === "ArrowUp") {
            event.preventDefault();
            const next = visible[Math.max(0, Math.min(visible.length - 1, at + (event.key === "ArrowDown" ? 1 : -1)))];
            select(next.path);
        } else if ((event.key === "ArrowLeft" || event.key === "ArrowRight") && field.children.length) {
            event.preventDefault();
            if (folded.has(field.path) === (event.key === "ArrowRight")) fold(field.path);
        }
    };
    return (
        <div className="@container flex h-full min-h-0 flex-col">
            <header className="flex shrink-0 items-center gap-3 px-5 pb-3 pt-4">
                <CollectionName size="sm" />
                <ConnectionLine className="ml-2 hidden @min-[820px]:flex" />
                <span className="hidden text-[12px] @min-[1100px]:inline" style={{ color: g.mute }}>
                    {sizeWords}
                </span>
                <span className="flex-1" />
                <ViewSwitch />
                <ShapeToAgent filter={null} />
            </header>
            <div className="flex min-h-0 flex-1 gap-2 px-2 pb-2">
                <nav aria-label="Fields" className="flex w-[290px] shrink-0 flex-col rounded-[12px] @min-[1200px]:w-[320px]" style={{ background: "rgba(255,255,255,0.025)" }}>
                    <p className="shrink-0 px-4 pb-2 pt-3.5 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                        {fieldsWords(fields.length)}.
                    </p>
                    <div ref={tree} role="tree" aria-label="Fields of strava_webhooks_raw" onKeyDown={onKey} className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-2 [scrollbar-width:thin]">
                        {visible.map((item) => (
                            <TreeRow key={item.path} field={item} selected={item.path === field.path} folded={item.children.length ? folded.has(item.path) : null} onSelect={() => select(item.path)} onFold={() => fold(item.path)} />
                        ))}
                    </div>
                </nav>
                <main className="min-w-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    <Detail key={field.path} field={field} filter={filter} pick={pick} />
                </main>
            </div>
        </div>
    );
}
