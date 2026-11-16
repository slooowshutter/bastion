"use client";

// The SQL console with completion (12.7): the editor, the menu in every slot ranked by the owner's habits, the side
// panel, the underline with "Did you mean", "Ask in words", the results with their time, EXPLAIN drawn as a plan,
// the history and Stop, in eight dialects. One state for the five variants, so switching keeps the query.

import { useEffect, useState } from "react";
import type { PageMeta, PageProps } from "../../shell";
import { useConsole } from "./console";
import { presets } from "./presets";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "sql-console",
    title: "SQL console",
    connection: "pg-local",
    variants: [
        { id: "a", name: "Stacked", note: "The query on top and its answer below, with Results, Plan and History as tabs of one pane: the console most people expect, made calm." },
        { id: "b", name: "Notebook", note: "Every run stays on the page with its answer, and the editor waits at the bottom like the chat's composer." },
        { id: "c", name: "Workbench", note: "A dense working view: the schema and the history on the left, and an inspector on the right that always explains the selected suggestion or the name under the caret." },
        { id: "d", name: "Focus", note: "Only the query on a quiet page: the answer rises as a sheet when it runs and folds away while you type." },
        { id: "e", name: "Side by side", note: "The query on the left and its answer on the right, so a long result never pushes the query away; the history waits in a menu." },
    ],
    states: Object.keys(presets),
};

const views = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE } as const;

export function Page({ variant, state }: PageProps) {
    // Alone in its window, the page follows back and forward: ?variant and ?state are read again on each step.
    const [moved, setMoved] = useState<(PageProps & { step: number }) | null>(null);
    useEffect(() => {
        const read = () => {
            const params = new URLSearchParams(window.location.search);
            setMoved((previous) => ({ variant: params.get("variant") ?? variant, state: params.get("state"), step: (previous?.step ?? 0) + 1 }));
        };
        window.addEventListener("popstate", read);
        return () => window.removeEventListener("popstate", read);
    }, [variant]);
    const shown = moved ?? { variant, state, step: 0 };
    return <Console key={`${shown.state ?? "default"}:${shown.step}`} variant={shown.variant} state={shown.state} />;
}

function Console({ variant, state }: PageProps) {
    const c = useConsole(state);
    const View = views[variant as keyof typeof views] ?? VariantA;
    return (
        <div className="h-full" style={{ ["--sb-thumb" as string]: "rgba(255,255,255,0.1)" }}>
            <View c={c} />
        </div>
    );
}
