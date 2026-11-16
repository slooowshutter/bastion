"use client";

// How a Data page is shown: as a tab of the v11 dock, or alone at /data/<page> (a popped-out window) with its picker.

import { useEffect, useState, useSyncExternalStore } from "react";
import { IdeProvider } from "../shared/ide-state";
import { VariantSwitcher } from "../shared/variant-switcher";
import { LookRoot } from "../variants/v11-palette";
import { DataNavProvider, Toast, dataVars, g, useVariant } from "./kit";

export type Variant = { id: string; name: string; note: string };
export type PageMeta = {
    id: string;
    /** The tab's title, and the window's. */
    title: string;
    /** The connection the page opens on, from data.ts. */
    connection?: string;
    /** Five variants: a short name and one sentence that says its idea. */
    variants: Variant[];
    /** The states a screenshot can ask for with `?state=`. */
    states?: string[];
};
export type PageProps = { variant: string; /** From `?state=` (alone) or null. */ state: string | null };
export type DataPageModule = { meta: PageMeta; Page: (props: PageProps) => React.ReactNode };

// The Data page in front, so the one picker of the window follows it -------------------------------------------------

let active: string | null = null;
const listeners = new Set<() => void>();
export function setActiveDataPage(id: string | null) {
    if (active === id) return;
    active = id;
    listeners.forEach((listener) => listener());
}
export const useActiveDataPage = () =>
    useSyncExternalStore(
        (listener) => {
            listeners.add(listener);
            return () => listeners.delete(listener);
        },
        () => active,
        () => null,
    );

/** The picker of a Data page: its five variants, the existing picker of testing-ui. */
export function DataPicker({ meta }: { meta: PageMeta }) {
    const [variant, setVariant] = useVariant(meta.id, meta.variants.map((item) => item.id));
    return <VariantSwitcher feature={`data.${meta.id}`} items={meta.variants} activeId={variant} onSelect={setVariant} />;
}

/** A page with its chosen variant, filling its box. */
export function DataPageView({ module, state = null }: { module: DataPageModule; state?: string | null }) {
    const [variant] = useVariant(module.meta.id, module.meta.variants.map((item) => item.id));
    const { Page } = module;
    return (
        <div className="h-full min-h-0 font-system text-[13px]" style={{ ...dataVars, color: g.text }}>
            <Page variant={variant} state={state} />
        </div>
    );
}

function Lights() {
    return (
        <div className="flex items-center gap-2" aria-hidden>
            <span className="size-3 rounded-full bg-[#ff5f57]" />
            <span className="size-3 rounded-full bg-[#febc2e]" />
            <span className="size-3 rounded-full bg-[#28c840]" />
        </div>
    );
}

/** A Data page alone: the window it pops out to (12.2), with its picker. `?variant=` and `?state=` set it for screenshots. */
export function Standalone({ module }: { module: DataPageModule }) {
    const [ready, setReady] = useState(false);
    const [state, setState] = useState<string | null>(null);
    const [, setVariant] = useVariant(module.meta.id, module.meta.variants.map((item) => item.id));
    useEffect(() => {
        const params = new URLSearchParams(window.location.search);
        const asked = params.get("variant");
        if (asked) setVariant(asked);
        setState(params.get("state"));
        setReady(true);
    }, [setVariant]);
    if (!ready) return null;
    const bare = new URLSearchParams(window.location.search).has("bare");
    return (
        <IdeProvider>
        <DataNavProvider value={{ open: (page, next) => (window.location.href = `/data/${page}${next ? `?state=${next}` : ""}`), standalone: true }}>
            <LookRoot className="flex h-[100dvh] min-w-[1180px] flex-col overflow-hidden font-system text-[13px] [&_button:focus-visible]:outline-2 [&_button:focus-visible]:outline-offset-1 [&_button:focus-visible]:outline-[var(--focus)]" style={{ ...dataVars, background: g.window, color: g.text }}>
                <header className="flex h-11 shrink-0 items-center gap-4 pl-5 pr-4">
                    <Lights />
                    <h1 className="ml-2 text-[14px] font-semibold tracking-[-0.01em]">{module.meta.title}</h1>
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        FitFight
                    </span>
                </header>
                <main className="min-h-0 flex-1 px-2 pb-2">
                    <div className="h-full overflow-hidden rounded-[14px]" style={{ background: g.sheet, boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.045)" }}>
                        <DataPageView module={module} state={state} />
                    </div>
                </main>
                {bare ? null : <DataPicker meta={module.meta} />}
                <Toast />
            </LookRoot>
        </DataNavProvider>
        </IdeProvider>
    );
}
