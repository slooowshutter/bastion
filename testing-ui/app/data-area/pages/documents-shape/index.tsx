"use client";

// Documents, the shape of a collection (12.8.2): the Schema picture of strava_webhooks_raw. Every field of a sample,
// nested ones as dotted paths, with a bar split by type, how often it is missing, and its values. The field whose
// type drifts is orange; a click on its orange part keeps those documents, and "Send to agent" sends both.

import type { PageMeta, PageProps } from "../../shell";
import { pageStates } from "./logic";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "documents-shape",
    title: "Document shape",
    connection: "mongo",
    variants: [
        { id: "a", name: "Field list", note: "Every field down one calm column, its types and presence beside its values, read top to bottom." },
        { id: "b", name: "Outline", note: "The fields as a tree on the left, one field at a time in depth on the right." },
        { id: "c", name: "Profile grid", note: "A dense table of every field to scan at once, the chosen one and its documents in a drawer below." },
        { id: "d", name: "Findings", note: "What stands out comes first: the field that changes type, then what is missing or always the same." },
        { id: "e", name: "As code", note: "The shape written like a type you would declare, each line opening its charts under it." },
    ],
    states: [...pageStates],
};

export function Page({ variant, state }: PageProps) {
    switch (variant) {
        case "b":
            return <VariantB state={state} />;
        case "c":
            return <VariantC state={state} />;
        case "d":
            return <VariantD state={state} />;
        case "e":
            return <VariantE state={state} />;
        default:
            return <VariantA state={state} />;
    }
}
