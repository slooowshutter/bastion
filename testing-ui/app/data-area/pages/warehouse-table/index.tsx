"use client";

// Warehouse, the table and the cost (12.8.1): the tree of project, dataset and table, a nested STRUCT as a tree, the
// free preview, the cost line under the editor that follows the typing, the ask above the cap, and the partition
// strip whose days light up as the WHERE changes. Five variants of one page, the same data in each.

import type { PageMeta, PageProps } from "../../shell";
import { Studio } from "./variant-a";
import { Timeline } from "./variant-b";
import { Workbench } from "./variant-c";
import { Reading } from "./variant-d";
import { DaysColumn } from "./variant-e";

export const meta: PageMeta = {
    id: "warehouse-table",
    title: "Warehouse",
    connection: "bigquery",
    variants: [
        { id: "a", name: "Studio", note: "BigQuery Studio's shape: the tree on the left, the table in tabs, the cost line and the days right under the editor." },
        { id: "b", name: "Timeline", note: "No tree but a breadcrumb: the table's 90 days span the top of the page, and the Run button says the price." },
        { id: "c", name: "Workbench", note: "Dense and all at once: tree, editor and fields side by side, and each field says what it adds to the bill." },
        { id: "d", name: "Reading", note: "The table reads like a page, top to bottom, and the editor rises as a sheet only when you query." },
        { id: "e", name: "Days column", note: "Names only until you hover, and the days stand in a column beside the editor, newest on top." },
    ],
    states: ["preview", "schema", "over-cap", "ask", "running", "result", "error", "read-only", "view"],
};

export function Page({ variant, state }: PageProps) {
    if (variant === "b") return <Timeline state={state} />;
    if (variant === "c") return <Workbench state={state} />;
    if (variant === "d") return <Reading state={state} />;
    if (variant === "e") return <DaysColumn state={state} />;
    return <Studio state={state} />;
}
