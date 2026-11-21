"use client";

// Documents, browse and query (12.8.2): MongoDB's strava_webhooks_raw as cards, a grid or raw JSON, with a query
// bar that completes dotted field names and operators; the aggregation with a preview under each stage; the indexes
// and their use; Firestore's columns; DynamoDB read by key or index, and the warning before a scan.

import { useEffect, useState } from "react";
import type { PageMeta, PageProps } from "../../shell";
import { ProductionFrame } from "../../kit";
import { useDocsModel } from "./model";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "documents",
    title: "Documents",
    connection: "mongo",
    variants: [
        { id: "a", name: "Tree and cards", note: "Every store in a tree on the left; documents read as calm cards that unfold where they sit." },
        { id: "b", name: "Workbench", note: "A breadcrumb instead of a tree, the dense grid first, and the selected document in an inspector." },
        { id: "c", name: "Columns", note: "Every store walked as Finder columns: collection, document, nested field, stage after stage." },
        { id: "d", name: "Query first", note: "The query is the page: a roomy editor, the plan and the indexes it touches always in view." },
        { id: "e", name: "Board and sheet", note: "The query reads as a sentence until clicked; cards on a board; a document opens in a sheet." },
    ],
    states: ["cards", "grid", "nested", "json", "document", "fields", "operators", "values", "explain", "aggregation", "indexes", "firestore", "dynamo", "dynamo-index", "scan"],
};

const views = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE } as const;

export function Page({ variant, state }: PageProps) {
    // The page follows its URL: back and forward to another `?state=` open that state again.
    const [current, setCurrent] = useState(state);
    useEffect(() => setCurrent(state), [state]);
    useEffect(() => {
        const follow = () => setCurrent(new URLSearchParams(window.location.search).get("state"));
        window.addEventListener("popstate", follow);
        return () => window.removeEventListener("popstate", follow);
    }, []);
    return <Documents key={current ?? ""} variant={variant} state={current} />;
}

function Documents({ variant, state }: PageProps) {
    const model = useDocsModel(state);
    const View = views[variant as keyof typeof views] ?? VariantA;
    return (
        <ProductionFrame on={model.connection.tag === "production"}>
            <View model={model} />
        </ProductionFrame>
    );
}
