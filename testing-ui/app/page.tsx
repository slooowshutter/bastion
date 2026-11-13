"use client";

import { useEffect, useState } from "react";
import { IdeProvider } from "./shared/ide-state";
import { VariantSwitcher } from "./shared/variant-switcher";
import { variants } from "./variants";

const FEATURE = "pitwall-ui";

// The dispatcher: shows one design and the floating picker. /?v=v03 opens a design, &bare hides the picker.
export default function Page() {
    const [mounted, setMounted] = useState(false);
    const [activeId, setActiveId] = useState(variants[0].id);
    const [bare, setBare] = useState(false);

    useEffect(() => {
        const params = new URLSearchParams(window.location.search);
        const pick = [params.get("v"), localStorage.getItem(`${FEATURE}.variant`)].find((id) => id && variants.some((variant) => variant.id === id));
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

    if (!mounted) return null;
    const Active = (variants.find((variant) => variant.id === activeId) ?? variants[0]).Component;

    return (
        <IdeProvider>
            <Active key={activeId} />
            {bare ? null : <VariantSwitcher feature={FEATURE} items={variants} activeId={activeId} onSelect={select} />}
        </IdeProvider>
    );
}
