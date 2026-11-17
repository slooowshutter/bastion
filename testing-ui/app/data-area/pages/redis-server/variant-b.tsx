"use client";

// B. Sidebar: a list of views at the left, each with its one live number, and one view at a time with the whole room.

import { Lock } from "lucide-react";
import { useState } from "react";
import { Source, fmt, g } from "../../kit";
import { connectionOf } from "./logic";
import type { LiveView as LiveViewId, Model } from "./model";
import { useSize, BiggestKeys, ClientList, ConnectionSwitch, ConsoleView, DatabaseList, HitBar, HitWords, LocalOff, MemoryBar, MemoryWords, MonitorView, PolicyWords, PrefixMemory, PubSubView, ReadOnlyMark, SlowDetail, SlowLog, WalkHead, clientWords, hitDetail, serverWords } from "./parts";

type ViewId = "overview" | "slowlog" | "bigkeys" | LiveViewId;

const titles: Record<ViewId, { title: string; note: string }> = {
    overview: { title: "Overview", note: "What INFO says, read again every 2 seconds." },
    slowlog: { title: "Slow log", note: "The commands that took longer than 10 ms, newest first, as Redis keeps them." },
    bigkeys: { title: "Big keys", note: "Every key of db0 with its size, and what each prefix holds. On demand only." },
    pubsub: { title: "Pub/Sub", note: "Listen to a channel or a pattern, and see each message as it comes." },
    monitor: { title: "MONITOR", note: "Every command the server gets, live. Local only." },
    console: { title: "Console", note: "One line, like redis-cli, with the help of each command as you type." },
};

function firstView(model: Model): ViewId {
    if (model.shot?.startsWith("bigkeys")) return "bigkeys";
    if (model.shot === "slowlog") return "slowlog";
    if (model.shot === "pubsub") return "pubsub";
    if (model.shot?.startsWith("monitor")) return "monitor";
    if (model.shot?.startsWith("console") || model.shot === "local-console") return "console";
    return "overview";
}

export function VariantB({ model }: { model: Model }) {
    const [view, setViewState] = useState<ViewId>(() => firstView(model));
    const [picked, setPicked] = useState<number | null>(model.facts?.slowlog[0]?.id ?? null);
    const facts = model.facts;
    const connection = connectionOf(model.conn);
    const [main, size] = useSize<HTMLElement>();
    const roomy = size.w === 0 || size.w >= 900;
    const setView = (next: ViewId) => {
        setViewState(next);
        if (next === "pubsub" || next === "monitor" || next === "console") model.setView(next);
    };
    // A command of the console can open Pub/Sub or MONITOR: follow it.
    const shown: ViewId = (view === "pubsub" || view === "monitor" || view === "console") && model.view !== view ? model.view : view;

    const walk = model.walk;
    const items: { id: ViewId; fact: React.ReactNode }[] = facts
        ? [
              { id: "overview", fact: facts.memory.max ? `${Math.round((facts.memory.used / facts.memory.max) * 100)} percent full` : fmt.bytes(facts.memory.used) },
              { id: "slowlog", fact: facts.slowlog.length ? String(facts.slowlog.length) : "Empty" },
              { id: "bigkeys", fact: walk.status === "walking" ? `${Math.floor((walk.read / walk.total) * 100)} percent` : walk.status === "stopped" ? "Stopped" : walk.status === "done" ? `${walk.top.length} keys` : null },
              { id: "pubsub", fact: model.pubsub.subs.length ? <Live text={fmt.int(model.pubsub.total)} /> : null },
              { id: "monitor", fact: model.conn !== "redis-local" ? <Lock size={12} strokeWidth={1.6} aria-label="Local only" /> : model.monitor.running ? <Live text={`${model.monitor.perSecond} a second`} /> : null },
              { id: "console", fact: model.console.entries.length ? String(model.console.entries.length) : null },
          ]
        : [];

    return (
        <div className="flex h-full min-h-0">
            <nav aria-label="Server views" className="flex w-[244px] shrink-0 flex-col" style={{ background: "rgba(0,0,0,0.16)" }}>
                <div className="px-4 pb-4 pt-4">
                    <ConnectionSwitch model={model} size="sm" />
                    <Source connection={connection} className="mt-1 block leading-[1.5]" />
                </div>
                <ul className="flex-1 space-y-0.5 px-2">
                    {items.map((item) => {
                        const on = shown === item.id;
                        return (
                            <li key={item.id}>
                                <button
                                    type="button"
                                    aria-current={on ? "page" : undefined}
                                    onClick={() => setView(item.id)}
                                    className={`flex h-9 w-full items-center gap-3 rounded-lg px-2.5 text-left text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)] text-[var(--text)]" : "text-[var(--soft)] hover:bg-[var(--tint)] hover:text-[var(--text)]"}`}
                                >
                                    <span className="min-w-0 flex-1 truncate">{titles[item.id].title}</span>
                                    <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                        {item.fact}
                                    </span>
                                </button>
                            </li>
                        );
                    })}
                </ul>
                {facts ? (
                    <div className="space-y-1.5 px-4 pb-4 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                        <ReadOnlyMark facts={facts} />
                        <p>{serverWords(facts)}</p>
                    </div>
                ) : null}
            </nav>

            <main ref={main} className="flex min-w-0 flex-1 flex-col">
                {!facts ? (
                    <LocalOff model={model} />
                ) : (
                    <>
                        <header className="shrink-0 px-7 pb-4 pt-5">
                            <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                                {titles[shown].title}
                            </h2>
                            <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                                {shown === "slowlog" && !facts.slowlog.length ? "Nothing slow so far." : titles[shown].note}
                            </p>
                        </header>
                        <div className="min-h-0 flex-1">
                            {shown === "overview" ? (
                                <Overview model={model} go={setView} />
                            ) : shown === "slowlog" ? (
                                <div className="flex h-full min-h-0 gap-8 px-7 pb-6">
                                    <div className="min-w-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                                        <SlowLog facts={facts} wide={roomy} expand={!roomy} picked={picked} onPick={(entry) => setPicked(roomy || picked !== entry.id ? entry.id : null)} />
                                    </div>
                                    {roomy && facts.slowlog.find((entry) => entry.id === picked) ? (
                                        <aside className="w-[340px] shrink-0 overflow-y-auto rounded-[12px] p-4" style={{ background: "rgba(255,255,255,0.03)" }}>
                                            <SlowDetail entry={facts.slowlog.find((entry) => entry.id === picked) ?? facts.slowlog[0]} facts={facts} />
                                        </aside>
                                    ) : null}
                                </div>
                            ) : shown === "bigkeys" ? (
                                <div className="flex h-full min-h-0 flex-col px-7 pb-6">
                                    <WalkHead model={model} />
                                    {walk.status !== "idle" ? (
                                        <div className="mt-6 grid min-h-0 flex-1 gap-10 [grid-template-columns:minmax(260px,0.8fr)_minmax(0,1.2fr)]">
                                            <div className="min-h-0 overflow-y-auto [scrollbar-width:thin]">
                                                <h3 className="mb-3 text-[13px] font-medium" style={{ color: g.soft }}>
                                                    Memory by prefix
                                                </h3>
                                                <PrefixMemory model={model} />
                                            </div>
                                            <div className="min-h-0 overflow-y-auto pr-1 [scrollbar-width:thin]">
                                                <h3 className="mb-3 text-[13px] font-medium" style={{ color: g.soft }}>
                                                    The {walk.top.length} biggest keys{walk.status === "done" ? "" : " so far"}
                                                </h3>
                                                <BiggestKeys model={model} />
                                            </div>
                                        </div>
                                    ) : null}
                                </div>
                            ) : shown === "pubsub" ? (
                                <div className="h-full px-3">
                                    <PubSubView model={model} />
                                </div>
                            ) : shown === "monitor" ? (
                                <div className="h-full px-3">
                                    <MonitorView model={model} />
                                </div>
                            ) : (
                                <div className="h-full px-3">
                                    <ConsoleView model={model} />
                                </div>
                            )}
                        </div>
                    </>
                )}
            </main>
        </div>
    );
}

function Live({ text }: { text: string }) {
    return (
        <span className="inline-flex items-center gap-1.5">
            <span aria-hidden className="ide-pulse size-[6px] rounded-full" style={{ background: g.soft }} />
            {text}
        </span>
    );
}

function Overview({ model, go }: { model: Model; go: (view: ViewId) => void }) {
    const facts = model.facts;
    if (!facts) return null;
    return (
        <div className="h-full overflow-y-auto px-7 pb-10 [scrollbar-width:thin]">
            <div className="max-w-[880px]">
                <div className="rounded-[14px] p-5" style={{ background: "rgba(255,255,255,0.03)" }}>
                    <div className="mb-3.5 flex items-baseline gap-3">
                        <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                            Memory
                        </h3>
                        <MemoryWords facts={facts} className="text-[13.5px]" />
                        {facts.memory.max ? (
                            <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                Peak {fmt.bytes(facts.memory.peak)}
                            </span>
                        ) : null}
                    </div>
                    <MemoryBar facts={facts} height={10} />
                    <PolicyWords facts={facts} className="mt-4" />
                </div>
                <div className="mt-8 grid gap-x-10 gap-y-8 [grid-template-columns:repeat(auto-fit,minmax(250px,1fr))]">
                    <section>
                        <h3 className="mb-2 text-[13.5px] font-semibold" style={{ color: g.text }}>
                            Reads
                        </h3>
                        <HitWords facts={facts} className="text-[13.5px]" />
                        <div className="my-3">
                            <HitBar facts={facts} />
                        </div>
                        <p className="text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                            {hitDetail(facts)} Now {fmt.int(facts.opsPerSecond)} commands a second.
                        </p>
                    </section>
                    <section>
                        <h3 className="mb-2 text-[13.5px] font-semibold" style={{ color: g.text }}>
                            Clients
                        </h3>
                        <p className="mb-2.5 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                            {clientWords(facts)}
                        </p>
                        <ClientList facts={facts} dense />
                    </section>
                    <section>
                        <h3 className="mb-3 text-[13.5px] font-semibold" style={{ color: g.text }}>
                            Keys
                        </h3>
                        <DatabaseList facts={facts} dense />
                    </section>
                </div>
                <div className="mt-10 grid gap-x-10 gap-y-8 [grid-template-columns:repeat(auto-fit,minmax(320px,1fr))]">
                    <section>
                        <div className="mb-2 flex items-baseline gap-3">
                            <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                                Slowest lately
                            </h3>
                            {facts.slowlog.length > 3 ? (
                                <button type="button" onClick={() => go("slowlog")} className="ml-auto rounded-md px-1.5 text-[12.5px] hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.soft }}>
                                    All {facts.slowlog.length}
                                </button>
                            ) : null}
                        </div>
                        <SlowLog facts={facts} dense limit={3} onPick={() => go("slowlog")} />
                    </section>
                    <section>
                        <div className="mb-2.5 flex items-baseline gap-3">
                            <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                                Big keys
                            </h3>
                            {model.walk.status !== "idle" ? (
                                <button type="button" onClick={() => go("bigkeys")} className="ml-auto rounded-md px-1.5 text-[12.5px] hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.soft }}>
                                    The {model.walk.top.length} biggest
                                </button>
                            ) : null}
                        </div>
                        <WalkHead model={model} compact />
                        {model.walk.status !== "idle" ? (
                            <div className="mt-3">
                                <PrefixMemory model={model} dense limit={3} />
                            </div>
                        ) : null}
                    </section>
                </div>
            </div>
        </div>
    );
}
