"use client";

// Warehouse, the results as pictures (12.8.1): a profile above each result column, the chart of a result, the plan as
// stages left to right, and the jobs with the cost per day. Five variants of the same three runs of this session.

import type { PageMeta, PageProps } from "../../shell";
import { pageStates } from "./page-state";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "warehouse-pictures",
    title: "Warehouse results",
    connection: "bigquery",
    variants: [
        { id: "a", name: "Tabs", note: "One result at a time, its rows, chart and plan on a quiet switch, and the jobs pinned apart." },
        { id: "b", name: "Report", note: "The run reads top to bottom like a page: chart, rows with their profiles, plan; the jobs in the margin." },
        { id: "c", name: "Workbench", note: "A dense grid with everything at once: jobs down the left, rows in the middle, chart and plan on the right." },
        { id: "d", name: "Chart first", note: "The picture is the page: pick the axes from the columns and their profiles; rows slide up, plan and jobs open as sheets." },
        { id: "e", name: "Run log", note: "The jobs are home, with the cost of each day; a run opens beside them with its rows, chart and plan." },
    ],
    states: [...pageStates],
};

export function Page({ variant, state }: PageProps) {
    const key = `${variant}.${state ?? ""}`;
    switch (variant) {
        case "b":
            return <VariantB key={key} state={state} />;
        case "c":
            return <VariantC key={key} state={state} />;
        case "d":
            return <VariantD key={key} state={state} />;
        case "e":
            return <VariantE key={key} state={state} />;
        default:
            return <VariantA key={key} state={state} />;
    }
}
