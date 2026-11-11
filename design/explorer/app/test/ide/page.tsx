"use client";

import { useEffect, useState } from "react";
import { IdeProvider } from "./shared/ide-state";
import { VariantSwitcher } from "./shared/variant-switcher";
import { variants } from "./variants";

const FEATURE = "ide";

export default function IdeDesignsPage() {
    const [mounted, setMounted] = useState(false);
    const [activeId, setActiveId] = useState(variants[0].id);
    const [bare, setBare] = useState(false);

    useEffect(() => {
        const params = new URLSearchParams(window.location.search);
        const fromUrl = params.get("v");
        const saved = localStorage.getItem(`${FEATURE}.variant`);
        const pick = [fromUrl, saved].find((id) => id && variants.some((variant) => variant.id === id));
        if (pick) setActiveId(pick);
        setBare(params.has("bare"));
        setMounted(true);
    }, []);

    const select = (id: string) => {
        setActiveId(id);
        localStorage.setItem(`${FEATURE}.variant`, id);
        const url = new URL(window.location.href);
        url.searchParams.set("v", id);
        window.history.replaceState(null, "", url);
    };

    if (!mounted) return <div className="h-[100dvh] bg-[#0b0b0c]" />;

    const Active = (variants.find((variant) => variant.id === activeId) ?? variants[0]).Component;

    return (
        <IdeProvider>
            <Active />
            {bare ? null : <VariantSwitcher feature={FEATURE} items={variants} activeId={activeId} onSelect={select} />}
        </IdeProvider>
    );
}
