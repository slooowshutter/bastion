"use client";

// SQL table, structure (12.2): columns, keys, foreign keys out and in, indexes, checks, triggers, RLS policies, size on
// disk, the CREATE statement to copy, and "The migration of this workspace is not applied yet" (12.4).
// Five ways to lay the same structure out; the page's state lives here, so a flip of variant keeps the open table.

import type { PageMeta, PageProps } from "../../shell";
import { pageStates } from "./logic";
import { useStructure } from "./parts";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "sql-structure",
    title: "Table structure",
    connection: "pg-local",
    variants: [
        { id: "a", name: "Reading view", note: "The schema tree on the left and the table as one calm page, read top to bottom, with an outline that follows." },
        { id: "b", name: "Working grid", note: "A breadcrumb instead of the tree, each part in its own dense grid, and an inspector for the selected row." },
        { id: "c", name: "Side by side", note: "The structure next to its CREATE statement: point at a column, a key or a policy and its lines light up." },
        { id: "d", name: "By column", note: "Everything that touches a column opens under it; the table as a whole sits in a rail, the statement in a sheet." },
        { id: "e", name: "Briefing", note: "What is worth knowing first, in sentences, then each part folded to one line that opens in place." },
    ],
    states: pageStates,
};

export function Page({ variant, state }: PageProps) {
    const page = useStructure(state);
    switch (variant) {
        case "b":
            return <VariantB page={page} />;
        case "c":
            return <VariantC page={page} />;
        case "d":
            return <VariantD page={page} />;
        case "e":
            return <VariantE page={page} />;
        default:
            return <VariantA page={page} />;
    }
}
