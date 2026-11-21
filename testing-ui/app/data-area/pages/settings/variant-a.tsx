"use client";

// A. Settings window: the connections down the side, grouped by kind of store, and the settings of the chosen one as
// rows on the right, a name and what it does on the left, its control on the right. The layout of v11's own Settings.

import { useState } from "react";
import { Field, ProductionFrame, Source, TagMark, g, tagColor, tagName } from "../../kit";
import * as L from "./logic";
import { ConnectionFacts, ConnectionNotice, sectionsOf, useWidth, type Row, type Store } from "./parts";

export function VariantA({ store }: { store: Store; state: string | null }) {
    const [query, setQuery] = useState("");
    const [measure, width] = useWidth();
    const connection = store.selected;
    const prefs = store.prefs(connection.id);
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    const groups = L.grouped
        .map((group) => ({ ...group, items: group.items.filter((item) => words.every((word) => `${item.name} ${item.product} ${group.name} ${item.source.file}`.toLowerCase().includes(word))) }))
        .filter((group) => group.items.length);
    const narrow = width < 980;
    // On a wide window the facts of the connection sit in a rail beside the settings, not under them.
    const rail = width >= 1240;
    return (
        <ProductionFrame on={prefs.tag === "production"} className="rounded-[inherit]">
            <div ref={measure} className="flex h-full min-h-0" data-production={prefs.tag === "production" || undefined}>
                <nav aria-label="Connections" className={`flex shrink-0 flex-col ${narrow ? "w-[212px]" : "w-[248px]"}`} style={{ boxShadow: `inset -1px 0 0 ${g.line}` }}>
                    <div className="p-3 pb-1">
                        <Field value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Find a connection…" aria-label="Find a connection" autoComplete="off" spellCheck={false} />
                    </div>
                    <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-3 [scrollbar-width:thin]">
                        {groups.map((group) => (
                            <section key={group.name}>
                                <h2 className="px-2.5 pb-1 pt-3 text-[12px] font-normal" style={{ color: g.mute }}>
                                    {group.name}
                                </h2>
                                {group.items.map((item) => {
                                    const on = item.id === connection.id;
                                    const tag = store.prefs(item.id).tag;
                                    return (
                                        <button
                                            key={item.id}
                                            type="button"
                                            aria-current={on ? "page" : undefined}
                                            aria-label={`${item.name}, ${tagName[tag]}`}
                                            onClick={() => store.select(item.id)}
                                            className={`flex h-8 w-full items-center gap-2.5 rounded-[8px] px-2.5 text-left text-[13px] transition-colors duration-150 ${on ? "" : "hover:bg-[var(--tint)]"}`}
                                            style={{ background: on ? g.press : undefined, color: g.text }}
                                        >
                                            <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: tagColor[tag] }} />
                                            <span className="min-w-0 flex-1 truncate">{item.name}</span>
                                            {tag === "production" ? (
                                                <span className="shrink-0 text-[12px]" style={{ color: g.red }}>
                                                    Production
                                                </span>
                                            ) : null}
                                        </button>
                                    );
                                })}
                            </section>
                        ))}
                        {groups.length ? null : (
                            <p className="px-2.5 pt-4 text-[12.5px]" style={{ color: g.mute }}>
                                No connection has “{query.trim()}”.
                            </p>
                        )}
                    </div>
                </nav>
                <div className="min-w-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    <div className={`flex items-start gap-12 pb-14 pt-6 ${narrow ? "px-6" : "px-9"}`}>
                        <div className="min-w-0 max-w-[680px] flex-1">
                            <header>
                                <div className="flex items-center gap-3">
                                    <h2 className="truncate text-[15px] font-semibold tracking-[-0.01em]">{connection.name}</h2>
                                    <TagMark tag={prefs.tag} />
                                </div>
                                <p className="mt-1 text-[12.5px]" style={{ color: g.mute }}>
                                    {connection.product}
                                    {connection.server ? `, ${connection.server}` : ""}
                                </p>
                                <Source connection={connection} className="mt-0.5 block" />
                            </header>
                            <ConnectionNotice connection={connection} store={store} className="mt-5" />
                            {sectionsOf(connection, store).map((section, index) => (
                                <section key={section.id} aria-label={section.title} className={index === 0 ? "mt-4" : ""}>
                                    {index === 0 ? null : (
                                        <h3 className="mt-7 pb-1 text-[14px] font-medium" style={{ color: g.text }}>
                                            {section.title}
                                        </h3>
                                    )}
                                    {section.rows.map((row) => (
                                        <SettingRow key={row.id} row={row} stack={width - (narrow ? 212 : 248) < 640} />
                                    ))}
                                </section>
                            ))}
                            {rail ? null : (
                                <>
                                    <h3 className="mb-3 mt-7 text-[14px] font-medium">Connection</h3>
                                    <ConnectionFacts connection={connection} />
                                </>
                            )}
                        </div>
                        {rail ? (
                            <aside aria-label="Connection" className="sticky top-0 w-[300px] shrink-0 pt-[3px]">
                                <h3 className="mb-3 text-[13px] font-medium" style={{ color: g.soft }}>
                                    Connection
                                </h3>
                                <ConnectionFacts connection={connection} labelWidth={72} />
                            </aside>
                        ) : null}
                    </div>
                </div>
            </div>
        </ProductionFrame>
    );
}

function SettingRow({ row, stack }: { row: Row; stack: boolean }) {
    return (
        <div className="py-3">
            <div className={stack ? "" : "flex items-start gap-6"}>
                <div className="min-w-0 flex-1">
                    <p className="text-[13.5px] leading-5" style={{ color: g.text }}>
                        {row.label}
                    </p>
                    <div className="mt-0.5 max-w-[480px] text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                        {row.detail}
                    </div>
                </div>
                {row.control ? <div className={stack ? "mt-2.5" : "flex min-h-8 shrink-0 items-center"}>{row.control}</div> : null}
            </div>
            {row.below}
        </div>
    );
}
