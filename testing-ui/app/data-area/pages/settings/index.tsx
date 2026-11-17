"use client";

// Connection settings (12.1, 12.6, 12.7, 12.8): the tag of each connection, its edits, its read-only user or key, and
// what each kind of store adds: completion's memory and the statement timeout (Postgres), the cost cap (BigQuery), the
// character that splits keys (Redis), naming the groups of the map (Qdrant), signed links (S3). Five variants share one
// store of settings, so flipping the picker keeps every change.

import type { PageMeta, PageProps } from "../../shell";
import * as L from "./logic";
import { Questions, useSettingsStore } from "./parts";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "settings",
    title: "Connection settings",
    connection: "pg-local",
    variants: [
        { id: "a", name: "Settings window", note: "The connections down the side and their settings as rows, the same as the Settings window of v11." },
        { id: "b", name: "One grid", note: "Every connection on one dense grid, so tags, edits and read-only users compare at a glance; a row opens the rest in a side panel." },
        { id: "c", name: "In sentences", note: "One connection at a time, its settings written as plain sentences with the choices inline, and nothing else on the page." },
        { id: "d", name: "Effect first", note: "The connection's screen as these settings make it, beside the controls: the border, what is allowed, the tree, the cost line, the menu." },
        { id: "e", name: "By tag", note: "Three columns, Local, Remote and Production: drag a connection to change its tag, and open it for the rest in a sheet." },
    ],
    states: Object.keys(L.shotStates),
};

const views = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE } as const;

export function Page({ variant, state }: PageProps) {
    const store = useSettingsStore(state);
    const View = views[variant as keyof typeof views] ?? VariantA;
    return (
        <>
            <View store={store} state={state} />
            <Questions store={store} />
        </>
    );
}
