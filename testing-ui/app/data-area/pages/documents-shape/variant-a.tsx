"use client";

// A, Field list: every field down one calm column, its bar and words on the left, its values on the right, read top
// to bottom like a report. Objects hold their fields in a soft block. The documents of a click open in a side panel.

import { useEffect, useRef } from "react";
import { g } from "../../kit";
import type { DocFilter, Field } from "./logic";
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
    TypeLegend,
    TypeWords,
    ValuesChart,
    ViewSwitch,
    fieldsWords,
    sizeWords,
    useShapePage,
} from "./parts";

type RowProps = { field: Field; filter: DocFilter | null; pick: (filter: DocFilter | null) => void; focus: string | null };

function FieldRow({ field, filter, pick, focus }: RowProps) {
    const on = focus === field.path || filter?.path === field.path;
    return (
        <div data-path={field.path} className="rounded-[12px] px-4 py-3.5 transition-colors duration-150" style={{ background: on ? "rgba(255,255,255,0.04)" : undefined }}>
            <div className="grid grid-cols-1 gap-x-10 gap-y-3 @min-[880px]:grid-cols-[minmax(0,340px)_minmax(0,1fr)]">
                <div className="min-w-0">
                    <div className="flex items-baseline justify-between gap-4">
                        <FieldPath field={field} size={13} />
                        <PresenceWords field={field} className="shrink-0" onlyMissing />
                    </div>
                    <TypeBar field={field} filter={filter} onPick={pick} className="mt-1" />
                    <TypeWords field={field} filter={filter} onPick={pick} className="mt-0.5" />
                </div>
                <div className="min-w-0 max-w-[520px] pt-0.5">
                    <ValuesChart field={field} size="sm" filter={filter} onPick={pick} />
                </div>
            </div>
            {field.drift ? <DriftSentence field={field} className="mt-3 max-w-[72ch]" /> : null}
        </div>
    );
}

function ObjectBlock({ field, fields, ...rest }: RowProps & { fields: Field[] }) {
    const children = fields.filter((item) => item.parent === field.path);
    return (
        <section data-path={field.path} className="rounded-[14px] py-1.5" style={{ background: "rgba(255,255,255,0.022)" }}>
            <div className="flex flex-wrap items-baseline gap-x-4 gap-y-1 px-4 pb-1 pt-2.5">
                <FieldPath field={field} size={13} />
                <span className="text-[12px]" style={{ color: g.mute }}>
                    An object of {children.length} fields
                </span>
                <span className="ml-auto">
                    <PresenceWords field={field} onlyMissing />
                </span>
            </div>
            <div className="px-0">
                {children.map((child) =>
                    child.values.kind === "object" ? (
                        <div key={child.path} className="mx-2 my-1.5">
                            <ObjectBlock field={child} fields={fields} {...rest} />
                        </div>
                    ) : (
                        <FieldRow key={child.path} field={child} {...rest} />
                    ),
                )}
            </div>
        </section>
    );
}

export function VariantA({ state }: { state: string | null }) {
    const { fields, filter, pick, focus } = useShapePage(state);
    const list = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (focus) list.current?.querySelector(`[data-path="${focus}"]`)?.scrollIntoView({ block: "center" });
    }, [focus]);
    const top = fields.filter((field) => field.parent === null);
    const rest = { filter, pick, focus };
    return (
        <div className="@container relative flex h-full min-h-0 flex-col">
            <div className="relative flex min-h-0 flex-1">
                <div ref={list} className="min-w-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    <div className="mx-auto max-w-[1160px] px-4 pb-12">
                        <header className="flex items-start gap-3 px-4 pb-2 pt-5">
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
                        <div className="sticky top-0 z-10 flex flex-wrap items-center gap-x-6 gap-y-2 px-4 pb-3 pt-3" style={{ background: g.sheet }}>
                            <p className="text-[12.5px]" style={{ color: g.soft }}>
                                {fieldsWords(fields.length)}
                            </p>
                            <TypeLegend fields={fields} className="ml-auto" />
                        </div>
                        <div className="flex flex-col gap-1">
                            {top.map((field) =>
                                field.values.kind === "object" ? (
                                    <div key={field.path} className="my-1.5">
                                        <ObjectBlock field={field} fields={fields} {...rest} />
                                    </div>
                                ) : (
                                    <FieldRow key={field.path} field={field} {...rest} />
                                ),
                            )}
                        </div>
                    </div>
                </div>
                {filter ? (
                    <aside
                        aria-label="Documents of the filter"
                        className="absolute inset-y-0 right-0 z-20 flex w-[440px] max-w-full flex-col @min-[1180px]:static @min-[1180px]:z-auto"
                        style={{ background: "#222221", boxShadow: `inset 1px 0 0 ${g.line}, -24px 0 48px -24px rgba(8,8,6,0.7)` }}
                    >
                        <FilterHead filter={filter} onClose={() => pick(null)} className="shrink-0 px-5 pb-3 pt-4" />
                        <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-3 pb-3 [scrollbar-width:thin]">
                            <DocumentList filter={filter} />
                        </div>
                    </aside>
                ) : null}
            </div>
        </div>
    );
}
