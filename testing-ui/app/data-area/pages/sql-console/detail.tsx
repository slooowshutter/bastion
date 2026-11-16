"use client";

// The side panel of the selected row of the menu (12.7, point 5): a column's type, null, default, comment, the table its
// foreign key points to and its three most common values; a table's columns, size and row estimate; a function's
// arguments, what it returns and a line of its documentation.

import { fmt, g, hues, mono } from "../../kit";
import { getDialect, writeColumn, type DialectId, type Info, type SColumn, type STable } from "./logic";

const label = "text-[12px]";

function Line({ children, tone = g.mute, className = "" }: { children: React.ReactNode; tone?: string; className?: string }) {
    return (
        <p className={`${label} leading-[1.5] ${className}`} style={{ color: tone }}>
            {children}
        </p>
    );
}

function Name({ children, aside }: { children: React.ReactNode; aside?: React.ReactNode }) {
    return (
        <div className="flex items-baseline gap-2">
            <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px] font-medium`} style={{ color: g.text }}>
                {children}
            </span>
            {aside ? (
                <span className={`${mono} shrink-0 text-[11.5px]`} style={{ color: g.mute }}>
                    {aside}
                </span>
            ) : null}
        </div>
    );
}

function Values({ values, total }: { values: { value: string; share: number }[]; total?: number }) {
    const max = Math.max(...values.map((item) => item.share), 0.01);
    return (
        <ul className="space-y-1">
            {values.slice(0, 3).map((item) => (
                <li key={item.value} className="flex items-center gap-2 text-[12px]">
                    <span className={`${mono} w-[42%] min-w-0 truncate text-[11.5px]`} style={{ color: g.soft }}>
                        {item.value}
                    </span>
                    <span className="h-[5px] min-w-0 flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.06)" }}>
                        <span className="block h-full rounded-full" style={{ width: `${(item.share / max) * 100}%`, background: hues[2] }} />
                    </span>
                    <span className="w-[34px] shrink-0 text-right tabular-nums" style={{ color: g.mute }}>
                        {Math.round(item.share * 100)}%
                    </span>
                </li>
            ))}
            {total !== undefined && total > 3 ? <Line>{total - 3} more</Line> : null}
        </ul>
    );
}

const kindName = (table: STable) => (table.kind === "file" ? "File" : table.kind === "view" ? "View" : table.kind === "materialized view" ? "Materialized view" : "Table");

function TableDetail({ table, dialect }: { table: STable; dialect: DialectId }) {
    const shown = table.columns.slice(0, 6);
    const facts: string[] = [];
    if (table.kind !== "view") facts.push(table.kind === "file" ? (table.estimate ? `about ${fmt.int(table.estimate)} rows` : "archived in Glacier") : `${fmt.compact(table.estimate)} rows`);
    if (table.bytes) facts.push(fmt.bytes(table.bytes));
    return (
        <div className="space-y-2.5">
            <div>
                <Name>{table.name}</Name>
                <Line>
                    {kindName(table)} {table.kind === "file" ? "in the bucket" : "of"} {table.schema}
                    {facts.length ? `, ${facts.join(", ")}` : ""}
                </Line>
            </div>
            {table.comment ? <Line tone={g.soft}>{table.comment}</Line> : null}
            {table.partitionedBy || table.clusteredBy ? (
                <Line>
                    {table.partitionedBy ? `Partitioned by ${table.partitionedBy}` : ""}
                    {table.partitionedBy && table.clusteredBy ? ", clustered by " : table.clusteredBy ? "Clustered by " : ""}
                    {table.clusteredBy?.join(", ")}. A filter on them reads less.
                </Line>
            ) : null}
            {shown.length ? (
                <ul className="space-y-[3px]">
                    {shown.map((column) => (
                        <li key={column.name} className="flex items-baseline gap-2">
                            <span className={`${mono} min-w-0 flex-1 truncate text-[11.5px]`} style={{ color: column.pk || column.index ? g.text : g.soft }}>
                                {column.name}
                            </span>
                            <span className={`${mono} max-w-[52%] shrink-0 truncate text-[11px]`} style={{ color: g.mute }}>
                                {column.type}
                            </span>
                        </li>
                    ))}
                    {table.columns.length > shown.length ? <Line>and {table.columns.length - shown.length} more columns</Line> : null}
                </ul>
            ) : null}
            {table.usedIn.length ? <Line>Named in {table.usedIn[0].split("/").pop()}{table.usedIn.length > 1 ? ` and ${table.usedIn.length - 1} more ${table.usedIn.length === 2 ? "file" : "files"}` : ""}</Line> : null}
            {table.rls ? <Line>Row level security is on, with {dialect === "postgres" ? "its policies" : "policies"} for each command.</Line> : null}
            {dialect !== "postgres" && table.kind !== "file" ? (
                <Line>
                    Written <span className={mono} style={{ color: g.soft }}>{table.written}</span>
                </Line>
            ) : null}
        </div>
    );
}

function ColumnDetail({ table, column, dialect }: { table: STable; column: SColumn; dialect: DialectId }) {
    const values = column.values ?? (column.enumLabels ? column.enumLabels.map((value) => ({ value, share: 0 })) : []);
    const index = column.pk ? (table.pk && table.pk.length > 1 ? `Part of the primary key (${table.pk.join(", ")})` : "The primary key") : column.index ? (column.index.includes("key") ? `The ${column.index} of ${table.name}` : `Indexed by ${column.index}`) : null;
    return (
        <div className="space-y-2.5">
            <div>
                <Name aside={column.type}>{column.name}</Name>
                <Line>
                    Of {table.name}, {column.nullable ? "can be NULL" : "never NULL"}
                    {column.default ? (
                        <>
                            , default <span className={mono}>{column.default.replace(/::[a-z_ ]+$/, "")}</span>
                        </>
                    ) : null}
                </Line>
            </div>
            {column.comment ? <Line tone={g.soft}>{column.comment}</Line> : null}
            {column.references ? (
                <Line>
                    Points to <span className={mono} style={{ color: g.soft }}>{column.references.table}.{column.references.column}</span>
                </Line>
            ) : null}
            {index ? <Line>{index}: a filter on it is fast.</Line> : null}
            {column.values?.length ? (
                <div className="space-y-1.5">
                    <Line>Most common, from {dialect === "postgres" ? "pg_stats" : "a read of 1,000 rows"}</Line>
                    <Values values={column.values} total={column.values.length} />
                </div>
            ) : column.enumLabels ? (
                <Line>
                    A label of {column.enumName}: <span className={mono}>{column.enumLabels.join(", ")}</span>
                </Line>
            ) : null}
            {!column.values?.length && !column.enumLabels && values.length === 0 && dialect !== "postgres" ? (
                <Line>
                    Written <span className={mono} style={{ color: g.soft }}>{writeColumn(dialect, column.name)}</span>
                </Line>
            ) : null}
        </div>
    );
}

export function Detail({ info, dialect }: { info: Info; dialect: DialectId }) {
    switch (info.kind) {
        case "table":
            return <TableDetail table={info.table} dialect={dialect} />;
        case "column":
            return <ColumnDetail table={info.table} column={info.column} dialect={dialect} />;
        case "function":
            return (
                <div className="space-y-2">
                    <div className={`${mono} break-words text-[12px] leading-[1.55]`} style={{ color: g.soft }}>
                        <span style={{ color: g.text }}>{info.fn.name}</span>({info.fn.args})
                    </div>
                    <Line>
                        Returns <span className={mono} style={{ color: g.soft }}>{info.fn.returns}</span>
                    </Line>
                    <Line tone={g.soft}>{info.fn.doc.replace(/^This project's: /, "")}</Line>
                    {info.project ? <Line>A function of this project, read from pg_proc.</Line> : <Line>From {getDialect(dialect).name}.</Line>}
                </div>
            );
        case "value": {
            const share = info.share;
            return (
                <div className="space-y-2">
                    <Name>&apos;{info.value}&apos;</Name>
                    {share !== undefined && info.column && info.table ? (
                        <>
                            <Line>
                                In {Math.round(share * 100)} percent of the rows of {info.table.name}.{info.column.name}, from {dialect === "postgres" ? "pg_stats" : "a read of 1,000 rows"}.
                            </Line>
                            <span className="block h-[5px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.06)" }}>
                                <span className="block h-full rounded-full" style={{ width: `${share * 100}%`, background: hues[2] }} />
                            </span>
                        </>
                    ) : null}
                    {info.column?.enumLabels ? (
                        <Line>
                            {info.column.enumName} has {info.column.enumLabels.length} labels: <span className={mono}>{info.column.enumLabels.join(", ")}</span>
                        </Line>
                    ) : null}
                </div>
            );
        }
        case "join":
            return (
                <div className="space-y-2">
                    <Name>{info.table.name}</Name>
                    <div className={`${mono} rounded-[7px] px-2 py-1.5 text-[11.5px] leading-[1.5]`} style={{ background: "rgba(255,255,255,0.04)", color: g.soft }}>
                        ON {info.condition}
                    </div>
                    <Line>
                        Follows the foreign key <span className={mono} style={{ color: g.soft }}>{info.child}</span>, which points to <span className={mono} style={{ color: g.soft }}>{info.parent}</span>.
                    </Line>
                    <Line>
                        {fmt.int(info.table.estimate)} rows, {fmt.bytes(info.table.bytes)}
                    </Line>
                </div>
            );
        case "field":
            return (
                <div className="space-y-2">
                    <Name aside={info.type.toLowerCase()}>{info.path}</Name>
                    <Line>Inside {info.column}, read from a sample of the rows.</Line>
                </div>
            );
        case "star":
            return (
                <div className="space-y-2">
                    <Line>
                        Writes {info.columns.length} columns of {info.table}, in their order:
                    </Line>
                    <p className={`${mono} break-words text-[11.5px] leading-[1.6]`} style={{ color: g.soft }}>
                        {info.columns.slice(0, 14).join(", ")}
                        {info.columns.length > 14 ? `, and ${info.columns.length - 14} more` : ""}
                    </p>
                </div>
            );
        case "keyword":
            return (
                <div className="space-y-1.5">
                    <Name>{info.text}</Name>
                    <Line tone={g.soft}>{info.doc}</Line>
                </div>
            );
    }
}
