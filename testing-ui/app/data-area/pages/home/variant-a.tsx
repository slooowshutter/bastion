"use client";

// Shelves: one calm column, the connections shelved by kind in the order of the spec. A connection that needs the
// owner opens in its own row: the Start with its output, the password ask, the error with what to do.
// "Add a connection" is a sheet over the page.

import { Plus } from "lucide-react";
import { Button, Field, Sheet, Source, TagMark, g, tagName } from "../../kit";
import { byFileOrder, families, makerOf } from "./logic";
import { needsYou, type Home, type Item } from "./model";
import { AddActions, AddressField, ConnectionMenu, Holds, KindIcon, Lede, Recognition, StateWords, Trouble, WithCodeFace, useBringIntoView } from "./parts";

export function VariantA({ home }: { home: Home }) {
    useBringIntoView(home.focus);
    const shelves = families
        .map((family) => ({ ...family, items: home.items.filter((item) => family.kinds.includes(item.connection.kind) && home.shown(item)).sort((a, b) => byFileOrder(a.connection, b.connection)) }))
        .filter((family) => family.items.length);
    return (
        <div data-variant="a" className="h-full overflow-y-auto [scrollbar-width:thin]">
            <div className="mx-auto w-full max-w-[940px] px-8 pb-24 pt-8">
                <header className="flex flex-wrap items-center gap-x-4 gap-y-3">
                    <div className="min-w-0 flex-1">
                        <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                            {home.items.length} connections
                        </h2>
                        <Lede home={home} className="mt-1" />
                    </div>
                    <Field placeholder="Filter" aria-label="Filter connections" autoComplete="off" spellCheck={false} value={home.query} onChange={(event) => home.setQuery(event.target.value)} className="w-[188px]" />
                    <Button icon={Plus} onClick={() => home.setAdding(true)}>
                        Add a connection
                    </Button>
                </header>

                <div className="mt-9 space-y-8">
                    {shelves.map((shelf) => (
                        <section key={shelf.id} aria-label={shelf.name}>
                            <h3 className="flex items-baseline gap-2 px-3 pb-2 text-[13px] font-medium" style={{ color: g.soft }}>
                                {shelf.name}
                                <span className="tabular-nums font-normal" style={{ color: g.faint }}>
                                    {shelf.items.length}
                                </span>
                            </h3>
                            <ul className="space-y-1">
                                {shelf.items.map((item) => (
                                    <Row key={item.connection.id} item={item} home={home} />
                                ))}
                            </ul>
                        </section>
                    ))}
                    {shelves.length ? null : (
                        <p className="px-3 text-[13px]" style={{ color: g.mute }}>
                            No connection matches “{home.query}”.
                        </p>
                    )}
                </div>
            </div>

            {home.adding ? (
                <Sheet title="Add a connection" detail="For a store the engine did not find in the files of this workspace." onClose={() => home.setAdding(false)} width={580} actions={<AddActions home={home} />}>
                    <WithCodeFace>
                        <AddressField home={home} autoFocus={!home.draft.text} />
                        <div className="mt-4 pb-2">
                            <Recognition home={home} layout="wide" />
                        </div>
                    </WithCodeFace>
                </Sheet>
            ) : null}
        </div>
    );
}

function Row({ item, home }: { item: Item; home: Home }) {
    const { connection } = item;
    const connected = item.live.kind === "connected";
    const waiting = needsYou(item);
    const maker = makerOf(connection);
    return (
        <li data-connection={connection.id} className="group relative rounded-[12px]" style={{ background: waiting ? "rgba(255,255,255,0.032)" : undefined }}>
            {connected ? (
                <button
                    type="button"
                    aria-label={`Open ${connection.name}, ${connection.product}, ${tagName[connection.tag]}`}
                    onClick={() => home.open(item)}
                    className="absolute inset-0 rounded-[12px] transition-colors duration-150 hover:bg-[var(--tint)]"
                />
            ) : null}
            <div className="pointer-events-none relative grid grid-cols-[32px_minmax(0,1fr)_100px_minmax(0,184px)_28px] items-center gap-x-4 px-3 py-2.5">
                <KindIcon kind={connection.kind} />
                <div className="min-w-0">
                    <p className="flex min-w-0 items-baseline gap-2">
                        <span className="truncate text-[13.5px] font-medium" style={{ color: g.text }}>
                            {connection.name}
                        </span>
                        {maker ? (
                            <span className="truncate text-[12.5px]" style={{ color: g.mute }}>
                                {maker}
                            </span>
                        ) : null}
                    </p>
                    <Source connection={connection} className="mt-0.5 block truncate" />
                </div>
                <TagMark tag={connection.tag} />
                {connected ? <Holds item={item} /> : <StateWords item={item} />}
                <span className="pointer-events-auto opacity-0 transition-opacity duration-150 focus-within:opacity-100 group-hover:opacity-100 has-[[aria-expanded=true]]:opacity-100">
                    <ConnectionMenu item={item} home={home} />
                </span>
            </div>
            {waiting ? (
                <div className="relative pb-3.5 pl-[60px] pr-4">
                    <Trouble item={item} home={home} />
                </div>
            ) : null}
        </li>
    );
}
