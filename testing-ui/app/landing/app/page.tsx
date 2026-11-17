"use client";

import "./isolate";
import { useEffect, useState } from "react";
import { IdeProvider } from "../../shared/ide-state";
import GraphiteDock from "../../variants/v11-graphite-dock";
import { ThemeExplorer } from "../../variants/theme-explorer";
import { Bridge } from "../bridge";

// /landing/app: the app as the landing page shows it, in a frame. No pickers; the page around it drives it through window.__demo.
export default function Page() {
    const [mounted, setMounted] = useState(false);
    useEffect(() => setMounted(true), []);
    if (!mounted) return null;
    return (
        <IdeProvider>
            <GraphiteDock statusBar={false} />
            <ThemeExplorer hidden />
            <Bridge />
        </IdeProvider>
    );
}
