"use client";

// A. Drawer: the server reads as one calm page, top to bottom. Pub/Sub, MONITOR and the console rise from a drawer
// at the bottom, like the terminal of v11, and fold away with cmd-J.

import { ChevronDown, ChevronUp } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { IconButton, Kbd, Section, Source, fmt, g } from "../../kit";
import { connectionOf } from "./logic";
import type { Model } from "./model";
import { BiggestKeys, ClientList, ConnectionSwitch, DatabaseList, HitBar, HitWords, LiveTabs, LiveView, LocalOff, MemoryBar, MemoryWords, PolicyWords, PrefixMemory, ReadOnlyMark, SlowLog, WalkHead, clientWords, hitDetail, serverWords } from "./parts";

export function VariantA({ model }: { model: Model }) {
    const facts = model.facts;
    const connection = connectionOf(model.conn);
    const shotLive = model.shot === "pubsub" || model.shot?.startsWith("monitor") || model.shot?.startsWith("console") || model.shot === "local-console";
    const [open, setOpen] = useState(model.shot === null || Boolean(shotLive));
    const [height, setHeight] = useState(model.shot?.startsWith("console") ? 380 : 300);
    const [picked, setPicked] = useState<number | null>(model.shot === "slowlog" ? (facts?.slowlog[0]?.id ?? null) : null);
    const page = useRef<HTMLDivElement>(null);
    const bigKeys = useRef<HTMLElement>(null);
    const slow = useRef<HTMLElement>(null);
    useOpenOnTab(open, setOpen, model.view);

    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (event.metaKey && event.key.toLowerCase() === "j") {
                event.preventDefault();
                setOpen((value) => !value);
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, []);
    useEffect(() => {
        const target = model.shot?.startsWith("bigkeys") ? bigKeys.current : model.shot === "slowlog" ? slow.current : null;
        if (target && page.current) page.current.scrollTop = target.offsetTop - 24;
    }, [model.shot]);

    const startDrag = (event: React.PointerEvent) => {
        const startY = event.clientY;
        const start = height;
        const move = (next: PointerEvent) => setHeight(Math.max(180, Math.min(window.innerHeight - 260, start + startY - next.clientY)));
        const up = () => {
            window.removeEventListener("pointermove", move);
            window.removeEventListener("pointerup", up);
        };
        window.addEventListener("pointermove", move);
        window.addEventListener("pointerup", up);
    };

    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="mx-auto w-full max-w-[984px] shrink-0 px-8 pb-2 pt-5">
                <div className="flex items-center gap-3">
                    <ConnectionSwitch model={model} />
                    <Source connection={connection} />
                    <span className="ml-auto">{facts ? <ReadOnlyMark facts={facts} /> : null}</span>
                </div>
                {facts ? (
                    <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                        {serverWords(facts)}
                    </p>
                ) : null}
            </header>
            {!facts ? (
                <LocalOff model={model} />
            ) : (
                <>
                    <div ref={page} className="relative min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                        <div className="mx-auto max-w-[984px] space-y-10 px-8 pb-12 pt-6">
                            <Section title="Memory" aside={facts.memory.max ? `Peak ${fmt.bytes(facts.memory.peak)}` : undefined}>
                                <div className="mb-3 flex items-baseline gap-3">
                                    <MemoryWords facts={facts} />
                                    {facts.memory.max ? (
                                        <span className="text-[13px] tabular-nums" style={{ color: g.mute }}>
                                            {Math.round((facts.memory.used / facts.memory.max) * 100)} percent full
                                        </span>
                                    ) : null}
                                </div>
                                <MemoryBar facts={facts} height={8} />
                                <PolicyWords facts={facts} className="mt-4" />
                            </Section>

                            <div className="grid gap-x-12 gap-y-10 [grid-template-columns:repeat(auto-fit,minmax(300px,1fr))]">
                                <div className="space-y-10">
                                    <Section title="Reads" aside={`${fmt.int(facts.opsPerSecond)} commands a second`}>
                                        <HitWords facts={facts} className="text-[14px]" />
                                        <div className="mb-2 mt-3">
                                            <HitBar facts={facts} />
                                        </div>
                                        <p className="text-[12.5px] leading-[1.55] [text-wrap:pretty]" style={{ color: g.mute }}>
                                            {hitDetail(facts)}
                                        </p>
                                    </Section>
                                    <Section title="Keys">
                                        <DatabaseList facts={facts} />
                                    </Section>
                                </div>
                                <Section title="Clients">
                                    <p className="mb-2.5 text-[13px] leading-[1.55]" style={{ color: g.soft }}>
                                        {clientWords(facts)}
                                    </p>
                                    <ClientList facts={facts} />
                                </Section>
                            </div>

                            <section ref={slow}>
                                <Section title="Slow log" aside={facts.slowlog.length ? `Slower than ${(facts.slowerThan / 1000).toFixed(0)} ms, newest first` : undefined}>
                                    <SlowLog facts={facts} picked={picked} onPick={(entry) => setPicked(picked === entry.id ? null : entry.id)} expand />
                                </Section>
                            </section>

                            <section ref={bigKeys}>
                                <Section title="Big keys">
                                    <WalkHead model={model} />
                                    {model.walk.status !== "idle" ? (
                                        <div className="mt-6 grid gap-10 [grid-template-columns:repeat(auto-fit,minmax(320px,1fr))]">
                                            <div>
                                                <h4 className="mb-3 text-[13px] font-medium" style={{ color: g.soft }}>
                                                    Memory by prefix
                                                </h4>
                                                <PrefixMemory model={model} />
                                            </div>
                                            <div>
                                                <h4 className="mb-3 text-[13px] font-medium" style={{ color: g.soft }}>
                                                    The {Math.min(50, model.walk.top.length)} biggest keys{model.walk.status === "done" ? "" : " so far"}
                                                </h4>
                                                <BiggestKeys model={model} />
                                            </div>
                                        </div>
                                    ) : null}
                                </Section>
                            </section>
                        </div>
                    </div>

                    <div className="@container relative shrink-0 rounded-t-[14px]" style={{ height: open ? height : 44, background: "#232322", boxShadow: "0 -1px 0 rgba(255,255,255,0.06), 0 -18px 36px -24px rgba(8,8,6,0.9)" }}>
                        {open ? <div role="separator" aria-orientation="horizontal" aria-label="Drag to resize the drawer" onPointerDown={startDrag} className="absolute inset-x-0 -top-1 z-10 h-2 cursor-row-resize" /> : null}
                        <div className="flex h-11 items-center gap-2 px-3">
                            <LiveTabs model={model} className="flex-1" />
                            <span className="hidden items-center gap-1 text-[12px] @[640px]:flex" style={{ color: g.mute }}>
                                <Kbd>⌘</Kbd>
                                <Kbd>J</Kbd>
                            </span>
                            <IconButton label={open ? "Fold the drawer" : "Open the drawer"} icon={open ? ChevronDown : ChevronUp} onClick={() => setOpen(!open)} />
                        </div>
                        {open ? (
                            <div className="h-[calc(100%-44px)] min-h-0">
                                <LiveView model={model} />
                            </div>
                        ) : null}
                    </div>
                </>
            )}
        </div>
    );
}

/** Opening a tab of the folded drawer opens the drawer too. */
function useOpenOnTab(open: boolean, setOpen: (open: boolean) => void, view: string) {
    const last = useRef(view);
    useEffect(() => {
        if (last.current !== view && !open) setOpen(true);
        last.current = view;
    }, [view, open, setOpen]);
}
