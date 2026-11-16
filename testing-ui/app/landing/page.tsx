"use client";

import { useEffect, useState, type ComponentType } from "react";
import { VariantSwitcher } from "../shared/variant-switcher";
import { ThemeExplorer } from "../variants/theme-explorer";
import { chapters } from "./content";
import { TourProvider } from "./tour";
import Keynote from "./variants/v1-keynote";
import Editorial from "./variants/v2-editorial";
import Cinema from "./variants/v3-cinema";
import Blueprint from "./variants/v4-blueprint";
import Poster from "./variants/v5-poster";

// The landing page: one tour of the live app (tour.tsx, content.ts), in five looks. The picker at the bottom right flips them,
// the one beside it flips the theme. `?v=<id>` opens one look, `?bare` hides both pickers.
const variants: { id: string; name: string; note: string; Component: ComponentType }[] = [
    { id: "keynote", name: "Keynote", note: "Centered, huge type over the app, as on a product page of Apple.", Component: Keynote },
    { id: "editorial", name: "Editorial", note: "A magazine spread: a column of words beside a tall window on the app.", Component: Editorial },
    { id: "cinema", name: "Cinema", note: "The app fills the whole screen. Titles and captions lie over it, as in a film.", Component: Cinema },
    { id: "blueprint", name: "Blueprint", note: "The app as a drawing on a grid, with callout lines to what each beat shows.", Component: Blueprint },
    { id: "poster", name: "Poster", note: "Type as the picture: words as wide as the screen, the app floating over them.", Component: Poster },
];

const KEY = "landing.variant";

export default function Page() {
    const [mounted, setMounted] = useState(false);
    const [bare, setBare] = useState(false);
    const [variant, setVariant] = useState(variants[0].id);

    useEffect(() => {
        const params = new URLSearchParams(window.location.search);
        const asked = params.get("v") ?? window.localStorage.getItem(KEY);
        if (asked && variants.some((item) => item.id === asked)) setVariant(asked);
        setBare(params.has("bare"));
        setMounted(true);
    }, []);

    if (!mounted) return null;
    const { Component } = variants.find((item) => item.id === variant) ?? variants[0];
    const select = (id: string) => {
        window.localStorage.setItem(KEY, id);
        setVariant(id);
    };
    return (
        <>
            <TourProvider chapters={chapters}>
                <Component key={variant} />
            </TourProvider>
            <ThemeExplorer hidden={bare} />
            {bare ? null : <VariantSwitcher feature="landing" items={variants} activeId={variant} onSelect={select} />}
        </>
    );
}
