"use client";

// D. Console first: the console is the page, with the help of each command as you type. Pub/Sub and MONITOR are tabs
// beside it. The server's facts wait in a narrow inspector at the right; a slow command there goes back into the console.

import { PanelRightClose, PanelRightOpen } from "lucide-react";
import { useState } from "react";
import { Button, IconButton, Source, fmt, g, mono } from "../../kit";
import { connectionOf, micros, policyShort } from "./logic";
import type { Model } from "./model";
import { BiggestKeys, ConnectionSwitch, DatabaseList, HitBar, HitWords, LiveTabs, LiveView, LocalOff, MemoryBar, MemoryWords, PrefixMemory, ReadOnlyMark, WalkHead, clientWords, serverWords } from "./parts";

function Block({ title, aside, children }: { title: string; aside?: React.ReactNode; children: React.ReactNode }) {
    return (
        <section className="px-4 py-3.5" style={{ boxShadow: "inset 0 -1px 0 rgba(255,255,255,0.045)" }}>
            <div className="mb-2 flex items-baseline gap-2">
                <h3 className="text-[12.5px] font-semibold" style={{ color: g.text }}>
                    {title}
                </h3>
                {aside ? (
                    <span className="ml-auto truncate text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {aside}
                    </span>
                ) : null}
            </div>
            {children}
        </section>
    );
}

export function VariantD({ model }: { model: Model }) {
    const facts = model.facts;
    const connection = connectionOf(model.conn);
    const [inspector, setInspector] = useState(true);
    const [allKeys, setAllKeys] = useState(false);

    return (
        <div className="flex h-full min-h-0">
            <main className="@container flex min-w-0 flex-1 flex-col">
                <header className="flex h-12 shrink-0 items-center gap-3 pl-4 pr-3">
                    <ConnectionSwitch model={model} size="sm" />
                    <Source connection={connection} className="hidden truncate @[720px]:inline" />
                    <span className="flex-1" />
                    {facts ? <LiveTabs model={model} views={["console", "pubsub", "monitor"]} /> : null}
                    <IconButton label={inspector ? "Hide the server's facts" : "Show the server's facts"} icon={inspector ? PanelRightClose : PanelRightOpen} onClick={() => setInspector(!inspector)} />
                </header>
                <div className="min-h-0 flex-1">{facts ? <LiveView model={model} /> : <LocalOff model={model} />}</div>
            </main>

            {facts && inspector ? (
                <aside aria-label="The server" className="w-[318px] shrink-0 overflow-y-auto [scrollbar-width:thin]" style={{ background: "rgba(0,0,0,0.16)" }}>
                    <div className="px-4 pb-3 pt-4">
                        <p className="text-[12.5px] leading-[1.5]" style={{ color: g.soft }}>
                            {serverWords(facts)}
                        </p>
                        <div className="mt-1.5">
                            <ReadOnlyMark facts={facts} />
                        </div>
                    </div>
                    <Block title="Memory" aside={facts.memory.max ? `Peak ${fmt.bytes(facts.memory.peak)}` : undefined}>
                        <MemoryWords facts={facts} className="text-[13px]" />
                        <div className="mb-2.5 mt-2">
                            <MemoryBar facts={facts} height={6} />
                        </div>
                        <p className="text-[12.5px] leading-[1.5]" style={{ color: g.soft }} title={facts.memory.note}>
                            <span className={mono} style={{ color: g.text }}>
                                {facts.memory.policy}
                            </span>{" "}
                            {policyShort(facts.memory.policy)}.
                        </p>
                    </Block>
                    <Block title="Reads" aside={`${fmt.int(facts.opsPerSecond)} a second`}>
                        <HitWords facts={facts} className="text-[13px]" />
                        <div className="mt-2">
                            <HitBar facts={facts} height={5} />
                        </div>
                    </Block>
                    <Block title="Clients">
                        <p className="text-[12.5px] leading-[1.5]" style={{ color: g.soft }}>
                            {clientWords(facts)}
                        </p>
                    </Block>
                    <Block title="Keys">
                        <DatabaseList facts={facts} dense />
                    </Block>
                    <Block title="Slow log" aside={facts.slowlog.length ? "Click to edit in the console" : undefined}>
                        {facts.slowlog.length ? (
                            <ul className="-mx-2">
                                {facts.slowlog.map((entry) => (
                                    <li key={entry.id}>
                                        <button
                                            type="button"
                                            title={`${entry.command}\n${entry.client}`}
                                            onClick={() => {
                                                model.setView("console");
                                                model.console.setInput(entry.command.includes("…") ? entry.command.split("…")[0].trim() : entry.command);
                                            }}
                                            className="block w-full rounded-lg px-2 py-1.5 text-left transition-colors duration-150 hover:bg-[var(--tint)]"
                                        >
                                            <span className="flex items-baseline gap-2 text-[12px] tabular-nums">
                                                <span style={{ color: g.text }}>{micros(entry.micros)}</span>
                                                <span style={{ color: g.mute }}>{entry.at}</span>
                                                <span className="ml-auto truncate" style={{ color: g.mute }}>
                                                    {entry.client.split(" ").slice(1).join(" ")}
                                                </span>
                                            </span>
                                            <span className={`${mono} block truncate text-[11.5px]`} style={{ color: g.soft }}>
                                                {entry.command}
                                            </span>
                                        </button>
                                    </li>
                                ))}
                            </ul>
                        ) : (
                            <p className="text-[12.5px]" style={{ color: g.mute }}>
                                Nothing took longer than {micros(facts.slowerThan)}.
                            </p>
                        )}
                    </Block>
                    <Block title="Big keys">
                        <WalkHead model={model} compact />
                        {model.walk.status !== "idle" ? (
                            <div className="mt-3 space-y-3">
                                <PrefixMemory model={model} dense limit={5} />
                                <BiggestKeys model={model} dense limit={allKeys ? 50 : 8} under="#1d1d1c" />
                                {model.walk.top.length > 8 ? (
                                    <Button size="sm" tone="ghost" className="-ml-2" onClick={() => setAllKeys(!allKeys)}>
                                        {allKeys ? "Show the first 8" : `Show all ${model.walk.top.length}`}
                                    </Button>
                                ) : null}
                            </div>
                        ) : null}
                    </Block>
                </aside>
            ) : null}
        </div>
    );
}
