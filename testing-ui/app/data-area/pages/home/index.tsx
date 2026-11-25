"use client";

// The Data home: every connection the engine found in this workspace, all kinds together, with its tag, where it came
// from and its state, and "Add a connection" (12.1, 12.2). Five variants of one page, from the same state (model.ts).

import type { PageMeta, PageProps } from "../../shell";
import { homeStates, useHome, type Home } from "./model";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";
import { useLayout } from "../../../notion-layout/store";
import { NotionData } from "../../../notion-layout/data";

export const meta: PageMeta = {
    id: "home",
    title: "Data",
    variants: [
        { id: "a", name: "Shelves", note: "One calm page shelved by kind, where a connection that needs you opens right in its row." },
        { id: "b", name: "Needs you first", note: "What waits for you comes first as cards to act on, and what works sits below as quiet tiles." },
        { id: "c", name: "Environments", note: "Three lanes, Local, Remote and Production, each with its rule for edits, so the tag is read first." },
        { id: "d", name: "Inspector", note: "A dense grid to sort and filter, with every fact and action of the selected connection in a side panel." },
        { id: "e", name: "From the files", note: "The files the engine read, in the order it read them, each key beside the connection it became." },
    ],
    states: [...homeStates],
};

const views: Record<string, (props: { home: Home }) => React.ReactNode> = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE };

export function Page({ variant, state }: PageProps) {
    const home = useHome(state);
    const layout = useLayout();
    if (layout === "notion") return <NotionData home={home} />;
    const View = views[variant] ?? VariantA;
    return <View home={home} />;
}
