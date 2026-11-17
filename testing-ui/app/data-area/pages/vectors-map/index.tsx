"use client";

// Vectors, the map (12.8.4): the 20,000 sampled points of activity_notes, colored by a payload field, shaded by
// density, with the groups named. Hover for the text, click for the payload and the 10 nearest neighbors, lasso for a
// list, filter to fade the rest, and "Find similar" lights the hits with their rank over a histogram of the scores.
// Five variants of one map: the same engine and the same data (map.tsx, logic.ts), placed five ways.

import type { PageMeta, PageProps } from "../../shell";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "vectors-map",
    title: "Vector map",
    connection: "qdrant",
    variants: [
        { id: "a", name: "Atlas", note: "The map fills the page; the controls float at its edges and the details open in a card beside it." },
        { id: "b", name: "Workbench", note: "Everything in view: legend, dates and groups on the left, the map, and an inspector on the right." },
        { id: "c", name: "Reading list", note: "The notes lead: a list of what is in view, in full text, follows every pan, lasso and search." },
        { id: "d", name: "Sheet", note: "The map keeps the whole width; a timeline sits under it and the details rise in a sheet above that." },
        { id: "e", name: "Relief", note: "Density drawn as contour lines, groups named like places, and an index that drills into each." },
    ],
    states: ["hover", "point", "lasso", "search", "filter", "date", "distance", "zoomed"],
};

export function Page({ variant, state }: PageProps) {
    if (variant === "b") return <VariantB state={state} />;
    if (variant === "c") return <VariantC state={state} />;
    if (variant === "d") return <VariantD state={state} />;
    if (variant === "e") return <VariantE state={state} />;
    return <VariantA state={state} />;
}
