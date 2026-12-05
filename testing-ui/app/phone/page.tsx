"use client";

// /phone: five designs of the iPhone app, side by side with what each one is about.
// ?v=p3 opens one design; ← → step between them; ?bare shows the phone alone (for screenshots).

import { useEffect, useState } from "react";
import { AppearanceContext, PhoneFrame } from "./kit";
import { PhoneProvider } from "./state";
import { designs } from "./variants";

export default function Page() {
    const [index, setIndex] = useState<number | null>(null);
    const [bare, setBare] = useState(false);
    const [mode, setMode] = useState<"light" | "dark">("light");
    // The phone is 898 points tall with its bezel: shrink it to fit a laptop window, never grow it.
    const [zoom, setZoom] = useState(1);
    // Opened on a phone: the design fills the screen, with no iPhone drawn around it.
    const [onPhone, setOnPhone] = useState<{ zoom: number; height: number } | null>(null);
    useEffect(() => {
        const fit = () => {
            setZoom(Math.min(1, (window.innerHeight - 48) / 922));
            const z = window.innerWidth / 402;
            setOnPhone(window.innerWidth < 600 ? { zoom: z, height: window.innerHeight / z } : null);
        };
        fit();
        window.addEventListener("resize", fit);
        return () => window.removeEventListener("resize", fit);
    }, []);

    useEffect(() => {
        const params = new URLSearchParams(window.location.search);
        const found = designs.findIndex((d) => d.meta.id === params.get("v"));
        setIndex(found < 0 ? 0 : found);
        setBare(params.has("bare"));
        setMode(params.get("mode") === "dark" ? "dark" : "light");
    }, []);

    const flip = () => {
        const next = mode === "dark" ? "light" : "dark";
        setMode(next);
        const url = new URL(window.location.href);
        url.searchParams.set("mode", next);
        window.history.replaceState(null, "", url);
    };

    const go = (next: number) => {
        const i = (next + designs.length) % designs.length;
        setIndex(i);
        const url = new URL(window.location.href);
        url.searchParams.set("v", designs[i].meta.id);
        window.history.replaceState(null, "", url);
    };

    useEffect(() => {
        const onKey = (e: KeyboardEvent) => {
            if (index === null || (e.target as HTMLElement).closest("input, textarea, [contenteditable]")) return;
            if (e.key === "ArrowRight") go(index + 1);
            if (e.key === "ArrowLeft") go(index - 1);
            if (e.key === "d") flip();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    });

    if (index === null) return null;
    const { meta, Design: Raw } = designs[index];
    const background = mode === "dark" ? meta.dark : meta.light;
    const design = (
        <AppearanceContext.Provider value={mode}>
            <Raw />
        </AppearanceContext.Provider>
    );
    // A new provider for each design, so one design's archives do not leak into the next.
    const phone = (
        <PhoneProvider key={meta.id}>
            <div style={{ zoom: bare ? 1 : zoom }}>
                <PhoneFrame tone={mode === "dark" ? "light" : "dark"} background={background}>
                    {design}
                </PhoneFrame>
            </div>
        </PhoneProvider>
    );

    if (onPhone && !bare)
        return (
            <div className="fixed inset-0 overflow-hidden overscroll-none" style={{ background }}>
                <div data-phone-screen className="relative overflow-hidden" style={{ zoom: onPhone.zoom, width: 402, height: onPhone.height, fontFamily: "var(--font-system)" }}>
                    <PhoneProvider key={meta.id}>
                        {design}
                    </PhoneProvider>
                    {/* The switcher sits where the drawn status bar would be: every design keeps that band free. */}
                    <div className="absolute inset-x-0 top-[12px] z-[200] flex justify-center">
                        <div className="flex items-center rounded-full bg-black/70 text-white shadow-lg ring-1 ring-white/15 backdrop-blur-xl">
                            <button onClick={() => go(index - 1)} className="flex h-[36px] w-[40px] items-center justify-center text-[20px]" aria-label="Previous design">
                                ‹
                            </button>
                            <span className="min-w-[120px] text-center text-[13px] font-semibold">
                                {index + 1} · {meta.name}
                            </span>
                            <button onClick={() => go(index + 1)} className="flex h-[36px] w-[40px] items-center justify-center text-[20px]" aria-label="Next design">
                                ›
                            </button>
                            <button onClick={flip} className="flex h-[36px] w-[44px] items-center justify-center border-l border-white/15 text-[15px]" aria-label="Light or dark">
                                {mode === "dark" ? "☀︎" : "☾"}
                            </button>
                        </div>
                    </div>
                </div>
            </div>
        );

    if (bare) return <div className="flex min-h-screen items-center justify-center bg-[#0e0e10] p-10">{phone}</div>;

    return (
        <div className="flex h-screen items-center justify-center gap-16 overflow-hidden bg-[radial-gradient(ellipse_at_top,#1d1d22,#0b0b0d_60%)] px-10 py-10 text-white" style={{ fontFamily: "var(--font-system)" }}>
            <aside className="flex max-h-full w-[340px] shrink-0 flex-col gap-7 overflow-y-auto py-2">
                <div>
                    <div className="text-[12px] font-medium uppercase tracking-[0.14em] text-white/40">Pitwall for iPhone</div>
                    <h1 className="mt-2 text-[28px] font-semibold tracking-[-0.02em]">The Drawer, five ways</h1>
                    <p className="mt-2 text-[14px] leading-[1.5] text-white/55">Five takes on the Drawer design, each in light and dark. Everything is live: swipe, tap, send, approve, merge.</p>
                </div>
                <nav className="flex flex-col gap-1">
                    {designs.map((d, i) => (
                        <button
                            key={d.meta.id}
                            onClick={() => go(i)}
                            className={`flex items-baseline gap-3 rounded-xl px-3 py-2.5 text-left transition-colors ${i === index ? "bg-white/[0.09]" : "hover:bg-white/[0.04]"}`}
                        >
                            <span className={`w-5 text-[13px] tabular-nums ${i === index ? "text-white" : "text-white/35"}`}>{i + 1}</span>
                            <span className="flex flex-col">
                                <span className={`text-[15px] font-medium ${i === index ? "text-white" : "text-white/70"}`}>{d.meta.name}</span>
                                <span className="text-[12.5px] text-white/40">{d.meta.inspiredBy}</span>
                            </span>
                        </button>
                    ))}
                </nav>
                <div className="flex flex-col gap-3 border-t border-white/10 pt-6">
                    <p className="text-[14px] leading-[1.55] text-white/75">{meta.idea}</p>
                    {meta.tryThis.length > 0 && (
                        <ul className="flex flex-col gap-2">
                            {meta.tryThis.map((line) => (
                                <li key={line} className="flex gap-2.5 text-[13px] leading-[1.45] text-white/55">
                                    <span className="mt-[7px] h-1 w-1 shrink-0 rounded-full bg-white/40" />
                                    {line}
                                </li>
                            ))}
                        </ul>
                    )}
                </div>
                <div className="flex items-center justify-between">
                    <div className="flex rounded-full bg-white/[0.07] p-1 text-[13px]">
                        {(["light", "dark"] as const).map((m) => (
                            <button key={m} onClick={() => m !== mode && flip()} className={`rounded-full px-4 py-1.5 capitalize ${m === mode ? "bg-white text-black" : "text-white/60"}`}>
                                {m}
                            </button>
                        ))}
                    </div>
                    <div className="text-[12px] text-white/30">← → designs · D light/dark</div>
                </div>
            </aside>
            {phone}
        </div>
    );
}
