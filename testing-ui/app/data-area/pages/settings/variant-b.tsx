"use client";

// B. One grid: every connection of the project on one dense grid, so the tags, the edits, the read-only users and each
// kind's own setting compare at a glance and change in place. A row opens all of its settings in a side panel.

import { Lock, X } from "lucide-react";
import { useState } from "react";
import { Field, Grid, IconButton, ProductionFrame, Source, TagMark, floatShadow, g, mono, type GridColumn } from "../../kit";
import type { Connection } from "../../data";
import * as L from "./logic";
import { AgentsControl, ConnectionFacts, ConnectionNotice, EditsControl, TagMenu, kindIcon, ownSetting, sectionsOf, useWidth, type Store } from "./parts";

export function VariantB({ store, state }: { store: Store; state: string | null }) {
    const [query, setQuery] = useState("");
    // The panel opens on the connection asked for, and stays shut on a plain visit until a row is chosen.
    const [open, setOpen] = useState(state !== null);
    const [measure, width] = useWidth();
    const connection = store.selected;
    const prefs = store.prefs(connection.id);
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    const rows = L.ordered.filter((item) => words.every((word) => `${item.name} ${item.product} ${L.groupOf(item.kind)} ${store.prefs(item.id).tag}`.toLowerCase().includes(word)));
    const docked = width >= 1180;
    // The room the grid has beside the panel decides which columns it can hold.
    const room = width - (open && docked ? 400 : 0);
    const roomy = room >= 1200;
    const production = L.ordered.filter((item) => store.prefs(item.id).tag === "production").length;

    const columns: GridColumn<Connection>[] = [
        {
            key: "name",
            label: "Connection",
            width: roomy ? 300 : 240,
            render: (item) => {
                const Icon = kindIcon[item.kind];
                return (
                    <span className="flex min-w-0 items-center gap-2">
                        <Icon size={14} strokeWidth={1.6} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                        <span className="truncate">{item.name}</span>
                        <span className="truncate text-[12px]" style={{ color: g.mute }}>
                            {item.product}
                        </span>
                    </span>
                );
            },
        },
        { key: "tag", label: "Tag", width: 136, render: (item) => <Quiet><TagMenu connection={item} store={store} size="sm" className="-ml-2" /></Quiet> },
        {
            key: "edits",
            label: "Edits",
            width: 78,
            render: (item) =>
                L.readOnlyOf(item).always ? (
                    <span className="flex items-center gap-1.5 text-[12px]" style={{ color: g.mute }}>
                        <Lock size={12} strokeWidth={1.6} aria-hidden />
                        Never
                    </span>
                ) : (
                    <Quiet>
                        <EditsControl connection={item} store={store} />
                    </Quiet>
                ),
        },
        {
            key: "read-only",
            label: "Reads as",
            width: roomy ? 256 : 200,
            render: (item) => {
                const readOnly = L.readOnlyOf(item);
                const added = store.prefs(item.id).added;
                if (added) return <span className={`${mono} text-[12px]`}>{L.maskPasted(added)}</span>;
                if (readOnly.found) return <span className={`${mono} text-[12px]`}>{readOnly.found.who}</span>;
                return <span style={{ color: g.mute }}>{readOnly.always ? "Peeks only" : "Reads only, no user"}</span>;
            },
        },
        { key: "agents", label: "Agents", width: 78, render: (item) => <Quiet><AgentsControl connection={item} store={store} /></Quiet> },
        ...(room >= 900 ? [{ key: "own", label: "Its own setting", width: 180, render: (item: Connection) => <span style={{ color: g.soft }}>{ownSetting(item, store.prefs(item.id)) ?? <span style={{ color: g.faint }}>None</span>}</span> }] : []),
        ...(room >= 1080
            ? [
                  {
                      key: "learned",
                      label: "Completion learned",
                      width: 190,
                      render: (item: Connection) => {
                          const learned = L.learnedOf(item);
                          const itemPrefs = store.prefs(item.id);
                          if (!learned) return <span style={{ color: g.faint }}>{item.kind === "postgres" ? "Nothing yet" : "None"}</span>;
                          return <span style={{ color: itemPrefs.learned ? g.soft : g.mute }}>{itemPrefs.learned ? learnedShort(learned, itemPrefs.tag) : "Forgotten"}</span>;
                      },
                  },
              ]
            : []),
    ];

    return (
        <ProductionFrame on={open && prefs.tag === "production"} className="rounded-[inherit]">
            <div ref={measure} className="relative flex h-full min-h-0 flex-col" data-production={(open && prefs.tag === "production") || undefined}>
                <header className="flex h-12 shrink-0 items-center gap-3 pl-5 pr-3" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                    <h2 className="text-[14px] font-semibold tracking-[-0.01em]">Connections of {L.project}</h2>
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        {L.ordered.length} found, {production} Production
                    </span>
                    <Field value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Filter by name, kind or tag…" autoComplete="off" spellCheck={false} aria-label="Filter connections" className="ml-auto w-[240px]" />
                </header>
                <div className="flex min-h-0 flex-1">
                    <Grid
                        className="min-w-0 flex-1"
                        density="dense"
                        columns={columns}
                        rows={rows}
                        rowKey={(item) => item.id}
                        selected={open ? connection.id : null}
                        onSelect={(id) => {
                            store.select(id);
                            setOpen(true);
                        }}
                        footer={
                            rows.length ? (
                                <dl className="flex flex-wrap gap-x-8 gap-y-2 px-4 pb-5 pt-5 text-[12.5px]">
                                    {L.tags.map((tag) => (
                                        <div key={tag} className="flex items-center gap-2">
                                            <dt>
                                                <TagMark tag={tag} size="sm" />
                                            </dt>
                                            <dd style={{ color: g.mute }}>{L.tagRule[tag]}</dd>
                                        </div>
                                    ))}
                                </dl>
                            ) : (
                                <p className="px-4 py-6 text-[13px]" style={{ color: g.mute }}>
                                    No connection has “{query.trim()}”.
                                </p>
                            )
                        }
                    />
                    {open ? (
                        <aside
                            aria-label={`Settings of ${connection.name}`}
                            className={`flex min-h-0 w-[400px] shrink-0 flex-col ${docked ? "" : "absolute inset-y-2 right-2 z-30 rounded-[12px]"}`}
                            style={docked ? { boxShadow: `inset 1px 0 0 ${g.line}` } : { background: g.raised, boxShadow: floatShadow }}
                        >
                            <div className="flex shrink-0 items-start gap-3 px-5 pb-3 pt-4">
                                <div className="min-w-0 flex-1">
                                    <div className="flex items-center gap-2.5">
                                        <h3 className="truncate text-[14px] font-semibold">{connection.name}</h3>
                                        <TagMark tag={prefs.tag} size="sm" />
                                    </div>
                                    <Source connection={connection} className="mt-1 block truncate" />
                                </div>
                                <IconButton label="Close the panel" icon={X} onClick={() => setOpen(false)} />
                            </div>
                            <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-5 pb-8 [scrollbar-width:thin]">
                                <ConnectionNotice connection={connection} store={store} className="mb-3" />
                                {sectionsOf(connection, store).map((section) => (
                                    <section key={section.id} aria-label={section.title} className="pt-2">
                                        <h4 className="pb-1 pt-3 text-[12px]" style={{ color: g.mute }}>
                                            {section.title}
                                        </h4>
                                        {section.rows.map((row) => (
                                            <div key={row.id} className="py-2">
                                                <div className="flex min-h-8 flex-wrap items-center gap-x-3 gap-y-2">
                                                    <span className="min-w-0 flex-1 text-[13px]">{row.label}</span>
                                                    {row.control}
                                                </div>
                                                <div className="mt-0.5 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                                                    {row.detail}
                                                </div>
                                                {row.below}
                                            </div>
                                        ))}
                                    </section>
                                ))}
                                <h4 className="pb-2 pt-5 text-[12px]" style={{ color: g.mute }}>
                                    Connection
                                </h4>
                                <ConnectionFacts connection={connection} labelWidth={72} />
                            </div>
                        </aside>
                    ) : null}
                </div>
            </div>
        </ProductionFrame>
    );
}

/** A control inside a row changes the setting in place, without opening the row's panel. */
function Quiet({ children }: { children: React.ReactNode }) {
    return (
        <span className="contents" onClick={(event) => event.stopPropagation()}>
            {children}
        </span>
    );
}

/** What completion learned, short enough for a cell: "49 names, 12 values". Names only on Production. */
function learnedShort(learned: L.Learned, tag: string): string {
    const names = `${learned.tables + learned.columns} names`;
    return tag === "production" || !learned.values ? names : `${names}, ${learned.values} values`;
}
