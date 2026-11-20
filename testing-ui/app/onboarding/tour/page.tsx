"use client";

// The tour, part 2 of the onboarding (docs/SWIFT-PORT.md step 3): the real dock on the sample workspace, from one tab,
// the chat, to the full default layout, one panel at each step. See README.md.
//   /onboarding/tour            plays from the start, as "Start the tour" of the Get started tab opens it
//   ?s=1..6                     opens one step (it plays from there)    &theme=clay   one theme, not saved
//   &paused                     each step plays, then waits for Next    &bare         hides the pickers
//   &shot / &shot=handoff       stops at the step's picture moment, for shot.mjs

import { useEffect, useMemo, useState } from "react";
import { IdeProvider } from "../../shared/ide-state";
import GraphiteDock from "../../variants/v11-graphite-dock";
import { STORAGE_KEY, ThemeExplorer, setTheme, themes } from "../../variants/theme-explorer";
import { sampleClock } from "./clock";
import { steps } from "./content";
import { isolate } from "./isolate";
import Stage from "./stage";

type Params = { start: number; mark: string | null; paused: boolean; bare: boolean };

export default function Page() {
    const [params, setParams] = useState<Params | null>(null);

    useEffect(() => {
        // Before the dock first reads its storage or the clock: the tour's own keys, and the sample's afternoon.
        const undo = [isolate(), sampleClock()];
        const query = new URLSearchParams(window.location.search);
        const asked = Number(query.get("s") ?? "1");
        // A theme in the address is for one look only. With no theme saved, the tour opens in Graphite, the dock's own.
        const theme = query.get("theme") ?? (window.localStorage.getItem(STORAGE_KEY) ? null : "graphite");
        if (theme && themes.some((item) => item.id === theme)) setTheme(theme, false);
        setParams({
            start: Number.isInteger(asked) && asked >= 1 && asked <= steps.length ? asked - 1 : 0,
            mark: query.has("shot") ? query.get("shot") || "shot" : null,
            paused: query.has("paused"),
            bare: query.has("bare"),
        });
        return () => undo.forEach((release) => release());
    }, []);

    if (!params) return null;
    return (
        <IdeProvider>
            <Tour {...params} />
        </IdeProvider>
    );
}

function Tour(params: Params) {
    // The dock does not render again when the tour's own state changes: only the shared state moves it.
    const dock = useMemo(() => <GraphiteDock />, []);
    return (
        <>
            {dock}
            <ThemeExplorer hidden />
            <Stage {...params} />
        </>
    );
}
