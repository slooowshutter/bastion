"use client";

// Vectors, the collection and its checks (12.8.4): the Qdrant collection activity_notes, its points, what goes wrong in
// a RAG app shown (near duplicates, empty and broken points, the search quality, the app's questions that fall in a
// hole), "Explore from here" hop by hop, and the Vectors tab of strava_activities.embedding in Postgres.

import type { PageMeta, PageProps } from "../../shell";
import { pageStates } from "./parts";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "vectors-checks",
    title: "Vector checks",
    connection: "qdrant",
    variants: [
        { id: "a", name: "Health report", note: "A calm report read top to bottom: each check says what it found in one sentence, then shows its evidence, with the contents at the side." },
        { id: "b", name: "Source list", note: "A tree of the collection and its checks on the left, a dense working pane in the middle, and the chosen point in an inspector." },
        { id: "c", name: "Points first", note: "The grid of points is the page. Each check is a lens that filters it and brings its own columns; the inspector reads the chosen row." },
        { id: "d", name: "On the map", note: "Every finding drawn where it sits on the map: pick a check and its points light up, with their list beside the map." },
        { id: "e", name: "Checks run", note: "The checks as a run, like the workspace's Checks: one row each with its result and time, and the evidence in a sheet that rises over it." },
    ],
    states: pageStates,
};

export function Page({ variant, state }: PageProps) {
    if (variant === "b") return <VariantB state={state} />;
    if (variant === "c") return <VariantC state={state} />;
    if (variant === "d") return <VariantD state={state} />;
    if (variant === "e") return <VariantE state={state} />;
    return <VariantA state={state} />;
}
