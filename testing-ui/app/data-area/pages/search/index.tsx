"use client";

// Search (12.8.3): a search box that answers like the app's own search, and the picture of why each hit ranks where it
// does. Meilisearch (Local) and Elasticsearch (Production) of FitFight. Five variants, one state (use-search.ts).

import { ProductionFrame } from "../../kit";
import type { PageMeta, PageProps } from "../../shell";
import { pageStates, useSearchPage } from "./use-search";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "search",
    title: "Search",
    connection: "meili",
    variants: [
        { id: "a", name: "Inspector", note: "Indexes and facets in a rail, the hits in the middle, and why the selected hit ranks there in a panel on the right." },
        { id: "b", name: "Spotlight", note: "One calm column that reads like the app's own search: filters wait in a menu, and a hit opens its reasons under itself." },
        { id: "c", name: "Ledger", note: "A dense grid where each ranking rule is a column to scan, facets are filter menus, and two rows explain each other in a drawer." },
        { id: "d", name: "Tuning bench", note: "Every search runs twice, now and with a draft setting, side by side, so you see what moves while you type." },
        { id: "e", name: "Discover", note: "The shape of the results first: the dates and every facet as charts across the top, hits as cards, reasons in a sheet." },
    ],
    states: pageStates,
};

const variants = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE } as const;

export function Page({ variant, state }: PageProps) {
    const page = useSearchPage(state);
    const View = variants[variant as keyof typeof variants] ?? VariantA;
    return (
        <ProductionFrame on={page.production} className="rounded-[14px]">
            <View page={page} />
        </ProductionFrame>
    );
}
