"use client";

// From the files: the page reads like the files the engine read, in the order it read them (12.11, question 3).
// Each key is a line of its file, its address masked, and under it the connection it became. A rail on the left lists
// the files; the Keychain comes last, and adding a connection is writing one more line in it.

import { FileCog, FileText, KeyRound, Plus } from "lucide-react";
import { useRef, useState } from "react";
import { Button, Field, Source, TagMark, g, mono, stroke, tagName } from "../../kit";
import { filesOf, kindWord, makerOf } from "./logic";
import { needsYou, type Home, type Item } from "./model";
import { AddActions, AddressField, ConnectionMenu, KindIcon, Lede, Recognition, StateWords, Trouble, Unfold, useBringIntoView } from "./parts";

const keychain = "Keychain";
const fade = "linear-gradient(to right, #000 calc(100% - 32px), transparent)";

function FileGlyph({ file }: { file: string }) {
    const Icon = file === keychain ? KeyRound : file.startsWith(".env") ? FileText : FileCog;
    return <Icon size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />;
}

export function VariantE({ home }: { home: Home }) {
    useBringIntoView(home.focus);
    const main = useRef<HTMLDivElement>(null);
    const shown = home.items.filter(home.shown);
    const files = filesOf(home.items.filter((item) => !item.added).map((item) => item.connection))
        .map((file) => file.file)
        .concat(keychain);
    const [active, setActive] = useState(files[0]);
    const go = (file: string) => {
        setActive(file);
        main.current?.querySelector(`[data-file="${file}"]`)?.scrollIntoView({ block: "start", behavior: "smooth" });
    };
    const startAdding = () => {
        home.setAdding(true);
        const input = main.current?.querySelector<HTMLInputElement>("[data-add-line] input");
        input?.focus();
        input?.scrollIntoView({ block: "center", behavior: "smooth" });
    };
    return (
        <div data-variant="e" className="@container flex h-full">
            <nav aria-label="Files the engine read" className="hidden w-[240px] shrink-0 flex-col px-3 pb-4 pt-5 @4xl:flex">
                <Field placeholder="Filter" aria-label="Filter connections" autoComplete="off" spellCheck={false} value={home.query} onChange={(event) => home.setQuery(event.target.value)} />
                <p className="mt-6 px-2.5 text-[12.5px]" style={{ color: g.mute }}>
                    Read in this order
                </p>
                <ul className="mt-1.5 space-y-px">
                    {files.map((file) => {
                        const count = shown.filter((item) => item.connection.source.file === file).length;
                        const on = file === active;
                        return (
                            <li key={file}>
                                <button
                                    type="button"
                                    aria-current={on ? "true" : undefined}
                                    onClick={() => go(file)}
                                    className={`flex h-8 w-full items-center gap-2.5 rounded-[9px] px-2.5 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                >
                                    <FileGlyph file={file} />
                                    <span className={`${file === keychain ? "font-system text-[13px]" : `${mono} text-[12.5px]`} min-w-0 flex-1 truncate`} style={{ color: on ? g.text : g.soft }}>
                                        {file}
                                    </span>
                                    {/prod/i.test(file) ? <span aria-label="Production file" className="size-[6px] shrink-0 rounded-full" style={{ background: g.red }} /> : null}
                                    <span className="w-4 shrink-0 text-right text-[12px] tabular-nums" style={{ color: g.faint }}>
                                        {count || ""}
                                    </span>
                                </button>
                            </li>
                        );
                    })}
                </ul>
                <p className="mt-auto px-2.5 text-[12px] leading-[18px]" style={{ color: g.mute }}>
                    The files the dev command loads come first. Production files come last: listed, never the one that opens first.
                </p>
            </nav>

            <div
                ref={main}
                className="relative min-w-0 flex-1 overflow-y-auto [scrollbar-width:thin]"
                onScroll={(event) => {
                    const top = event.currentTarget.scrollTop + 96;
                    let current = files[0];
                    for (const file of files) {
                        const section = event.currentTarget.querySelector<HTMLElement>(`[data-file="${file}"]`);
                        if (section && section.offsetTop <= top) current = file;
                    }
                    setActive(current);
                }}
            >
                <div className="mx-auto w-full max-w-[940px] px-8 pb-24 pt-7">
                    <header className="flex items-center gap-4">
                        <div className="min-w-0 flex-1">
                            <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                                {home.items.length} connections
                            </h2>
                            <Lede home={home} className="mt-1" />
                        </div>
                        <Button icon={Plus} onClick={startAdding}>
                            Add a connection
                        </Button>
                    </header>

                    {files.map((file) => {
                        const lines = shown.filter((item) => item.connection.source.file === file);
                        if (file !== keychain && !lines.length) return null;
                        return (
                            <section key={file} data-file={file} aria-label={file} className="mt-9 scroll-mt-6">
                                <h3 className="flex items-center gap-2.5 px-3 pb-2.5">
                                    <FileGlyph file={file} />
                                    {file === keychain ? (
                                        <span className="text-[13.5px] font-medium" style={{ color: g.text }}>
                                            Keychain of {home.machine}
                                        </span>
                                    ) : (
                                        <span className={`${mono} text-[13px]`} style={{ color: g.text }}>
                                            {file}
                                        </span>
                                    )}
                                    <span className="ml-auto text-[12.5px]" style={{ color: g.mute }}>
                                        {file === keychain ? "Added by hand" : `${lines.length} ${lines.length === 1 ? "connection" : "connections"}`}
                                    </span>
                                </h3>
                                <ul className="space-y-0.5 rounded-[14px] p-1.5" style={{ background: "rgba(255,255,255,0.026)" }}>
                                    {lines.map((item) => (
                                        <Line key={item.connection.id} item={item} home={home} />
                                    ))}
                                    {file === keychain ? <AddLine home={home} /> : null}
                                </ul>
                            </section>
                        );
                    })}
                </div>
            </div>
        </div>
    );
}

/** One key of a file, as it reads in the file, and the connection it became. */
function Line({ item, home }: { item: Item; home: Home }) {
    const { connection } = item;
    const connected = item.live.kind === "connected";
    const waiting = needsYou(item);
    const env = connection.source.file.startsWith(".env");
    return (
        <li data-connection={connection.id} className="group relative rounded-[10px]" style={{ background: waiting ? "rgba(255,255,255,0.03)" : undefined }}>
            {connected ? (
                <button
                    type="button"
                    aria-label={`Open ${connection.name}, ${connection.product}, ${tagName[connection.tag]}`}
                    onClick={() => home.open(item)}
                    className="absolute inset-0 rounded-[10px] transition-colors duration-150 hover:bg-[var(--tint)]"
                />
            ) : null}
            <div className="pointer-events-none relative px-3 pb-2.5 pt-2.5">
                <p className={`${mono} overflow-hidden whitespace-nowrap text-[12.5px] leading-[20px]`} style={{ maskImage: fade, WebkitMaskImage: fade }}>
                    <span style={{ color: g.text }}>{item.added ? connection.name : connection.source.key}</span>
                    <span style={{ color: g.faint }}>{env ? "=" : ": "}</span>
                    <span style={{ color: g.mute }}>{connection.address}</span>
                </p>
                <div className="mt-2 flex min-w-0 items-center gap-2.5">
                    <KindIcon kind={connection.kind} size={22} />
                    <span className="shrink-0 text-[13px] font-medium" style={{ color: g.text }}>
                        {connection.name}
                    </span>
                    <span className="min-w-0 truncate text-[12.5px]" style={{ color: g.mute }}>
                        {makerOf(connection) ?? kindWord[connection.kind]}
                    </span>
                    <TagMark tag={connection.tag} size="sm" />
                    <span className="flex-1" />
                    {connected ? (
                        <span className="flex min-w-0 items-baseline gap-3">
                            <span className="truncate text-[12.5px]" style={{ color: g.soft }}>
                                {connection.summary}
                            </span>
                            <span className="hidden shrink-0 text-[12px] @3xl:inline" style={{ color: g.mute }}>
                                {connection.server}
                            </span>
                        </span>
                    ) : (
                        <StateWords item={item} size="sm" />
                    )}
                    <span className="pointer-events-auto -my-1 opacity-0 transition-opacity duration-150 focus-within:opacity-100 group-hover:opacity-100 has-[[aria-expanded=true]]:opacity-100">
                        <ConnectionMenu item={item} home={home} />
                    </span>
                </div>
            </div>
            {waiting ? (
                <div className="relative px-3 pb-3.5 pl-[44px]">
                    <Trouble item={item} home={home} />
                </div>
            ) : null}
        </li>
    );
}

/** The next line of the Keychain: paste an address, read what it is, add it. */
function AddLine({ home }: { home: Home }) {
    const open = home.adding || home.draft.text.length > 0;
    return (
        <li data-add-line className="rounded-[10px]" style={{ background: open ? "rgba(255,255,255,0.03)" : undefined }}>
            <AddressField home={home} autoFocus={home.adding && !home.draft.text} placeholder="Paste an address to add a connection" bare />
            <Unfold open={open}>
                <div className="px-3 pb-3.5 pt-3">
                    <Recognition home={home} layout="wide" />
                    <div className="mt-5">
                        <AddActions home={home} />
                    </div>
                </div>
            </Unfold>
        </li>
    );
}
