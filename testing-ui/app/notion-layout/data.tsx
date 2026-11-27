"use client";

// Data, in the Notion layout: Notion's style, our page. One line says what was found; what needs you is a callout
// card; every connection is a clean row (name, where it runs, its status, what it holds, its file) in groups that fold.
// A row opens in place, under itself, with its facts and the one thing to do. The state and every action are the Data
// home's own (app/data-area/pages/home/model.ts): only the drawing is new.

import { useEffect, useRef, useState } from "react";
import { ArrowUpRight, CircleAlert, FileText, Lock, Play, Plus, Power, RotateCw, Search, X } from "lucide-react";
import { SendToAgent, tagName } from "../data-area/kit";
import type { Tag as Where } from "../data-area/data";
import { failureTag, families, familyOf, rankOfFile, tagRule } from "../data-area/pages/home/logic";
import type { Home, Item } from "../data-area/pages/home/model";
import { AddressField, ConnectionMenu, Hint, KindIcon, Recognition, StartCommand, StartLog } from "../data-area/pages/home/parts";
import { Button, Callout, Caret, Facts, Fold, Page, Segmented, Spinner, Status, Tag, mono, n, stroke, type Tone } from "./notion";

const whereTone: Record<Where, Tone> = { local: "green", remote: "orange", production: "red" };

/** The status of a connection: green when it answers, orange or red when it waits for you, blue while it works. */
function ConnectionStatus({ item }: { item: Item }) {
    const { live } = item;
    if (live.kind === "connected") return <Status tone="green">Connected</Status>;
    if (live.kind === "starting")
        return (
            <Status tone="blue" busy>
                {live.lines >= 5 ? "Connecting" : "Starting"}
            </Status>
        );
    if (live.kind === "connecting")
        return (
            <Status tone="blue" busy>
                {live.from === "retry" ? "Trying again" : "Connecting"}
            </Status>
        );
    if (live.kind === "not-running") return <Status tone="default">Not running</Status>;
    if (live.kind === "needs-password") return <Status tone="orange">Needs a password</Status>;
    return <Status tone="red">Could not connect</Status>;
}

/** The search: a glass that opens into a field. */
export function SearchField({ query, setQuery, label = "Search the connections" }: { query: string; setQuery: (text: string) => void; label?: string }) {
    const [open, setOpen] = useState(query.length > 0);
    const ref = useRef<HTMLInputElement>(null);
    useEffect(() => {
        if (open) ref.current?.focus();
    }, [open]);
    if (!open) {
        return (
            <button type="button" aria-label={label} title="Search" onClick={() => setOpen(true)} className="flex size-8 items-center justify-center rounded-[6px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
                <Search size={16} strokeWidth={stroke} />
            </button>
        );
    }
    return (
        <label className="flex h-8 w-[200px] items-center gap-1.5 rounded-[6px] px-2" style={{ background: n.tint }}>
            <Search size={14} strokeWidth={stroke} style={{ color: n.soft }} aria-hidden />
            <input
                ref={ref}
                value={query}
                onChange={(event) => setQuery(event.target.value)}
                onBlur={() => (query ? undefined : setOpen(false))}
                onKeyDown={(event) => {
                    if (event.key === "Escape") {
                        setQuery("");
                        setOpen(false);
                    }
                }}
                placeholder="Search"
                aria-label={label}
                className="min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--theme-faint)]"
                style={{ color: n.text }}
            />
            {query ? (
                <button type="button" aria-label="Clear the search" onClick={() => setQuery("")} className="rounded-[4px] p-0.5 hover:bg-[var(--theme-press)]" style={{ color: n.soft }}>
                    <X size={13} strokeWidth={2} />
                </button>
            ) : null}
        </label>
    );
}

function PasswordForm({ item, home }: { item: Item; home: Home }) {
    const [value, setValue] = useState("");
    const user = item.found.kind === "needs-password" ? item.found.user : "";
    const busy = item.live.kind === "connecting";
    return (
        <form
            className="mt-3 flex flex-wrap items-center gap-2"
            onSubmit={(event) => {
                event.preventDefault();
                home.connect(item.connection.id, value);
            }}
        >
            <label className="flex h-8 min-w-[200px] flex-1 items-center gap-2 rounded-[6px] px-2.5 shadow-[inset_0_0_0_1px_var(--theme-line)] focus-within:shadow-[inset_0_0_0_1px_color-mix(in_srgb,var(--theme-accent)_70%,transparent),0_0_0_2px_color-mix(in_srgb,var(--theme-accent)_25%,transparent)]" style={{ background: "rgba(0,0,0,0.16)" }}>
                <Lock size={14} strokeWidth={stroke} style={{ color: n.soft }} aria-hidden />
                <input type="password" autoComplete="off" aria-label={`Password of ${user}`} placeholder={`Password of ${user}`} value={value} disabled={busy} onChange={(event) => setValue(event.target.value)} className="min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--theme-faint)]" style={{ color: n.text }} />
            </label>
            <Button tone="primary" type="submit" disabled={!value || busy}>
                {busy ? "Connecting…" : "Connect"}
            </Button>
        </form>
    );
}

/** The one thing to do with a connection, or the way into its data. */
function NextStep({ item, home }: { item: Item; home: Home }) {
    const { live, found } = item;
    if (live.kind === "connected")
        return (
            <Button tone="primary" icon={ArrowUpRight} onClick={() => home.open(item)}>
                Open {item.connection.name}
            </Button>
        );
    if (live.kind === "starting") return <StartLog item={item} />;
    if (live.kind === "connecting" && found.kind !== "failed")
        return (
            <p className="flex items-center gap-2.5 text-[14.5px]" style={{ color: n.text }}>
                <Spinner size={13} label="Connecting" />
                Connecting…
            </p>
        );
    if (found.kind === "not-running")
        return (
            <Callout
                icon={<Power size={18} strokeWidth={stroke} />}
                actions={
                    <Button tone="primary" icon={Play} onClick={() => home.start(item.connection.id)}>
                        Start
                    </Button>
                }
            >
                <p className="font-medium">Not running</p>
                <StartCommand item={item} className="mt-1 block !text-[14px] !leading-[1.55]" />
            </Callout>
        );
    if (found.kind === "needs-password")
        return (
            <Callout tone="orange" icon={<Lock size={18} strokeWidth={stroke} />}>
                <p className="font-medium">Needs a password</p>
                <p className="mt-1" style={{ color: n.soft }}>
                    The address in <Hint text={item.connection.source.file} /> has no password for {found.user}. It is kept in the Keychain of {home.machine}, never in a file.
                </p>
                <PasswordForm item={item} home={home} />
            </Callout>
        );
    if (found.kind === "failed") {
        const busy = live.kind === "connecting";
        const tries = live.kind === "failed" ? live.tries : 1;
        return (
            <Callout
                tone="red"
                icon={<CircleAlert size={18} strokeWidth={stroke} />}
                actions={
                    <>
                        <Button icon={RotateCw} disabled={busy} onClick={() => home.retry(item.connection.id)}>
                            {busy ? "Trying again…" : "Try again"}
                        </Button>
                        <SendToAgent tone="ghost" size="md" tag={failureTag(item.connection)} production={item.connection.tag === "production"} />
                    </>
                }
            >
                <p className="font-medium">Could not connect</p>
                <p className={`mt-2 rounded-[6px] px-3 py-2 ${mono} text-[12.5px] leading-[19px] [overflow-wrap:anywhere]`} style={{ background: "rgba(0,0,0,0.22)", color: n.text }}>
                    {found.error}
                </p>
                <p className="mt-2.5">
                    <Hint text={found.hint} />
                </p>
                {tries > 1 && !busy ? (
                    <p className="mt-1 text-[13.5px]" style={{ color: n.soft }}>
                        Tried again just now: the same answer.
                    </p>
                ) : null}
            </Callout>
        );
    }
    return null;
}

// The rows: one grid, so every column lines up across groups. A narrow tab keeps the name, where and status; what it
// holds and its file join the row when the tab has room for them, and are always in the row once opened.
const grid = "grid grid-cols-[minmax(0,1fr)_96px_164px] @[880px]:grid-cols-[minmax(0,2fr)_96px_164px_minmax(110px,1fr)] @[1080px]:grid-cols-[minmax(0,2fr)_96px_164px_minmax(110px,1fr)_minmax(170px,1.2fr)] items-center gap-x-3";

function ConnectionRow({ item, home, open, toggle }: { item: Item; home: Home; open: boolean; toggle: () => void }) {
    const { connection } = item;
    return (
        <div data-connection={connection.id} style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
            <button type="button" onClick={toggle} aria-expanded={open} data-row={connection.id} className={`${grid} min-h-[44px] w-full rounded-[6px] px-1.5 text-left text-[14px] transition-colors duration-100 ${open ? "bg-[var(--theme-tint)]" : "hover:bg-[var(--theme-tint)]"}`}>
                <span className="flex min-w-0 items-center gap-2.5">
                    <Caret open={open} size={8} />
                    <KindIcon kind={connection.kind} size={24} />
                    <span className="shrink-0 font-medium" style={{ color: n.text }}>
                        {connection.name}
                    </span>
                    <span className="min-w-0 truncate" style={{ color: n.soft }}>
                        {connection.product}
                    </span>
                </span>
                <span>
                    <Tag tone={whereTone[connection.tag]}>{tagName[connection.tag]}</Tag>
                </span>
                <span>
                    <ConnectionStatus item={item} />
                </span>
                <span className="hidden truncate @[880px]:block" style={{ color: connection.summary ? n.soft : n.faint }}>
                    {connection.summary || "Not known yet"}
                </span>
                <span className={`hidden min-w-0 truncate @[1080px]:block ${mono} text-[12.5px]`} style={{ color: n.soft }}>
                    {connection.source.file} <span style={{ color: n.faint }}>{connection.source.key}</span>
                </span>
            </button>
            <Fold open={open}>
                <div className="relative flex flex-col gap-5 pb-5 pl-[38px] pr-10 pt-3 @[880px]:flex-row @[880px]:gap-6 @[880px]:pl-[64px]">
                    <div className="min-w-0 @[880px]:w-[min(400px,44%)] @[880px]:shrink-0">
                        <Facts
                            rows={[
                                ["Kind", connection.product],
                                ["Holds", connection.summary || <span style={{ color: n.faint }}>Not known yet</span>],
                                ["Server", connection.server || <span style={{ color: n.faint }}>Not connected yet</span>],
                                ["Found in", <span key="file" className={`${mono} text-[12.5px]`}>{connection.source.file} <span style={{ color: n.soft }}>{connection.source.key}</span></span>],
                                ["Address", <span key="address" className={`block truncate ${mono} text-[12.5px]`}>{connection.address}</span>],
                                ["Edits", `${connection.edits ? "On" : "Off"}. ${tagRule[connection.tag]}`],
                            ]}
                        />
                    </div>
                    <div className="min-w-0 flex-1">
                        <NextStep item={item} home={home} />
                    </div>
                    <div className="absolute right-0 top-2">
                        <ConnectionMenu item={item} home={home} />
                    </div>
                </div>
            </Fold>
        </div>
    );
}

/** A new connection: a card at the top, with the address field and what it read. */
function NewConnection({ home }: { home: Home }) {
    return (
        <div className="mt-5 rounded-[8px] p-4" style={{ background: n.tint, boxShadow: `inset 0 0 0 1px ${n.line}` }}>
            <p className="text-[14.5px] font-medium" style={{ color: n.text }}>
                New connection
            </p>
            <p className="mt-0.5 text-[13.5px]" style={{ color: n.soft }}>
                Paste its address. It stays in the Keychain of {home.machine}, never in a file.
            </p>
            <div className="mt-3">
                <AddressField home={home} autoFocus />
            </div>
            <div className="mt-3">
                <Recognition home={home} />
            </div>
            <div className="mt-4 flex items-center gap-2">
                <Button tone="primary" disabled={!home.draft.value} onClick={home.draft.submit}>
                    Add connection
                </Button>
                <Button tone="ghost" onClick={() => home.setAdding(false)}>
                    Cancel
                </Button>
            </div>
        </div>
    );
}

type Grouping = "kind" | "file";

export function NotionData({ home }: { home: Home }) {
    const [grouping, setGrouping] = useState<Grouping>("kind");
    const [folded, setFolded] = useState<Set<string>>(new Set());
    const items = home.items.filter(home.shown);
    const files = new Set(home.items.filter((item) => !item.added).map((item) => item.connection.source.file)).size;

    // A state or an action points at a connection (a start, a password, one just added): bring its row into view.
    useEffect(() => {
        if (!home.focus) return;
        const frame = requestAnimationFrame(() => document.querySelector(`[data-connection="${home.focus}"]`)?.scrollIntoView({ block: "nearest", behavior: "smooth" }));
        return () => cancelAnimationFrame(frame);
    }, [home.focus]);

    const toggle = (item: Item) => home.setFocus(home.focus === item.connection.id ? null : item.connection.id);
    const fold = (id: string) =>
        setFolded((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });
    const show = (item: Item) => {
        setFolded((set) => {
            const next = new Set(set);
            next.delete(grouping === "kind" ? familyOf(item.connection.kind) : item.connection.source.file);
            return next;
        });
        home.setFocus(item.connection.id);
    };

    const groups =
        grouping === "file"
            ? [...new Set(items.map((item) => item.connection.source.file))]
                  .sort((a, b) => rankOfFile(a) - rankOfFile(b))
                  .map((file) => ({ id: file, label: file, file: true, rows: items.filter((item) => item.connection.source.file === file) }))
            : families.map((family) => ({ id: family.id, label: family.name, file: false, rows: items.filter((item) => familyOf(item.connection.kind) === family.id) })).filter((group) => group.rows.length > 0);

    return (
        <div className="h-full" data-layout="notion">
            <Page>
                <div className="flex flex-wrap items-center gap-x-4 gap-y-3">
                    <p className="min-w-0 flex-1 text-[15px]" style={{ color: n.soft }}>
                        <span className="font-semibold" style={{ color: n.text }}>
                            {home.items.length} connections
                        </span>
                        , found in {files} files of this workspace on {home.machine}.
                    </p>
                    <Segmented
                        label="Group by"
                        options={[
                            { id: "kind", label: "By kind" },
                            { id: "file", label: "By file" },
                        ]}
                        value={grouping}
                        onChange={setGrouping}
                    />
                    <SearchField query={home.query} setQuery={home.setQuery} />
                    <Button tone="primary" icon={Plus} onClick={() => home.setAdding(!home.adding)} aria-expanded={home.adding}>
                        New connection
                    </Button>
                </div>

                {home.adding ? <NewConnection home={home} /> : null}

                {home.waiting.length ? (
                    <div className="mt-5">
                        <Callout tone="orange" icon={<CircleAlert size={18} strokeWidth={stroke} />}>
                            <span className="font-medium">{home.waiting.length === 1 ? "1 connection needs you" : `${home.waiting.length} connections need you`}:</span>{" "}
                            {home.waiting.map((item, index) => (
                                <span key={item.connection.id}>
                                    {index ? ", " : ""}
                                    <button type="button" onClick={() => show(item)} className="rounded-[3px] underline decoration-[color-mix(in_srgb,var(--theme-text)_30%,transparent)] underline-offset-[3px] hover:bg-[var(--theme-tint)]" style={{ color: n.text }}>
                                        {item.connection.name}
                                    </button>
                                </span>
                            ))}
                            .
                        </Callout>
                    </div>
                ) : null}

                <div className="mt-6">
                    <div>
                        {groups.map((group) => {
                            const open = !folded.has(group.id);
                            return (
                                <section key={group.id} className="mt-4 first:mt-0" aria-label={group.label}>
                                    <button type="button" onClick={() => fold(group.id)} aria-expanded={open} className="flex h-8 items-center gap-1.5 rounded-[6px] pl-1 pr-2 text-[14px] font-medium transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.text }}>
                                        <Caret open={open} />
                                        {group.file ? <FileText size={15} strokeWidth={stroke} style={{ color: n.soft }} aria-hidden /> : null}
                                        <span className={group.file ? `${mono} text-[13px] font-normal` : ""}>{group.label}</span>
                                        <span className="text-[13.5px] font-normal tabular-nums" style={{ color: n.faint }}>
                                            {group.rows.length}
                                        </span>
                                    </button>
                                    <Fold open={open}>
                                        <div className="mt-1" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                                            {group.rows.map((item) => (
                                                <ConnectionRow key={item.connection.id} item={item} home={home} open={home.focus === item.connection.id} toggle={() => toggle(item)} />
                                            ))}
                                        </div>
                                    </Fold>
                                </section>
                            );
                        })}
                        {groups.length ? null : (
                            <p className="mt-4 text-[14.5px]" style={{ color: n.soft }}>
                                No connection matches “{home.query}”.
                            </p>
                        )}
                    </div>
                </div>
            </Page>
        </div>
    );
}
