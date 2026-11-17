"use client";

// E. By tag: the tag is the setting that decides the others, so the page is three columns, Local, Remote and
// Production, each with its rule. Drag a connection to another column to change its tag. A click opens the rest of its
// settings in a sheet from the right, over the board.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { X } from "lucide-react";
import { useEffect, useState } from "react";
import { IconButton, ProductionFrame, Source, TagMark, ease, floatShadow, g, stroke, tagColor, tagName } from "../../kit";
import type { Connection, Tag } from "../../data";
import * as L from "./logic";
import { ConnectionFacts, ConnectionNotice, kindIcon, ownSetting, sectionsOf, useWidth, type Store } from "./parts";

export function VariantE({ store, state }: { store: Store; state: string | null }) {
    const [measure, width] = useWidth();
    const [open, setOpen] = useState<string | null>(state ? store.selected.id : null);
    const [over, setOver] = useState<Tag | null>(null);
    const [dragging, setDragging] = useState<string | null>(null);
    const reduced = useReducedMotion();
    const opened = open ? L.ordered.find((item) => item.id === open) ?? null : null;
    const openTag = opened ? store.prefs(opened.id).tag : null;

    useEffect(() => {
        if (!open) return;
        const onKey = (event: KeyboardEvent) => {
            // A question asked over the sheet closes first.
            if (event.key === "Escape" && !store.ask) setOpen(null);
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [open, store.ask]);

    const show = (id: string) => {
        store.select(id);
        setOpen(id);
    };

    return (
        <ProductionFrame on={openTag === "production"} className="rounded-[inherit]">
            <div ref={measure} className="relative flex h-full min-h-0 flex-col" data-production={openTag === "production" || undefined}>
                <header className="flex h-12 shrink-0 items-center gap-3 px-5">
                    <h2 className="text-[14px] font-semibold tracking-[-0.01em]">Connections of {L.project}</h2>
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        Drag one to another column to change its tag. Kept on {L.hostName}.
                    </span>
                </header>
                <div className={`flex min-h-0 flex-1 gap-3 px-3 pb-3 ${width < 900 ? "gap-2 px-2 pb-2" : ""}`}>
                    {L.tags.map((tag) => {
                        const items = L.ordered.filter((item) => store.prefs(item.id).tag === tag);
                        const target = over === tag && dragging !== null && store.prefs(dragging).tag !== tag;
                        return (
                            <section
                                key={tag}
                                aria-label={tagName[tag]}
                                data-tag={tag}
                                onDragOver={(event) => {
                                    event.preventDefault();
                                    event.dataTransfer.dropEffect = "move";
                                    setOver(tag);
                                }}
                                onDragLeave={(event) => {
                                    if (!event.currentTarget.contains(event.relatedTarget as Node | null)) setOver(null);
                                }}
                                onDrop={(event) => {
                                    event.preventDefault();
                                    const id = event.dataTransfer.getData("text/plain");
                                    setOver(null);
                                    setDragging(null);
                                    if (id) store.setTag(id, tag);
                                }}
                                className="flex min-h-0 min-w-0 flex-1 flex-col rounded-[14px] transition-[box-shadow,background-color] duration-150"
                                style={{
                                    background: target ? "rgba(255,255,255,0.05)" : "rgba(255,255,255,0.022)",
                                    boxShadow: target ? `inset 0 0 0 1.5px ${tagColor[tag]}` : tag === "production" ? "inset 0 0 0 1px rgba(229,133,123,0.28)" : undefined,
                                }}
                            >
                                <div className="shrink-0 px-4 pb-3 pt-3.5">
                                    <div className="flex items-center gap-2">
                                        <span aria-hidden className="size-[8px] rounded-full" style={{ background: tagColor[tag], boxShadow: tag === "production" ? "0 0 0 3px rgba(229,133,123,0.16)" : undefined }} />
                                        <h3 className="text-[14px] font-semibold" style={{ color: tag === "production" ? "#F1A79F" : g.text }}>
                                            {tagName[tag]}
                                        </h3>
                                        <span className="text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                            {items.length}
                                        </span>
                                    </div>
                                    <p className="mt-1 text-[12.5px] leading-[1.45]" style={{ color: g.mute }}>
                                        {L.tagRule[tag]}
                                    </p>
                                </div>
                                <ul className="min-h-0 flex-1 space-y-1.5 overflow-y-auto px-2 pb-2 [scrollbar-width:thin]">
                                    {items.map((item) => (
                                        <li key={item.id}>
                                            <Card
                                                connection={item}
                                                store={store}
                                                open={open === item.id}
                                                lifted={dragging === item.id}
                                                onOpen={() => show(item.id)}
                                                onDrag={(on) => setDragging(on ? item.id : null)}
                                                compact={width < 1000}
                                            />
                                        </li>
                                    ))}
                                    {items.length ? null : (
                                        <li className="rounded-[10px] px-3 py-6 text-center text-[12.5px]" style={{ color: g.mute, boxShadow: `inset 0 0 0 1px ${g.line}` }}>
                                            Drop a connection here to make it {tagName[tag]}.
                                        </li>
                                    )}
                                </ul>
                            </section>
                        );
                    })}
                </div>
                <AnimatePresence>
                    {opened ? (
                        <>
                            <motion.div key="scrim" initial={reduced ? false : { opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.16, ease }} className="absolute inset-0 z-20 rounded-[inherit] bg-[rgba(10,10,9,0.45)]" onClick={() => setOpen(null)} />
                            <motion.aside
                                key="sheet"
                                role="dialog"
                                aria-label={`Settings of ${opened.name}`}
                                initial={reduced ? false : { x: 24, opacity: 0 }}
                                animate={{ x: 0, opacity: 1 }}
                                exit={{ x: 24, opacity: 0 }}
                                transition={{ duration: 0.18, ease }}
                                className="absolute bottom-2 right-2 top-2 z-30 flex flex-col overflow-hidden rounded-[14px]"
                                style={{ width: Math.min(480, width - 16), background: "#212120", boxShadow: floatShadow }}
                            >
                                <Sheet connection={opened} store={store} onClose={() => setOpen(null)} />
                            </motion.aside>
                        </>
                    ) : null}
                </AnimatePresence>
            </div>
        </ProductionFrame>
    );
}

function Card({ connection, store, open, lifted, onOpen, onDrag, compact }: { connection: Connection; store: Store; open: boolean; lifted: boolean; onOpen: () => void; onDrag: (on: boolean) => void; compact: boolean }) {
    const prefs = store.prefs(connection.id);
    const readOnly = L.readOnlyOf(connection);
    const Icon = kindIcon[connection.kind];
    const own = ownSetting(connection, prefs);
    const edits = readOnly.always ? "Read only, always" : prefs.edits ? (prefs.tag === "production" ? "Edits on until closed" : "Edits on") : prefs.tag === "production" ? "Edits ask each time" : "Read only";
    return (
        <button
            type="button"
            draggable
            aria-label={`${connection.name}, ${connection.product}, ${tagName[prefs.tag]}`}
            onDragStart={(event) => {
                event.dataTransfer.setData("text/plain", connection.id);
                event.dataTransfer.effectAllowed = "move";
                onDrag(true);
            }}
            onDragEnd={() => onDrag(false)}
            onClick={onOpen}
            className="group block w-full cursor-grab rounded-[11px] px-3 py-2.5 text-left transition-[background-color,opacity,box-shadow] duration-150 hover:bg-[#2D2D2C] active:cursor-grabbing"
            style={{ background: open ? "#2F2F2E" : g.raised, opacity: lifted ? 0.45 : 1, boxShadow: open ? "0 0 0 1px rgba(255,255,255,0.14)" : "0 1px 2px rgba(8,8,6,0.35)" }}
        >
            <span className="flex items-center gap-2">
                <Icon size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.soft }} aria-hidden />
                <span className="min-w-0 flex-1 truncate text-[13.5px] font-medium" style={{ color: g.text }}>
                    {connection.name}
                </span>
                <span title={edits} className="flex shrink-0 items-center gap-1.5 text-[12px]" style={{ color: prefs.edits && !readOnly.always ? g.text : g.mute }}>
                    <span aria-hidden className="size-[5px] rounded-full" style={{ background: prefs.edits && !readOnly.always ? g.green : "rgba(255,255,255,0.25)" }} />
                    {compact ? null : edits}
                </span>
            </span>
            <span className="mt-1 flex items-center gap-3 pl-[22px] text-[12px]" style={{ color: g.mute }}>
                <span className="min-w-0 flex-1 truncate">
                    {connection.product}, {connection.source.file}
                </span>
                {own && !compact ? <span className="shrink-0" style={{ color: g.soft }}>{own}</span> : null}
            </span>
        </button>
    );
}

function Sheet({ connection, store, onClose }: { connection: Connection; store: Store; onClose: () => void }) {
    const prefs = store.prefs(connection.id);
    return (
        <>
            <div className="flex shrink-0 items-start gap-3 px-5 pb-3 pt-4" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                <div className="min-w-0 flex-1">
                    <div className="flex items-center gap-2.5">
                        <h3 className="truncate text-[15px] font-semibold tracking-[-0.01em]">{connection.name}</h3>
                        <TagMark tag={prefs.tag} />
                    </div>
                    <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                        {connection.product}
                        {connection.server ? `, ${connection.server}` : ""}
                    </p>
                    <Source connection={connection} className="mt-0.5 block truncate" />
                </div>
                <IconButton label="Close" icon={X} onClick={onClose} />
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-5 pb-8 [scrollbar-width:thin]">
                <ConnectionNotice connection={connection} store={store} className="mt-4" />
                {sectionsOf(connection, store).map((section, index) => (
                    <section key={section.id} aria-label={section.title}>
                        {index ? (
                            <h4 className="pb-0.5 pt-6 text-[13.5px] font-medium" style={{ color: g.text }}>
                                {section.title}
                            </h4>
                        ) : null}
                        {section.rows.map((row) => (
                            <div key={row.id} className="py-2.5">
                                <div className="flex flex-wrap items-center gap-x-4 gap-y-2">
                                    <p className="min-w-0 flex-1 text-[13.5px]">{row.label}</p>
                                    {row.control}
                                </div>
                                <div className="mt-1 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                                    {row.detail}
                                </div>
                                {row.below}
                            </div>
                        ))}
                    </section>
                ))}
                <h4 className="pb-2.5 pt-6 text-[13.5px] font-medium">Connection</h4>
                <ConnectionFacts connection={connection} labelWidth={80} />
            </div>
        </>
    );
}
