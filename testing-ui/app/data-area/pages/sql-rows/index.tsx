"use client";

// SQL table, rows (12.2, 12.3, 16.4): the tree of schemas, the grid, the filter bar and its SQL switch, the row panel
// with the rows that point to it, edits waiting for cmd-S, the review with the exact SQL, read-only tables, Export,
// and the red border of Production. Five variants draw the same model (model.tsx) in five layouts.

import type { PageMeta, PageProps } from "../../shell";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "sql-rows",
    title: "Table rows",
    connection: "pg-local",
    variants: [
        { id: "a", name: "Three panes", note: "The tree, the grid and the selected row side by side, with the edits gathered in one floating bar." },
        { id: "b", name: "Full width", note: "No tree: a breadcrumb switches tables, the grid takes the whole width, and a row opens in a sheet over it." },
        { id: "c", name: "Workbench", note: "A dense grid for the keyboard: row numbers, filter chips always shown, the row below, a quiet status line." },
        { id: "d", name: "In place", note: "Tabs of tables and a calm grid where a row unfolds under itself, so you never lose your place." },
        { id: "e", name: "Inspector", note: "The side follows the selected cell: the value in full first, then its row, then the SQL of the edits as you make them." },
    ],
    states: ["row", "filter", "filter-sql", "edits", "review", "error", "images", "viewer", "json", "longtext", "fk", "readonly", "production", "export", "tables"],
};

export function Page({ variant, state }: PageProps) {
    const key = state ?? "start";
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
