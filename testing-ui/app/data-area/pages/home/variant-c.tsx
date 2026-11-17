"use client";

// Environments: the tag is the structure. Three lanes, Local, Remote and Production, each with its rule for edits
// (12.1), and the Production lane drawn with the red edge its screens will have. A card shows what a connection holds;
// the server waits for the hover. "Add a connection" drops from its button, over the lanes, without leaving the page.

import { useReducedMotion, motion } from "framer-motion";
import { Plus } from "lucide-react";
import { useState } from "react";
import { createPortal } from "react-dom";
import type { Tag } from "../../data";
import { Button, Source, dataVars, ease, floatShadow, g, tagName, useDismiss } from "../../kit";
import { byFileOrder, kindWord, makerOf, tagRule } from "./logic";
import { needsYou, type Home, type Item } from "./model";
import { AddActions, AddressField, ConnectionMenu, KindIcon, Lede, Recognition, StateWords, TagDot, Trouble, WithCodeFace, useBringIntoView } from "./parts";

const lanes: Tag[] = ["local", "remote", "production"];

export function VariantC({ home }: { home: Home }) {
    useBringIntoView(home.focus);
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const adding = home.adding && anchor !== null;
    return (
        <div data-variant="c" className="flex h-full flex-col">
            <header className="flex shrink-0 items-center gap-4 px-6 pb-4 pt-5">
                <div className="min-w-0 flex-1">
                    <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        {home.items.length} connections
                    </h2>
                    <Lede home={home} className="mt-1" />
                </div>
                <span
                    ref={(element) => {
                        // A state can ask for the form before any click: anchor it under the button once it is drawn.
                        if (element && home.adding && !anchor) setAnchor(element.getBoundingClientRect());
                    }}
                >
                    <Button
                        icon={Plus}
                        aria-expanded={adding}
                        aria-haspopup="dialog"
                        onClick={(event) => {
                            setAnchor(event.currentTarget.getBoundingClientRect());
                            home.setAdding(true);
                        }}
                    >
                        Add a connection
                    </Button>
                </span>
            </header>
            <div className="grid min-h-0 flex-1 gap-2 overflow-x-auto px-2 pb-2 [grid-template-columns:repeat(3,minmax(236px,1fr))]">
                {lanes.map((tag) => (
                    <Lane
                        key={tag}
                        tag={tag}
                        items={home.items.filter((item) => item.connection.tag === tag && home.shown(item)).sort((a, b) => Number(needsYou(b)) - Number(needsYou(a)) || byFileOrder(a.connection, b.connection))}
                        home={home}
                    />
                ))}
            </div>
            {adding ? (
                <AddPopover
                    anchor={anchor}
                    home={home}
                    onClose={() => {
                        home.setAdding(false);
                        setAnchor(null);
                    }}
                />
            ) : null}
        </div>
    );
}

function Lane({ tag, items, home }: { tag: Tag; items: Item[]; home: Home }) {
    const waiting = items.filter(needsYou).length;
    return (
        <section
            aria-label={tagName[tag]}
            className="flex min-h-0 flex-col rounded-[14px]"
            style={{ background: "rgba(255,255,255,0.022)", boxShadow: tag === "production" ? "inset 0 0 0 1.5px rgba(229,133,123,0.55), inset 0 0 28px -12px rgba(229,133,123,0.3)" : undefined }}
        >
            <header className="shrink-0 px-4 pb-3.5 pt-4">
                <h3 className="flex items-center gap-2.5 text-[14px] font-semibold tracking-[-0.005em]" style={{ color: tag === "production" ? g.red : g.text }}>
                    <TagDot tag={tag} />
                    {tagName[tag]}
                    <span className="font-normal tabular-nums" style={{ color: g.faint }}>
                        {items.length}
                    </span>
                    {waiting ? (
                        <span className="ml-auto text-[12px] font-normal" style={{ color: g.mute }}>
                            {waiting} {waiting === 1 ? "needs" : "need"} you
                        </span>
                    ) : null}
                </h3>
                <p className="mt-1 pl-[17px] text-[12.5px] leading-[18px]" style={{ color: g.mute }}>
                    {tagRule[tag]}
                </p>
            </header>
            <ul className="min-h-0 flex-1 space-y-1.5 overflow-y-auto px-2 pb-2 [scrollbar-width:thin]">
                {items.map((item) => (
                    <Card key={item.connection.id} item={item} home={home} />
                ))}
            </ul>
        </section>
    );
}

function Card({ item, home }: { item: Item; home: Home }) {
    const { connection } = item;
    const connected = item.live.kind === "connected";
    const waiting = needsYou(item);
    return (
        <li data-connection={connection.id} className="group relative rounded-[11px]" style={{ background: waiting ? "rgba(255,255,255,0.05)" : "rgba(255,255,255,0.03)" }}>
            {connected ? (
                <button
                    type="button"
                    title={connection.server ? `${connection.product}, ${connection.server}` : connection.product}
                    aria-label={`Open ${connection.name}, ${connection.product}, ${tagName[connection.tag]}`}
                    onClick={() => home.open(item)}
                    className="absolute inset-0 rounded-[11px] transition-colors duration-150 hover:bg-white/[0.035]"
                />
            ) : null}
            <div className="pointer-events-none relative flex items-start gap-3 px-3 py-3">
                <KindIcon kind={connection.kind} size={28} />
                <div className="min-w-0 flex-1">
                    <p className="flex min-w-0 items-baseline gap-2 pr-6">
                        <span className="truncate text-[13px] font-medium" style={{ color: g.text }}>
                            {connection.name}
                        </span>
                        <span className="truncate text-[12px]" style={{ color: g.mute }}>
                            {makerOf(connection) ?? kindWord[connection.kind]}
                        </span>
                    </p>
                    <Source connection={connection} className="mt-0.5 block truncate" />
                    <div className="mt-2">
                        {connected ? (
                            <span className="block truncate text-[12.5px]" style={{ color: g.soft }}>
                                {connection.summary}
                            </span>
                        ) : (
                            <StateWords item={item} size="sm" />
                        )}
                    </div>
                </div>
            </div>
            <span className="absolute right-1.5 top-2 opacity-0 transition-opacity duration-150 focus-within:opacity-100 group-hover:opacity-100 has-[[aria-expanded=true]]:opacity-100">
                <ConnectionMenu item={item} home={home} />
            </span>
            {waiting ? (
                <div className="relative pb-3.5 pl-[52px] pr-3">
                    <Trouble item={item} home={home} />
                </div>
            ) : null}
        </li>
    );
}

/** The add form, dropped under its button: a popover, so the lanes stay in sight behind it. */
function AddPopover({ anchor, home, onClose }: { anchor: DOMRect; home: Home; onClose: () => void }) {
    const ref = useDismiss<HTMLDivElement>(true, onClose);
    const reduced = useReducedMotion();
    const width = 480;
    return createPortal(
        <motion.div
            ref={ref}
            role="dialog"
            aria-label="Add a connection"
            initial={reduced ? false : { opacity: 0, y: -6 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.16, ease }}
            className="fixed z-[140] max-h-[78vh] overflow-y-auto rounded-[14px] p-4"
            style={{ ...dataVars, top: anchor.bottom + 8, left: Math.max(8, anchor.right - width), width, background: g.menu, boxShadow: floatShadow, color: g.text }}
        >
            <WithCodeFace>
                <p className="mb-3 text-[13.5px] font-semibold">Add a connection</p>
                <AddressField home={home} autoFocus={!home.draft.text} />
                <div className="mt-4">
                    <Recognition home={home} />
                </div>
                <div className="mt-5">
                    <AddActions home={home} note={false} />
                </div>
                <p className="mt-3 text-[12px] leading-[18px]" style={{ color: g.mute }}>
                    Kept in the Keychain of {home.machine}, not in a file.
                </p>
            </WithCodeFace>
        </motion.div>,
        document.body,
    );
}
