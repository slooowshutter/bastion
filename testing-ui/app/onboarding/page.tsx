"use client";

// The setup screens of the onboarding (docs/SWIFT-PORT.md step 3, part 1), in three variants for the owner's pick.
// Three pickers at the bottom right: the variant, the theme, and the moment of the flow. The screens also walk:
// every button goes where it says. `?v=stage&s=waiting&theme=clay` opens one moment; `&bare` hides the pickers.

import { useEffect, useState, type ComponentType } from "react";
import { Preview } from "../shared/preview";
import { VariantSwitcher } from "../shared/variant-switcher";
import { LookRoot } from "../variants/v11-palette";
import { STORAGE_KEY, ThemeExplorer, setTheme, themes } from "../variants/theme-explorer";
import { presets, useFlow, type Actions, type Flow, type PresetId } from "./flow";
import { o, onboardingCss } from "./parts";
import Sheet from "./v1-sheet";
import Checklist from "./v2-checklist";
import Stage from "./v3-stage";

const variants: { id: string; name: string; note: string; Component: ComponentType<{ flow: Flow; act: Actions }> }[] = [
    { id: "sheet", name: "1. Sheet", note: "One quiet column in the empty window, one question at a time.", Component: Sheet },
    { id: "checklist", name: "2. Get started", note: "The first tab of the dock: a checklist that ticks, the real thing beside it.", Component: Checklist },
    { id: "stage", name: "3. Stage", note: "A short show in the landing page's type, the real thing lit on the right.", Component: Stage },
];

const VARIANT_KEY = "onboarding.variant";
const PRESET_KEY = "onboarding.screen";

export default function Page() {
    return (
        <Preview>
            <Onboarding />
        </Preview>
    );
}

function Onboarding() {
    const [ready, setReady] = useState(false);
    const [bare, setBare] = useState(false);
    const [variant, setVariant] = useState(variants[0].id);
    const [preset, setPreset] = useState<PresetId>("welcome");
    const { flow, act } = useFlow(preset);

    useEffect(() => {
        const params = new URLSearchParams(window.location.search);
        const asked = params.get("v") ?? window.localStorage.getItem(VARIANT_KEY);
        if (asked && variants.some((item) => item.id === asked)) setVariant(asked);
        const moment = params.get("s") ?? window.localStorage.getItem(PRESET_KEY);
        if (moment && presets.some((item) => item.id === moment)) setPreset(moment as PresetId);
        // A theme in the address is for one look only: it is not saved as the owner's theme.
        // With no theme saved, the screens open in Graphite, the look of the dock.
        const theme = params.get("theme") ?? (window.localStorage.getItem(STORAGE_KEY) ? null : "graphite");
        if (theme && themes.some((item) => item.id === theme)) setTheme(theme, false);
        setBare(params.has("bare"));
        setReady(true);
    }, []);

    if (!ready) return null;
    const { Component } = variants.find((item) => item.id === variant) ?? variants[0];
    return (
        <LookRoot className="ob-root h-[100dvh] min-w-[1180px] overflow-hidden font-system text-[13px] antialiased" style={{ background: o.window, color: o.text, "--sb-thumb": "rgba(255,255,255,0.1)", "--selection": "rgba(237,236,234,0.2)" } as React.CSSProperties}>
            <style>{onboardingCss}</style>
            <Component flow={flow} act={act} />
            <ThemeExplorer hidden={bare} />
            {bare ? null : (
                <>
                    <VariantSwitcher
                        feature="onboarding"
                        items={variants}
                        activeId={variant}
                        onSelect={(id) => {
                            window.localStorage.setItem(VARIANT_KEY, id);
                            setVariant(id);
                        }}
                    />
                    <VariantSwitcher
                        feature="onboarding-screen"
                        items={presets.map((item) => ({ id: item.id, name: item.name, note: item.note }))}
                        activeId={preset}
                        onSelect={(id) => {
                            window.localStorage.setItem(PRESET_KEY, id);
                            setPreset(id as PresetId);
                        }}
                        placement="third"
                        label="Screen"
                    />
                </>
            )}
        </LookRoot>
    );
}
