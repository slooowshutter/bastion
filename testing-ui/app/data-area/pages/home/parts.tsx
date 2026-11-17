"use client";

// What the five variants of the Data home share: the icon of each kind of store, the words of each state, the Start
// with its terminal output, the password ask, the failure with its error, the menu of a connection, and the pieces of
// "Add a connection". Each variant arranges them in its own way.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Archive, Braces, CircleAlert, ClipboardPaste, Database, Ellipsis, Inbox, Layers, Lock, Monitor, Orbit, Play, Power, RotateCw, TextSearch, Warehouse, Waves, X, type LucideIcon } from "lucide-react";
import { Fragment, useEffect, useState } from "react";
import { LookRoot } from "../../../variants/v11-palette";
import type { StoreKind, Tag } from "../../data";
import { Button, Facts, Field, IconButton, MenuButton, MenuItem, MenuLabel, Segmented, SendToAgent, Sheet, Working, ease, g, mono, stroke, tagColor, tagName } from "../../kit";
import { composeLines, failureTag, kindWord, portOf, tagRule } from "./logic";
import type { Home, Item } from "./model";

// Kinds ----------------------------------------------------------------------------------------------------------

const kindIcon: Record<StoreKind, LucideIcon> = {
    postgres: Database,
    redis: Layers,
    s3: Archive,
    bigquery: Warehouse,
    mongodb: Braces,
    dynamodb: Braces,
    firestore: Braces,
    meilisearch: TextSearch,
    elasticsearch: TextSearch,
    qdrant: Orbit,
    sqs: Inbox,
    kafka: Waves,
};

/** The kind of a store as a quiet glyph on a soft tile. The tag, not the kind, carries the color. */
export function KindIcon({ kind, size = 32 }: { kind: StoreKind; size?: number }) {
    const Icon = kindIcon[kind];
    return (
        <span role="img" aria-label={kindWord[kind]} className="flex shrink-0 items-center justify-center" style={{ width: size, height: size, borderRadius: Math.round(size * 0.28), background: "rgba(255,255,255,0.055)", color: g.soft }}>
            <Icon size={Math.round(size * 0.46)} strokeWidth={stroke} aria-hidden />
        </span>
    );
}

/** The machine of the workspace, the same chip as the workspace's (12.2). */
export function MachineChip({ name }: { name: string }) {
    return (
        <span className="inline-flex h-5 items-center gap-1 rounded-[6px] px-1.5 align-[1px] text-[12px] leading-none" style={{ background: "rgba(255,255,255,0.06)", color: g.soft }}>
            <Monitor size={12} strokeWidth={stroke} aria-hidden />
            {name}
        </span>
    );
}

/** A dot of a tag's color, alone, for places where the word sits elsewhere. */
export function TagDot({ tag }: { tag: Tag }) {
    return <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: tagColor[tag], boxShadow: tag === "production" ? "0 0 0 3px rgba(229,133,123,0.16)" : undefined }} />;
}

/** "18 connections, found in 7 files on Home Mac." */
export function Lede({ home, className = "" }: { home: Home; className?: string }) {
    const files = new Set(home.items.filter((item) => !item.added).map((item) => item.connection.source.file)).size;
    return (
        <p className={`text-[12.5px] leading-[20px] ${className}`} style={{ color: g.mute }}>
            Found in {files} files of this workspace on <MachineChip name={home.machine} />
        </p>
    );
}

// States -------------------------------------------------------------------------------------------------------------

/** The words of a state that needs the owner, with its glyph. Connected says nothing here: its facts speak. */
export function StateWords({ item, size = "md" }: { item: Item; size?: "sm" | "md" }) {
    const { live } = item;
    const text = size === "sm" ? "text-[12.5px]" : "text-[13px]";
    const glyph = size === "sm" ? 13 : 14;
    if (live.kind === "connected") return null;
    if (live.kind === "starting" || live.kind === "connecting")
        return (
            <span className={`inline-flex items-center gap-2 ${text}`} style={{ color: g.text }}>
                <span className="flex w-[14px] justify-center">
                    <Working label={live.kind === "starting" ? "Starting" : "Connecting"} />
                </span>
                {live.kind === "starting" ? (live.lines >= 5 ? "Connecting…" : "Starting…") : live.from === "retry" ? "Trying again…" : "Connecting…"}
            </span>
        );
    const [Icon, words, color] =
        live.kind === "not-running" ? ([Power, "Not running", g.soft] as const) : live.kind === "needs-password" ? ([Lock, "Needs a password", g.soft] as const) : ([CircleAlert, "Could not connect", g.red] as const);
    return (
        <span className={`inline-flex items-center gap-2 ${text}`} style={{ color: g.text }}>
            <Icon size={glyph} strokeWidth={stroke} className="w-[14px] shrink-0" style={{ color }} aria-hidden />
            {words}
        </span>
    );
}

/** What a connected store holds and what it is: "9 tables, 2 views" over "PostgreSQL 17.4". */
export function Holds({ item, className = "" }: { item: Item; className?: string }) {
    return (
        <span className={`flex min-w-0 flex-col ${className}`}>
            <span className="truncate text-[12.5px] leading-[18px]" style={{ color: g.soft }}>
                {item.connection.summary}
            </span>
            <span className="truncate text-[12px] leading-[18px]" style={{ color: g.mute }}>
                {item.connection.server}
            </span>
        </span>
    );
}

/** Words of a hint, with the bits that are code (a key, a file, `sslmode=require`) in the code face. */
export function Hint({ text }: { text: string }) {
    return (
        <>
            {text.split(/(\s+)/).map((token, index) => {
                const [, core, tail] = token.match(/^(.*?)([.,:;]?)$/) ?? ["", token, ""];
                if (!/=|^\.env|\.ya?ml$|\.json$/.test(core)) return <Fragment key={index}>{token}</Fragment>;
                return (
                    <Fragment key={index}>
                        <code className={`${mono} text-[0.93em]`} style={{ color: g.text }}>
                            {core}
                        </code>
                        {tail}
                    </Fragment>
                );
            })}
        </>
    );
}

/** Opens and closes a block in place: the output of a start, the password ask, a parsed address. */
export function Unfold({ open, children }: { open: boolean; children: React.ReactNode }) {
    const reduced = useReducedMotion();
    return (
        <AnimatePresence initial={false}>
            {open ? (
                <motion.div
                    initial={reduced ? false : { height: 0, opacity: 0 }}
                    animate={{ height: "auto", opacity: 1 }}
                    exit={reduced ? { opacity: 0 } : { height: 0, opacity: 0 }}
                    transition={{ duration: 0.18, ease }}
                    className="overflow-hidden"
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

// Not running: Start (12.11, question 5) -------------------------------------------------------------------------------

const commandOf = (item: Item) => (item.found.kind === "not-running" ? item.found.command : "");
const serviceOf = (item: Item) => (item.found.kind === "not-running" ? item.found.service : "");

export function StartButton({ item, home, tone = "quiet" }: { item: Item; home: Home; tone?: "quiet" | "primary" }) {
    return (
        <Button tone={tone} size="sm" icon={Play} onClick={() => home.start(item.connection.id)} aria-label={`Start ${item.connection.name}`}>
            Start
        </Button>
    );
}

/** The command the Start button runs, said before it runs. */
export function StartCommand({ item, className = "" }: { item: Item; className?: string }) {
    return (
        <span className={`min-w-0 text-[12.5px] leading-[19px] ${className}`} style={{ color: g.mute }}>
            Runs{" "}
            <code className={`${mono} text-[12px]`} style={{ color: g.soft }}>
                {commandOf(item)}
            </code>{" "}
            in a terminal of this workspace.
        </span>
    );
}

/** The terminal output while the service starts, then the connect that follows. */
export function StartLog({ item }: { item: Item }) {
    const lines = item.live.kind === "starting" ? item.live.lines : 0;
    const output = composeLines(serviceOf(item));
    return (
        <div className={`${mono} rounded-[10px] px-3.5 py-2.5 text-[12px] leading-[20px]`} style={{ background: "rgba(10,10,9,0.32)", color: g.soft }} aria-live="polite">
            <div style={{ color: g.text }}>
                <span className="select-none" style={{ color: g.mute }}>
                    ${" "}
                </span>
                {commandOf(item)}
            </div>
            {output.slice(0, Math.min(lines, output.length)).map((line) => (
                <div key={line} className="truncate">
                    {line}
                </div>
            ))}
            {lines >= 5 ? (
                <div className="font-system text-[12.5px]" style={{ color: g.mute }}>
                    Started. Connecting to localhost:{portOf(item.connection.address)}…
                </div>
            ) : lines < output.length ? (
                <div className="h-5">
                    <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: g.soft }} />
                </div>
            ) : null}
        </div>
    );
}

// Needs a password ---------------------------------------------------------------------------------------------------

export function PasswordButton({ item, home }: { item: Item; home: Home }) {
    return (
        <Button size="sm" icon={Lock} onClick={() => home.ask(item.connection.id, true)}>
            Enter password
        </Button>
    );
}

/** The ask: a password field, Connect, and where it is kept. Escape closes it. */
export function PasswordAsk({ item, home, note = true }: { item: Item; home: Home; note?: boolean }) {
    const [value, setValue] = useState("");
    const user = item.found.kind === "needs-password" ? item.found.user : "";
    const busy = item.live.kind === "connecting";
    return (
        <form
            onSubmit={(event) => {
                event.preventDefault();
                home.connect(item.connection.id, value);
            }}
        >
            <div className="flex flex-wrap items-center gap-2">
                <Field
                    icon={Lock}
                    type="password"
                    autoFocus
                    autoComplete="off"
                    aria-label={`Password of ${user}`}
                    placeholder={`Password of ${user}`}
                    value={value}
                    disabled={busy}
                    onChange={(event) => setValue(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Escape") home.ask(item.connection.id, false);
                    }}
                    className="min-w-[150px] flex-1"
                />
                <Button type="submit" tone="primary" size="md" disabled={!value || busy}>
                    {busy ? "Connecting…" : "Connect"}
                </Button>
                {busy ? null : (
                    <Button tone="ghost" size="md" onClick={() => home.ask(item.connection.id, false)}>
                        Cancel
                    </Button>
                )}
            </div>
            {note ? (
                <p className="mt-2 text-[12.5px] leading-[19px]" style={{ color: g.mute }}>
                    The address in <Hint text={item.connection.source.file} /> has no password. It is kept in the Keychain of {home.machine}, never in a file.
                </p>
            ) : null}
        </form>
    );
}

// Failed ---------------------------------------------------------------------------------------------------------

/** The server's own words, then what to do, in plain words. Try again, or let the agent fix the file. */
export function Failure({ item, home, actions = true }: { item: Item; home: Home; actions?: boolean }) {
    if (item.found.kind !== "failed") return null;
    const busy = item.live.kind === "connecting";
    const tries = item.live.kind === "failed" ? item.live.tries : 1;
    return (
        <div>
            <p className={`${mono} rounded-[10px] px-3.5 py-2.5 text-[12px] leading-[19px] [overflow-wrap:anywhere]`} style={{ background: "rgba(10,10,9,0.32)", color: g.soft }}>
                {item.found.error}
            </p>
            <p className="mt-2.5 text-[13px] leading-[20px]" style={{ color: g.text }}>
                <Hint text={item.found.hint} />
            </p>
            {tries > 1 && !busy ? (
                <p className="mt-1 text-[12.5px]" style={{ color: g.mute }}>
                    Tried again just now: the same answer.
                </p>
            ) : null}
            {actions ? (
                <div className="mt-3 flex flex-wrap items-center gap-2">
                    <Button size="sm" icon={RotateCw} disabled={busy} onClick={() => home.retry(item.connection.id)}>
                        {busy ? "Trying again…" : "Try again"}
                    </Button>
                    <SendToAgent tone="ghost" tag={failureTag(item.connection)} production={item.connection.tag === "production"} />
                </div>
            ) : null}
        </div>
    );
}

/** What a connection that needs the owner shows under its name, whatever its state. */
export function Trouble({ item, home, start = true }: { item: Item; home: Home; start?: boolean }) {
    const { live } = item;
    if (live.kind === "not-running")
        return start ? (
            <div className="flex items-center gap-3">
                <StartCommand item={item} className="flex-1" />
                <StartButton item={item} home={home} />
            </div>
        ) : (
            <StartCommand item={item} />
        );
    if (live.kind === "starting") return <StartLog item={item} />;
    if (item.found.kind === "needs-password")
        return live.kind === "needs-password" && !live.asking ? (
            <div className="flex items-center gap-3">
                <span className="min-w-0 flex-1 text-[12.5px] leading-[19px]" style={{ color: g.mute }}>
                    The address in <Hint text={item.connection.source.file} /> has no password for {item.found.user}.
                </span>
                <PasswordButton item={item} home={home} />
            </div>
        ) : (
            <PasswordAsk item={item} home={home} />
        );
    if (item.found.kind === "failed") return <Failure item={item} home={home} />;
    return null;
}

// The menu of a connection ------------------------------------------------------------------------------------------

export function ConnectionMenu({ item, home, className = "" }: { item: Item; home: Home; className?: string }) {
    const [forgetting, setForgetting] = useState(false);
    return (
        <>
            <MenuButton
                label={`More for ${item.connection.name}`}
                align="right"
                width={236}
                className={`relative z-10 size-7 justify-center text-[var(--mute)] hover:text-[var(--text)] aria-expanded:text-[var(--text)] ${className}`}
                menu={(close) => (
                    <>
                        {item.live.kind === "connected" ? (
                            <MenuItem
                                onClick={() => {
                                    close();
                                    home.open(item);
                                }}
                            >
                                Open
                            </MenuItem>
                        ) : null}
                        <MenuLabel>Tag, for this project</MenuLabel>
                        {(["local", "remote", "production"] as Tag[]).map((tag) => (
                            <MenuItem
                                key={tag}
                                selected={item.connection.tag === tag}
                                onClick={() => {
                                    close();
                                    if (tag !== item.connection.tag) home.setTag(item.connection.id, tag);
                                }}
                            >
                                <span className="flex items-center gap-2">
                                    <TagDot tag={tag} />
                                    {tagName[tag]}
                                </span>
                            </MenuItem>
                        ))}
                        <div className="mx-2.5 my-1.5 h-px" style={{ background: g.line }} />
                        <MenuItem
                            onClick={() => {
                                close();
                                home.settings();
                            }}
                        >
                            Connection settings
                        </MenuItem>
                        {item.added ? (
                            <MenuItem
                                danger
                                onClick={() => {
                                    close();
                                    setForgetting(true);
                                }}
                            >
                                Forget this connection
                            </MenuItem>
                        ) : null}
                    </>
                )}
            >
                <Ellipsis size={15} strokeWidth={stroke} aria-hidden />
            </MenuButton>
            {forgetting ? (
                <Sheet
                    title={`Forget ${item.connection.name}?`}
                    detail={`Its address leaves the Keychain of ${home.machine}. To open it again, paste the address again.`}
                    onClose={() => setForgetting(false)}
                    width={440}
                    danger
                    actions={
                        <>
                            <Button tone="ghost" onClick={() => setForgetting(false)}>
                                Cancel
                            </Button>
                            <Button
                                tone="danger"
                                onClick={() => {
                                    setForgetting(false);
                                    home.forget(item.connection.id);
                                }}
                            >
                                Forget
                            </Button>
                        </>
                    }
                />
            ) : null}
        </>
    );
}

/** The tag of a connection as a choice of three, for a panel or the add form. */
export function TagChoice({ value, onChange, size = "sm" }: { value: Tag; onChange: (tag: Tag) => void; size?: "sm" | "md" }) {
    return (
        <Segmented
            label="Tag"
            size={size}
            value={value}
            onChange={onChange}
            options={(["local", "remote", "production"] as Tag[]).map((tag) => ({
                id: tag,
                label: (
                    <span className="flex items-center gap-1.5">
                        <TagDot tag={tag} />
                        {tagName[tag]}
                    </span>
                ),
            }))}
        />
    );
}

// Add a connection (12.1) ---------------------------------------------------------------------------------------------

/**
 * The address field. Once an address is recognised, its password is masked on screen (12.9) unless the owner is typing in it.
 */
export function AddressField({
    home,
    autoFocus = false,
    size = "md",
    placeholder = "Paste an address, like postgresql://user:password@host:5432/db",
    bare = false,
    className = "",
}: {
    home: Home;
    autoFocus?: boolean;
    size?: "md" | "lg";
    placeholder?: string;
    bare?: boolean;
    className?: string;
}) {
    const [focused, setFocused] = useState(false);
    const [typing, setTyping] = useState(false);
    const { text, setText, value } = home.draft;
    const masked = value?.masked ?? null;
    const cover = masked !== null && masked !== text.trim() && !(focused && typing);
    const height = size === "lg" ? "h-11 rounded-[12px] px-3.5" : "h-9 rounded-[10px] px-3";
    return (
        <label
            className={`flex items-center gap-2.5 shadow-[0_0_0_1px_rgba(255,255,255,0)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.2)] ${height} ${className}`}
            style={{ background: bare ? undefined : "rgba(255,255,255,0.055)" }}
        >
            <ClipboardPaste size={size === "lg" ? 16 : 14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
            <span className="relative flex min-w-0 flex-1 items-center self-stretch">
                <input
                    value={text}
                    autoFocus={autoFocus}
                    spellCheck={false}
                    autoComplete="off"
                    aria-label="Address of the connection"
                    placeholder={placeholder}
                    onFocus={() => setFocused(true)}
                    onBlur={() => {
                        setFocused(false);
                        setTyping(false);
                    }}
                    onChange={(event) => {
                        setTyping((event.nativeEvent as InputEvent).inputType !== "insertFromPaste");
                        setText(event.target.value);
                    }}
                    onKeyDown={(event) => {
                        if (event.key === "Enter" && value) home.draft.submit();
                        if (event.key === "Escape") home.setAdding(false);
                    }}
                    className={`${mono} h-full w-full min-w-0 bg-transparent outline-none placeholder:font-system placeholder:text-[var(--mute)] ${size === "lg" ? "text-[13px] placeholder:text-[13.5px]" : "text-[12.5px] placeholder:text-[13px]"}`}
                    style={{ color: cover ? "transparent" : g.text, caretColor: g.text }}
                />
                {cover ? (
                    <span aria-hidden className={`${mono} pointer-events-none absolute inset-0 flex items-center overflow-hidden whitespace-nowrap ${size === "lg" ? "text-[13px]" : "text-[12.5px]"}`}
                        style={{ color: g.text, maskImage: "linear-gradient(to right, #000 calc(100% - 24px), transparent)", WebkitMaskImage: "linear-gradient(to right, #000 calc(100% - 24px), transparent)" }}
                    >
                        {masked}
                    </span>
                ) : null}
            </span>
            {text ? <IconButton label="Clear the address" icon={X} size={24} onClick={() => home.draft.setText("")} /> : null}
        </label>
    );
}

/** What the field holds: nothing yet, an address taken apart, or why it is not one. */
export function Recognition({ home, layout = "stack" }: { home: Home; layout?: "stack" | "wide" }) {
    const { result, value } = home.draft;
    if (!result)
        return (
            <p className="text-[12.5px] leading-[19px]" style={{ color: g.mute }}>
                Postgres, Redis, MongoDB and Kafka addresses, or the https address of a bucket, a search server, Qdrant or SQS. It is read here and sent nowhere until you add it.
            </p>
        );
    if (!result.ok || !value)
        return (
            <p className="flex items-start gap-2 text-[13px] leading-[20px]" style={{ color: g.text }} role="status">
                <CircleAlert size={14} strokeWidth={stroke} className="mt-[3px] shrink-0" style={{ color: g.apricot }} aria-hidden />
                <span>{result.ok ? "" : result.reason}</span>
            </p>
        );
    const rows: [React.ReactNode, React.ReactNode][] = [];
    if (value.database)
        rows.push([
            "Database",
            <code key="db" className={`${mono} text-[12.5px]`}>
                {value.database}
            </code>,
        ]);
    if (value.user)
        rows.push([
            "User",
            <code key="user" className={`${mono} text-[12.5px]`}>
                {value.user}
            </code>,
        ]);
    rows.push(["Password", value.secret ? "Goes to the Keychain" : "None in the address"]);
    rows.push(["TLS", value.tls ? "On" : "Off"]);
    return (
        <div role="status" aria-label={`Recognised: ${value.product}`}>
            <div className="flex items-center gap-3">
                <KindIcon kind={value.kind} size={32} />
                <div className="min-w-0">
                    <p className="text-[13.5px] font-medium" style={{ color: g.text }}>
                        {value.product}
                    </p>
                    <p className={`${mono} truncate text-[12px]`} style={{ color: g.mute }}>
                        {value.host}:{value.port}
                    </p>
                </div>
            </div>
            <div className={layout === "wide" ? "mt-3.5 grid grid-cols-[minmax(0,1fr)_minmax(0,1fr)] gap-x-8 gap-y-4" : "mt-3.5 space-y-4"}>
                <Facts rows={rows} labelWidth={76} />
                <div className="space-y-3">
                    <label className="block">
                        <span className="mb-1.5 block text-[12.5px]" style={{ color: g.mute }}>
                            Name
                        </span>
                        <Field icon={null} value={home.draft.name} onChange={(event) => home.draft.setName(event.target.value)} aria-label="Name of the connection" autoComplete="off" spellCheck={false} />
                    </label>
                    <div>
                        <span className="mb-1.5 block text-[12.5px]" style={{ color: g.mute }}>
                            Tag
                        </span>
                        <TagChoice value={home.draft.tag} onChange={home.draft.setTag} />
                        <p className="mt-2 text-pretty text-[12.5px] leading-[19px]" style={{ color: g.mute }}>
                            {home.draft.tag === value.tag ? `${value.why} ` : ""}
                            {tagRule[home.draft.tag]}
                        </p>
                    </div>
                </div>
            </div>
        </div>
    );
}

/** Cancel and Add, and where the address goes. */
export function AddActions({ home, note = true }: { home: Home; note?: boolean }) {
    return (
        <div className="flex w-full items-center gap-3">
            {note ? (
                <span className="min-w-0 flex-1 text-[12.5px] leading-[18px]" style={{ color: g.mute }}>
                    Kept in the Keychain of {home.machine}, not in a file.
                </span>
            ) : (
                <span className="flex-1" />
            )}
            <Button tone="ghost" onClick={() => home.setAdding(false)}>
                Cancel
            </Button>
            <Button tone="primary" disabled={!home.draft.value} onClick={home.draft.submit}>
                Add connection
            </Button>
        </div>
    );
}

/**
 * A sheet or a popover is drawn in a portal, outside the root of the window, where the editor's code face is set:
 * this puts the face back for what it holds.
 */
export function WithCodeFace({ children }: { children: React.ReactNode }) {
    return <LookRoot>{children}</LookRoot>;
}

// Bringing a connection into view ----------------------------------------------------------------------------------

/** Scrolls the connection a state or an action points at into view, once. */
export function useBringIntoView(id: string | null) {
    useEffect(() => {
        if (!id) return;
        const frame = requestAnimationFrame(() => document.querySelector(`[data-connection="${id}"]`)?.scrollIntoView({ block: "nearest" }));
        return () => cancelAnimationFrame(frame);
    }, [id]);
}
