"use client";

import { useEffect, useState } from "react";
import { codeColors } from "./shared/code-colors";
import { IdeProvider } from "./shared/ide-state";
import { VariantSwitcher } from "./shared/variant-switcher";
import GraphiteDock from "./variants/v11-graphite-dock";
import { ThemeExplorer } from "./variants/theme-explorer";
import { StatusBarPicker } from "./variants/statusbar";
import { useCodeColors } from "./variants/v11-palette";
import { dataPageById } from "./data-area/registry";
import { DataPicker, useActiveDataPage } from "./data-area/shell";

const schemes = [
    { id: "vitesse-dark", name: "Before", note: "Vitesse Dark as it is now.", swatches: ["#BD976A", "#CB7676"] },
    // The two dots: the color that goes, then the color that takes its place.
    ...codeColors.map(({ id, name, note, from, to }) => ({ id, name, note, swatches: [from, to] })),
];

// Graphite Dock, with a floating picker of versions of its code colors. &bare hides the picker.
export default function Page() {
    const [mounted, setMounted] = useState(false);
    const [bare, setBare] = useState(false);

    useEffect(() => {
        setBare(new URLSearchParams(window.location.search).has("bare"));
        setMounted(true);
    }, []);

    if (!mounted) return null;
    return (
        <IdeProvider>
            <GraphiteDock />
            <ThemeExplorer hidden={bare} />
            {bare ? null : <SchemePicker />}
            {bare ? null : <StatusBarPicker />}
        </IdeProvider>
    );
}

// One picker for the window: the variants of the Data tab in front, else the code colors.
function SchemePicker() {
    const dataPage = useActiveDataPage();
    const module = dataPage ? dataPageById.get(dataPage) : undefined;
    return module ? <DataPicker key={module.meta.id} meta={module.meta} /> : <CodeColorPicker />;
}

function CodeColorPicker() {
    const [syntax, setSyntax] = useCodeColors();
    return <VariantSwitcher feature="pitwall-ui" items={schemes} activeId={syntax} onSelect={setSyntax} />;
}
