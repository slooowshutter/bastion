"use client";

// C, Profile grid: one dense row per field, to scan the whole shape at once: its bar, its types, how often it is
// there, its distinct values, a tiny chart and the facts in words. The chosen field opens in a drawer below, its
// chart on the left and the documents of a click on the right, like the results under a console.

import { X } from "lucide-react";
import { useMemo } from "react";
import { Grid, IconButton, fmt, g, mono, type GridColumn } from "../../kit";
import { docs, driftColor, percent, type DocFilter, type Field } from "./logic";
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
    ValuesFact,
    ViewSwitch,
    fieldsWords,
    sizeWords,
    useShapePage,
    valueColor,
} from "./parts";

/** The values of a field in a 24 px row: tiny columns for numbers and dates, words for the rest. */
function MicroValues({ field }: { field: Field }) {
    const values = field.values;
    if (values.kind === "numbers" || values.kind === "dates") {
        const max = Math.max(...values.bins.map((bin) => bin.count), field.drift ? (field.parts.find((part) => part.drift)?.count ?? 0) : 0, 1);
        const odd = field.parts.find((part) => part.drift);
        return (
            <span className="flex h-[20px] w-full items-end gap-px" aria-label={`Values of ${field.path}: ${values.range}`} role="img">
                {values.bins.map((bin) => (
                    <span key={bin.from} className="min-w-0 flex-1 rounded-t-[1.5px]" style={{ height: bin.count ? `${Math.max(8, (bin.count / max) * 100)}%` : 0, background: valueColor(field), opacity: 0.85 }} />
                ))}
                {odd ? <span className="ml-1.5 w-[5px] shrink-0 rounded-t-[1.5px]" style={{ height: `${Math.max(14, (odd.count / max) * 100)}%`, background: driftColor }} /> : null}
            </span>
        );
    }
    const text =
        values.kind === "top"
            ? values.values
                  .slice(0, 3)
                  .map((value) => value.value)
                  .join(", ")
            : values.kind === "places"
              ? values.places
                    .slice(0, 3)
                    .map((place) => place.name)
                    .join(", ")
              : values.kind === "single"
                ? values.value
                : values.kind === "unique"
                  ? "all different"
                  : `${values.children.length} fields`;
    const code = values.kind === "top" || values.kind === "single";
    return (
        <span className={`truncate ${code ? `${mono} text-[12px]` : "text-[12.5px]"}`} style={{ color: values.kind === "object" || values.kind === "unique" ? g.mute : g.soft }}>
            {text}
        </span>
    );
}

function summaryOf(field: Field): string {
    const values = field.values;
    if (values.kind === "numbers" || values.kind === "dates") return values.range;
    if (values.kind === "top") return `Most often ${values.values[0].value}, in ${docs(values.values[0].count)}`;
    if (values.kind === "places") return `${fmt.int(values.count)} starts, ${values.places[0].count} around ${values.places[0].name}`;
    if (values.kind === "single") return "The same in every document";
    if (values.kind === "unique") return "Every value is different";
    return `An object of ${values.children.length} fields`;
}

export function VariantC({ state }: { state: string | null }) {
    const { fields, filter, pick, focus, setFocus } = useShapePage(state);
    const field = fields.find((item) => item.path === focus) ?? null;
    const choose = (next: DocFilter | null) => {
        if (next) setFocus(next.path);
        pick(next);
    };
    const columns = useMemo<GridColumn<Field>[]>(
        () => [
            { key: "field", label: "Field", width: 250, render: (row) => <FieldPath field={row} size={12.5} /> },
            {
                key: "types",
                label: "Types",
                width: 300,
                render: (row) => (
                    <span className="flex w-full min-w-0 items-center gap-3">
                        <span className="w-[120px] shrink-0">
                            <TypeBar field={row} filter={filter} onPick={choose} height={5} />
                        </span>
                        <span className={`${mono} min-w-0 truncate text-[12px]`}>
                            {row.types.map((item, index) => {
                                const part = row.parts.find((p) => p.type === item.type);
                                return (
                                    <span key={item.type}>
                                        {index ? <span style={{ color: g.faint }}> | </span> : null}
                                        <span style={{ color: part?.drift ? driftColor : g.soft }}>{item.type}</span>
                                    </span>
                                );
                            })}
                        </span>
                    </span>
                ),
            },
            { key: "present", label: "Present", width: 104, align: "right", render: (row) => <span className="tabular-nums" style={{ color: row.present < 1000 ? g.text : g.mute }}>{percent(row.presence)}</span> },
            { key: "distinct", label: "Distinct", width: 84, align: "right", render: (row) => <span className="tabular-nums" style={{ color: g.soft }}>{row.values.kind === "object" ? "" : fmt.int(row.distinct)}</span> },
            { key: "values", label: "Values", width: 190, render: (row) => <MicroValues field={row} /> },
            { key: "summary", label: "In words", width: 330, render: (row) => <span className="truncate" style={{ color: g.soft }}>{summaryOf(row)}</span> },
        ],
        // eslint-disable-next-line react-hooks/exhaustive-deps
        [filter],
    );
    return (
        <div className="@container flex h-full min-h-0 flex-col">
            <header className="flex shrink-0 items-center gap-3 px-5 pb-2.5 pt-4">
                <CollectionName size="sm" />
                <ConnectionLine className="ml-2 hidden @min-[860px]:flex" />
                <span className="hidden text-[12px] @min-[1100px]:inline" style={{ color: g.mute }}>
                    {sizeWords}
                </span>
                <span className="flex-1" />
                <ViewSwitch />
                <ShapeToAgent filter={null} />
            </header>
            <div className="flex shrink-0 flex-wrap items-center gap-x-6 gap-y-1 px-5 pb-2 text-[12px]" style={{ color: g.mute }}>
                <span>
                    {fieldsWords(fields.length)}.
                </span>
                <TypeLegend fields={fields} className="ml-auto" />
            </div>
            <Grid
                columns={columns}
                rows={fields}
                rowKey={(row) => row.path}
                selected={focus}
                onSelect={(key) => {
                    setFocus(key === focus ? null : key);
                    if (filter && filter.path !== key) pick(null);
                }}
                density="calm"
                className="min-h-0 flex-1 px-2"
            />
            {field ? (
                <section aria-label={`The field ${field.path}`} className="flex h-[48%] min-h-[280px] shrink-0 flex-col" style={{ background: "#222221", boxShadow: `inset 0 1px 0 ${g.line}` }}>
                    <div className="flex shrink-0 items-center gap-3 px-5 pb-1 pt-3">
                        <FieldPath field={field} size={13.5} className="font-medium" />
                        <PresenceWords field={field} />
                        <span className="flex-1" />
                        <IconButton
                            label="Close the field"
                            icon={X}
                            onClick={() => {
                                setFocus(null);
                                pick(null);
                            }}
                        />
                    </div>
                    <div className="flex min-h-0 flex-1 flex-col gap-0 @min-[900px]:flex-row">
                        <div className="min-h-0 shrink-0 overflow-y-auto px-5 pb-4 pt-2 [scrollbar-width:thin] @min-[900px]:w-[44%]">
                            <TypeBar field={field} filter={filter} onPick={choose} height={8} />
                            <TypeWords field={field} filter={filter} onPick={choose} missing className="mt-1" />
                            {field.drift ? <DriftSentence field={field} className="mt-3" /> : null}
                            <div className="mt-5">
                                <ValuesChart field={field} size="md" filter={filter} onPick={choose} mapWidth={420} />
                                <div className="mt-1">
                                    <ValuesFact field={field} />
                                </div>
                            </div>
                        </div>
                        <div className="flex min-h-0 min-w-0 flex-1 flex-col @min-[900px]:shadow-[inset_1px_0_0_rgba(255,255,255,0.06)]">
                            {filter && filter.path === field.path ? (
                                <>
                                    <FilterHead filter={filter} onClose={() => pick(null)} className="shrink-0 px-5 pb-3 pt-2" />
                                    <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-3 pb-3 [scrollbar-width:thin]">
                                        <DocumentList filter={filter} />
                                    </div>
                                </>
                            ) : (
                                <p className="px-5 pt-3 text-[12.5px] leading-[1.6]" style={{ color: g.mute }}>
                                    A click on a part of a bar, a value or a column lists those documents here.
                                </p>
                            )}
                        </div>
                    </div>
                </section>
            ) : null}
        </div>
    );
}
