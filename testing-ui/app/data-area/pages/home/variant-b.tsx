"use client";

// Needs you first: the page is sorted by what the owner must do. A paste bar that is always there adds a connection;
// the connections that wait (not running, a password, an error) come next as cards with their action; everything
// that works sits below as quiet tiles. A card leaves for the tiles as soon as its connection answers.

import { Source, TagMark, g, tagName } from "../../kit";
import { makerOf } from "./logic";
import { needsYou, type Home, type Item } from "./model";
import { AddActions, AddressField, ConnectionMenu, Failure, Hint, KindIcon, Lede, PasswordAsk, PasswordButton, Recognition, StartButton, StartCommand, StartLog, StateWords, Unfold, useBringIntoView } from "./parts";

const order = { failed: 0, "needs-password": 1, "not-running": 2, connected: 3 };

function waitingWords(items: Item[]): string {
    const count = (kind: Item["found"]["kind"]) => items.filter((item) => item.found.kind === kind).length;
    const parts = [
        count("not-running") ? `${count("not-running")} not running` : "",
        count("needs-password") ? `${count("needs-password")} ${count("needs-password") === 1 ? "needs" : "need"} a password` : "",
        count("failed") ? `${count("failed")} could not connect` : "",
    ].filter(Boolean);
    return parts.length > 1 ? `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}` : parts.join("");
}

export function VariantB({ home }: { home: Home }) {
    useBringIntoView(home.focus);
    const waiting = home.items.filter(needsYou).sort((a, b) => order[a.found.kind] - order[b.found.kind]);
    const working = home.items.filter((item) => !needsYou(item));
    const open = home.adding || home.draft.text.length > 0;
    return (
        <div data-variant="b" className="h-full overflow-y-auto [scrollbar-width:thin]">
            <div className="mx-auto w-full max-w-[1160px] px-8 pb-24 pt-7">
                <div className="rounded-[16px] transition-colors duration-150" style={{ background: open ? "rgba(255,255,255,0.03)" : undefined }}>
                    <AddressField home={home} size="lg" autoFocus={home.adding && !home.draft.text} placeholder="Paste an address to add a connection" />
                    <Unfold open={open}>
                        <div className="px-4 pb-4 pt-5">
                            <Recognition home={home} layout="wide" />
                            <div className="mt-5">
                                <AddActions home={home} />
                            </div>
                        </div>
                    </Unfold>
                </div>

                {waiting.length ? (
                    <section className="mt-10" aria-label="Needs you">
                        <SectionTitle title="Needs you" count={waiting.length} aside={waitingWords(waiting)} />
                        <ul className="mt-3 grid items-start gap-3 [grid-template-columns:repeat(auto-fill,minmax(300px,1fr))]">
                            {waiting.map((item) => (
                                <Card key={item.connection.id} item={item} home={home} />
                            ))}
                        </ul>
                    </section>
                ) : null}

                <section className="mt-10" aria-label="Connected">
                    <SectionTitle title="Connected" count={working.length} aside={<Lede home={home} />} />
                    <ul className="mt-3 grid gap-2 [grid-template-columns:repeat(auto-fill,minmax(236px,1fr))]">
                        {working.map((item) => (
                            <Tile key={item.connection.id} item={item} home={home} />
                        ))}
                    </ul>
                </section>
            </div>
        </div>
    );
}

function SectionTitle({ title, count, aside }: { title: string; count: number; aside: React.ReactNode }) {
    return (
        <div className="flex flex-wrap items-baseline gap-x-3 gap-y-1 px-1">
            <h2 className="text-[14px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                {title}
                <span className="ml-2 font-normal tabular-nums" style={{ color: g.faint }}>
                    {count}
                </span>
            </h2>
            <div className="text-[12.5px]" style={{ color: g.mute }}>
                {aside}
            </div>
        </div>
    );
}

/**
 * A connection that waits: who it is, its state in words with the one action that moves it, then what that action
 * does. A failure takes the whole width: its error is the longest thing to read.
 */
function Card({ item, home }: { item: Item; home: Home }) {
    const { connection, live } = item;
    const maker = makerOf(connection);
    return (
        <li data-connection={connection.id} className={`rounded-[14px] p-4 ${item.found.kind === "failed" ? "col-span-full" : ""}`} style={{ background: "rgba(255,255,255,0.04)", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.03)" }}>
            <div className="flex items-start gap-3">
                <KindIcon kind={connection.kind} size={34} />
                <div className="min-w-0 flex-1">
                    <p className="flex min-w-0 items-baseline gap-2">
                        <span className="truncate text-[14px] font-medium" style={{ color: g.text }}>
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
                <span className="pt-0.5">
                    <TagMark tag={connection.tag} />
                </span>
            </div>
            <div className="mt-4 flex min-h-8 items-center gap-2">
                <StateWords item={item} />
                <span className="flex-1" />
                {live.kind === "not-running" ? <StartButton item={item} home={home} /> : null}
                {live.kind === "needs-password" && !live.asking ? <PasswordButton item={item} home={home} /> : null}
                <ConnectionMenu item={item} home={home} className="-mr-1.5" />
            </div>
            <div className="mt-2">
                {live.kind === "not-running" ? <StartCommand item={item} className="block" /> : null}
                {live.kind === "starting" ? <StartLog item={item} /> : null}
                {item.found.kind === "needs-password" ? (
                    live.kind === "needs-password" && !live.asking ? (
                        <p className="text-[12.5px] leading-[19px]" style={{ color: g.mute }}>
                            The address in <Hint text={connection.source.file} /> has no password for {item.found.user}.
                        </p>
                    ) : (
                        <PasswordAsk item={item} home={home} />
                    )
                ) : null}
                {item.found.kind === "failed" ? <Failure item={item} home={home} /> : null}
            </div>
        </li>
    );
}

/** A connection that works: one click opens it. What it holds shows; the server version waits for the hover. */
function Tile({ item, home }: { item: Item; home: Home }) {
    const { connection } = item;
    const connected = item.live.kind === "connected";
    return (
        <li data-connection={connection.id} className="group relative rounded-[12px]" style={{ background: "rgba(255,255,255,0.028)" }}>
            <button
                type="button"
                disabled={!connected}
                title={connection.server ? `${connection.product}, ${connection.server}` : connection.product}
                aria-label={`Open ${connection.name}, ${connection.product}, ${tagName[connection.tag]}`}
                onClick={() => home.open(item)}
                className="absolute inset-0 rounded-[12px] transition-colors duration-150 enabled:hover:bg-white/[0.035]"
            />
            <div className="pointer-events-none relative px-3.5 pb-3 pt-3.5">
                <div className="flex items-center gap-2.5">
                    <KindIcon kind={connection.kind} size={28} />
                    <span className="min-w-0 flex-1 truncate text-[13px] font-medium" style={{ color: g.text }}>
                        {connection.name}
                    </span>
                    <span className="group-hover:invisible group-has-[[aria-expanded=true]]:invisible">
                        <TagMark tag={connection.tag} size="sm" />
                    </span>
                </div>
                <p className="mt-3 truncate text-[12.5px]" style={{ color: connected ? g.soft : g.mute }}>
                    {connected ? connection.summary : <StateWords item={item} size="sm" />}
                </p>
                <Source connection={connection} className="mt-0.5 block truncate" />
            </div>
            <span className="pointer-events-auto absolute right-2 top-2.5 opacity-0 transition-opacity duration-150 focus-within:opacity-100 group-hover:opacity-100 has-[[aria-expanded=true]]:opacity-100">
                <ConnectionMenu item={item} home={home} />
            </span>
        </li>
    );
}
