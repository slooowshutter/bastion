"use client";

// What the five variants of Connection settings share: the settings of every connection and their rules, the
// questions asked before a risky change, the controls, the live previews (the tree of Redis keys, the runs against a
// cost cap, the names of the map's groups, what completion learned), and the rows each variant lays out its own way.

import { Braces, ChartScatter, ChevronDown, Database, Folder, HardDrive, Inbox, KeyRound, Lock, Search, Warehouse, Waypoints, type LucideIcon } from "lucide-react";
import { Fragment, useCallback, useEffect, useMemo, useState } from "react";
import { connectionById, connections, connectionSettings, costCapBytes, modelVendor, type Connection, type StoreKind, type Tag } from "../../data";
import { Badge, Button, Facts, MenuButton, MenuItem, MenuLabel, Segmented, Sheet, Source, Switch, TagMark, fmt, g, hues, mono, say, stroke, tagColor, tagName } from "../../kit";
import * as L from "./logic";

// The settings of each connection ---------------------------------------------------------------------------------------

export type Prefs = {
    tag: Tag;
    /** On Production, on only until this screen closes (12.1). */
    edits: boolean;
    agents: boolean;
    /** A read-only credential pasted by the owner, kept in the Keychain of the host. */
    added: string | null;
    timeout: number;
    cap: number;
    splitter: string;
    nameGroups: boolean;
    /** False once "Forget what was learned" ran. */
    learned: boolean;
    linkLife: number;
    /** The password a connection asked for was given. */
    password: boolean;
};

function initialPrefs(connection: Connection): Prefs {
    const given = connectionSettings[connection.id];
    return {
        tag: connection.tag,
        edits: connection.edits,
        agents: connection.tag !== "production",
        added: null,
        timeout: given?.timeout ?? 30,
        cap: given?.costCap ?? costCapBytes,
        splitter: given?.splitter ?? ":",
        nameGroups: given?.nameGroups ?? connection.tag !== "production",
        learned: true,
        linkLife: 3600,
        password: false,
    };
}

export type Store = {
    selected: Connection;
    select: (id: string) => void;
    prefs: (id: string) => Prefs;
    set: (id: string, change: Partial<Prefs>) => void;
    /** Leaving Production asks first; the edits, the agents and the map's names follow the new tag. */
    setTag: (id: string, tag: Tag) => void;
    /** Turning edits on for Production asks first. */
    setEdits: (id: string, on: boolean) => void;
    askForget: (id: string) => void;
    ask: L.Ask | null;
    closeAsk: () => void;
    confirm: () => void;
    /** The connection whose read-only field is open for a paste. */
    adding: string | null;
    setAdding: (id: string | null) => void;
};

export function useSettingsStore(state: string | null): Store {
    const shot = state ? L.shotStates[state] : undefined;
    const [selectedId, setSelectedId] = useState(shot?.id ?? "pg-local");
    const [all, setAll] = useState<Record<string, Prefs>>(() => {
        const start = Object.fromEntries(connections.map((connection) => [connection.id, initialPrefs(connection)]));
        if (shot) {
            const prefs = start[shot.id];
            if (shot.retag) Object.assign(prefs, { tag: shot.retag, ...L.tagDefaults(shot.retag) });
            if (shot.splitter !== undefined) prefs.splitter = shot.splitter;
            if (shot.cap) prefs.cap = shot.cap;
            if (shot.forgotten) prefs.learned = false;
        }
        return start;
    });
    const [ask, setAsk] = useState<L.Ask | null>(shot?.ask ? { kind: shot.ask, id: shot.id, tag: shot.ask === "leave" ? "local" : undefined } : null);
    const [adding, setAdding] = useState<string | null>(shot?.adding ? shot.id : null);

    const set = useCallback((id: string, change: Partial<Prefs>) => setAll((now) => ({ ...now, [id]: { ...now[id], ...change } })), []);
    const prefs = useCallback((id: string) => all[id], [all]);
    const applyTag = useCallback(
        (id: string, tag: Tag) => {
            set(id, { tag, ...L.tagDefaults(tag) });
            say(`${connectionById.get(id)?.name ?? id} is ${tagName[tag]} now`);
        },
        [set],
    );
    const setTag = useCallback(
        (id: string, tag: Tag) => {
            const current = all[id].tag;
            if (current === tag) return;
            if (current === "production") setAsk({ kind: "leave", id, tag });
            else applyTag(id, tag);
        },
        [all, applyTag],
    );
    const setEdits = useCallback(
        (id: string, on: boolean) => {
            if (on && all[id].tag === "production") setAsk({ kind: "edits", id });
            else set(id, { edits: on });
        },
        [all, set],
    );
    const confirm = useCallback(() => {
        if (!ask) return;
        if (ask.kind === "edits") set(ask.id, { edits: true });
        if (ask.kind === "leave" && ask.tag) applyTag(ask.id, ask.tag);
        if (ask.kind === "forget") {
            set(ask.id, { learned: false });
            say("Completion forgot what it learned");
        }
        setAsk(null);
    }, [ask, set, applyTag]);

    return {
        selected: connectionById.get(selectedId) ?? connections[0],
        select: setSelectedId,
        prefs,
        set,
        setTag,
        setEdits,
        askForget: (id: string) => setAsk({ kind: "forget", id }),
        ask,
        closeAsk: () => setAsk(null),
        confirm,
        adding,
        setAdding,
    };
}

// The questions asked first ------------------------------------------------------------------------------------------------

export function Questions({ store }: { store: Store }) {
    const { ask } = store;
    if (!ask) return null;
    const connection = connectionById.get(ask.id);
    if (!connection) return null;
    const name = connection.name;
    if (ask.kind === "edits")
        return (
            <Sheet
                title={`Turn on edits for ${name} on Production?`}
                detail={`${name} is what the people using ${L.project} see. ${L.editsAllow[connection.kind]} Edits turn off again when this screen closes.`}
                onClose={store.closeAsk}
                danger
                width={480}
                actions={
                    <>
                        <Button tone="ghost" onClick={store.closeAsk}>
                            Cancel
                        </Button>
                        <Button tone="danger" onClick={store.confirm}>
                            Turn on edits
                        </Button>
                    </>
                }
            />
        );
    if (ask.kind === "leave") {
        const tag = ask.tag ?? "local";
        return (
            <Sheet
                title={`Treat ${name} as ${tagName[tag]}?`}
                detail={`The engine found it as Production: it comes from ${connection.source.file}. As ${tagName[tag]}, ${tag === "local" ? "edits turn on without asking" : "edits stay off until you turn them on"}, agents can read it, and the red border goes.`}
                onClose={store.closeAsk}
                width={480}
                actions={
                    <>
                        <Button tone="ghost" onClick={store.closeAsk}>
                            Keep Production
                        </Button>
                        <Button tone="primary" onClick={store.confirm}>
                            Treat as {tagName[tag]}
                        </Button>
                    </>
                }
            />
        );
    }
    const learned = L.learnedOf(connection);
    return (
        <Sheet
            title={`Forget what completion learned on ${name}?`}
            detail={
                learned
                    ? `${learnedWords(learned, store.prefs(connection.id).tag)} lose their place at the top of the menu. It goes back to the order of the schema and the project's code. Your console history stays.`
                    : "The menu goes back to the order of the schema and the project's code."
            }
            onClose={store.closeAsk}
            width={480}
            actions={
                <>
                    <Button tone="ghost" onClick={store.closeAsk}>
                        Cancel
                    </Button>
                    <Button tone="danger" onClick={store.confirm}>
                        Forget
                    </Button>
                </>
            }
        />
    );
}

/** "8 tables, 41 columns and 12 values": names only on Production (12.7). */
export function learnedWords(learned: L.Learned, tag: Tag): string {
    const parts = [`${learned.tables} tables`, `${learned.columns} columns`];
    if (tag !== "production" && learned.values) parts.push(`${learned.values} values`);
    return parts.length === 3 ? `${parts[0]}, ${parts[1]} and ${parts[2]}` : `${parts[0]} and ${parts[1]}`;
}

// Small parts ------------------------------------------------------------------------------------------------------------

export const kindIcon: Record<StoreKind, LucideIcon> = {
    postgres: Database,
    redis: KeyRound,
    s3: HardDrive,
    bigquery: Warehouse,
    mongodb: Braces,
    dynamodb: Braces,
    firestore: Braces,
    meilisearch: Search,
    elasticsearch: Search,
    qdrant: ChartScatter,
    sqs: Inbox,
    kafka: Waypoints,
};

/** A rule that cannot be changed, said with a lock, as the Settings window of v11 does. */
export function Always({ children = "Always" }: { children?: React.ReactNode }) {
    return (
        <span className="flex shrink-0 items-center gap-1.5 text-[12.5px]" style={{ color: g.soft }}>
            <Lock size={13} strokeWidth={stroke} aria-hidden />
            {children}
        </span>
    );
}

export function Code({ children }: { children: React.ReactNode }) {
    return <code className={`${mono} rounded-[5px] px-1 py-px text-[0.92em]`} style={{ background: "rgba(255,255,255,0.06)", color: g.text }}>{children}</code>;
}

/** The three tags as one choice: a dot of its color and its word. Production chosen sits on a red tint. */
export function TagChoice({ connection, store, size = "md" }: { connection: Connection; store: Store; size?: "sm" | "md" }) {
    const value = store.prefs(connection.id).tag;
    return (
        <div role="radiogroup" aria-label={`Tag of ${connection.name}`} className={`inline-flex shrink-0 items-center rounded-[9px] p-0.5 ${size === "sm" ? "h-7" : "h-8"}`} style={{ background: "rgba(255,255,255,0.045)" }}>
            {L.tags.map((tag) => {
                const on = tag === value;
                return (
                    <button
                        key={tag}
                        type="button"
                        role="radio"
                        aria-checked={on}
                        onClick={() => store.setTag(connection.id, tag)}
                        className={`flex h-full items-center gap-1.5 rounded-[7px] px-2.5 transition-colors duration-150 ${size === "sm" ? "text-[12px]" : "text-[12.5px]"} ${on ? "shadow-[0_1px_2px_rgba(0,0,0,0.3)]" : "hover:text-[var(--text)]"}`}
                        style={{ background: on ? (tag === "production" ? "rgba(229,133,123,0.2)" : "rgba(255,255,255,0.1)") : undefined, color: on ? (tag === "production" ? "#F1A79F" : g.text) : g.mute }}
                    >
                        <span aria-hidden className="size-[7px] rounded-full" style={{ background: tagColor[tag], opacity: on ? 1 : 0.7 }} />
                        {tagName[tag]}
                    </button>
                );
            })}
        </div>
    );
}

/** The tag as a menu: the tag's mark, and the three tags with their rule when open. */
export function TagMenu({ connection, store, size = "md", className = "" }: { connection: Connection; store: Store; size?: "sm" | "md"; className?: string }) {
    const value = store.prefs(connection.id).tag;
    return (
        <MenuButton
            label={`Tag of ${connection.name}: ${tagName[value]}`}
            width={300}
            className={`${size === "sm" ? "h-6" : "h-7"} pl-2 pr-1.5 ${className}`}
            menu={(close) =>
                L.tags.map((tag) => (
                    <MenuItem
                        key={tag}
                        selected={tag === value}
                        onClick={() => {
                            close();
                            store.setTag(connection.id, tag);
                        }}
                    >
                        <span className="flex items-center gap-2.5">
                            <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: tagColor[tag] }} />
                            <span className="min-w-0">
                                <span className="block">{tagName[tag]}</span>
                                <span className="block truncate text-[12px]" style={{ color: g.mute }}>
                                    {L.tagRule[tag]}
                                </span>
                            </span>
                        </span>
                    </MenuItem>
                ))
            }
        >
            <TagMark tag={value} />
            <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuButton>
    );
}

/** The connections of the project in a menu, grouped by kind, with Production said in red. */
export function ConnectionMenu({ store, children, className = "" }: { store: Store; children: React.ReactNode; className?: string }) {
    const id = store.selected.id;
    return (
        <MenuButton
            label={`Connection: ${store.selected.name}`}
            width={300}
            className={className}
            menu={(close) =>
                L.grouped.map((group) => (
                    <div key={group.name}>
                        <MenuLabel>{group.name}</MenuLabel>
                        {group.items.map((item) => {
                            const tag = store.prefs(item.id).tag;
                            return (
                                <MenuItem
                                    key={item.id}
                                    selected={item.id === id}
                                    hint={tag === "production" ? <span style={{ color: g.red }}>Production</span> : undefined}
                                    onClick={() => {
                                        close();
                                        store.select(item.id);
                                    }}
                                >
                                    <span className="flex items-center gap-2.5">
                                        <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: tagColor[tag] }} />
                                        {item.name}
                                    </span>
                                </MenuItem>
                            );
                        })}
                    </div>
                ))
            }
        >
            {children}
        </MenuButton>
    );
}

export function EditsControl({ connection, store }: { connection: Connection; store: Store }) {
    const prefs = store.prefs(connection.id);
    if (L.readOnlyOf(connection).always) return <Always>Always read only</Always>;
    return <Switch on={prefs.edits} onChange={(on) => store.setEdits(connection.id, on)} label={`Edits on ${connection.name}`} />;
}

export function AgentsControl({ connection, store }: { connection: Connection; store: Store }) {
    const prefs = store.prefs(connection.id);
    return <Switch on={prefs.agents} onChange={(on) => store.set(connection.id, { agents: on })} label={`Agents can read ${connection.name}`} />;
}

// Words that follow the settings, shared so the five variants say the same thing --------------------------------------------

export function tagDetail(connection: Connection, prefs: Prefs): string {
    const changed = prefs.tag !== connection.tag;
    const kept = `Kept for ${L.project} on ${L.hostName}.`;
    return changed ? `You changed it. The engine found it as ${tagName[connection.tag]}: ${L.foundReason(connection).replace(/^./, (c) => c.toLowerCase())} ${kept}` : `Found as ${tagName[connection.tag]}. ${L.foundReason(connection)} ${kept}`;
}

export function editsDetail(connection: Connection, prefs: Prefs): string {
    const readOnly = L.readOnlyOf(connection);
    if (readOnly.always) return `Queues stay read only. ${readOnly.how}`;
    const rule = prefs.tag === "local" ? "Local connections start with edits on." : prefs.tag === "remote" ? "Off until you turn them on for this connection." : prefs.edits ? "On until this screen closes." : "Turning them on asks again each time this screen opens.";
    return `${L.editsAllow[connection.kind]} ${rule}`;
}

export function agentsDetail(prefs: Prefs): string {
    if (prefs.tag === "production" && !prefs.agents) return `Off on Production: what an agent reads goes to ${modelVendor.vendor}.`;
    return prefs.agents ? `The agents of ${L.project} can run read-only queries here. Each one asks you in the chat first.` : "No agent of this project can read it.";
}

export function learnedDetail(connection: Connection, prefs: Prefs): string {
    const learned = L.learnedOf(connection);
    if (!learned) return "Nothing yet. It learns from your first queries, once connected.";
    if (!prefs.learned) return "Nothing since you made it forget. It learns again from your next query.";
    const words = learnedWords(learned, prefs.tag);
    if (prefs.tag === "production") return `${words} since ${learned.since}. On Production it learns names only, never values.`;
    return `${words} since ${learned.since}, from your console, your saved queries and the agents' queries.`;
}

export function capSentence(cap: number): string {
    const above = L.runsAbove(cap);
    const runs = L.recentRuns.length;
    const lead = above === 0 ? `None of your last ${runs} runs passed ${L.capWord(cap)}.` : `${above} of your last ${runs} runs would have asked first.`;
    return `${lead} At the cap, a query costs ${fmt.cost(L.costOf(cap))}.`;
}

export function splitterDetail(): string {
    const tree = L.keyTree(":");
    return `Keys open as folders, split on this character. The engine guessed it from the first ${fmt.int(tree.total)} keys: ${fmt.int(tree.split)} of them have one.`;
}

export function namesDetail(prefs: Prefs): string {
    if (!prefs.nameGroups) return prefs.tag === "production" ? `Off on Production: naming sends notes to ${modelVendor.vendor}. The groups stay numbered.` : "The groups stay numbered, and no note leaves the collection.";
    return `The agent names each group from ten of its notes, so ${L.namingSample} notes go to ${modelVendor.vendor}.`;
}

// Read only: the user or key, found, added or missing ----------------------------------------------------------------------

export function ReadOnlyWho({ connection, store }: { connection: Connection; store: Store }) {
    const readOnly = L.readOnlyOf(connection);
    const prefs = store.prefs(connection.id);
    if (prefs.added)
        return (
            <span>
                <Code>{L.maskPasted(prefs.added)}</Code>, added by you, in the Keychain of {L.hostName}.
            </span>
        );
    if (readOnly.found)
        return (
            <span>
                <Code>{readOnly.found.who}</Code>
                {readOnly.found.role ? `, with the ${readOnly.found.role} role` : null}
                {readOnly.found.source && !readOnly.found.source.endsWith(readOnly.found.who) ? (
                    <>
                        , from <span className={`${mono} text-[0.92em]`}>{readOnly.found.source}</span>
                    </>
                ) : readOnly.found.source ? (
                    <>
                        , from <span className={`${mono} text-[0.92em]`}>{readOnly.found.source.split(" · ")[0]}</span>
                    </>
                ) : null}
                .
            </span>
        );
    return <span>None in the project&apos;s files.</span>;
}

export function ReadOnlyAction({ connection, store }: { connection: Connection; store: Store }) {
    const readOnly = L.readOnlyOf(connection);
    const prefs = store.prefs(connection.id);
    if (readOnly.always || !readOnly.paste) return null;
    if (store.adding === connection.id) return null;
    if (prefs.added)
        return (
            <Button size="sm" tone="quiet" onClick={() => store.set(connection.id, { added: null })}>
                Remove
            </Button>
        );
    return (
        <Button size="sm" tone="quiet" onClick={() => store.setAdding(connection.id)}>
            {readOnly.found ? "Replace" : "Add"}
        </Button>
    );
}

/** The field to paste a read-only credential into. It is kept in the Keychain of the host, never in a file (12.1). */
export function PasteReadOnly({ connection, store }: { connection: Connection; store: Store }) {
    const readOnly = L.readOnlyOf(connection);
    const [text, setText] = useState("");
    if (store.adding !== connection.id || !readOnly.paste) return null;
    const save = () => {
        if (!text.trim()) return;
        store.set(connection.id, { added: text.trim() });
        store.setAdding(null);
        say(`Kept in the Keychain of ${L.hostName}`);
    };
    return (
        <div className="mt-2.5 rounded-[10px] p-2.5" style={{ background: "rgba(255,255,255,0.035)" }}>
            <label className="block text-[12px]" style={{ color: g.mute }} htmlFor={`paste-${connection.id}`}>
                Paste the {lowerFirst(readOnly.noun)}. It stays in the Keychain of {L.hostName}, never in a file.
            </label>
            <div className="mt-2 flex items-center gap-2">
                <input
                    id={`paste-${connection.id}`}
                    autoFocus
                    value={text}
                    spellCheck={false}
                    autoComplete="off"
                    placeholder={readOnly.paste}
                    onChange={(event) => setText(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter") save();
                        if (event.key === "Escape") store.setAdding(null);
                    }}
                    className={`${mono} h-8 min-w-0 flex-1 rounded-[8px] px-2.5 text-[12.5px] outline-none placeholder:text-[var(--mute)] focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]`}
                    style={{ background: "rgba(255,255,255,0.05)", color: g.text }}
                />
                <Button size="sm" tone="ghost" onClick={() => store.setAdding(null)}>
                    Cancel
                </Button>
                <Button size="sm" tone="primary" disabled={!text.trim()} onClick={save}>
                    Save
                </Button>
            </div>
        </div>
    );
}

export function ReadOnlyWarning({ connection, store }: { connection: Connection; store: Store }) {
    const readOnly = L.readOnlyOf(connection);
    if (!readOnly.warning || store.prefs(connection.id).added) return null;
    return (
        <p className="mt-1.5 text-[12.5px] leading-[1.5]" style={{ color: g.apricot }}>
            {readOnly.warning}
        </p>
    );
}

// Redis: the split character and the tree it makes, live ----------------------------------------------------------------------

export function SplitterField({ value, onChange, label = "Split keys on" }: { value: string; onChange: (value: string) => void; label?: string }) {
    return (
        <input
            aria-label={label}
            value={value}
            maxLength={3}
            spellCheck={false}
            autoComplete="off"
            onChange={(event) => onChange(event.target.value)}
            className={`${mono} h-8 w-12 shrink-0 rounded-[8px] text-center text-[14px] outline-none focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]`}
            style={{ background: "rgba(255,255,255,0.06)", color: g.text }}
        />
    );
}

/** A key with its split characters lit, so the cut is visible before the tree. */
export function SplitKey({ name, splitter }: { name: string; splitter: string }) {
    if (!splitter) return <span className={mono}>{name}</span>;
    const parts = name.split(splitter);
    return (
        <span className={mono}>
            {parts.map((part, index) => (
                <Fragment key={index}>
                    {index ? <span style={{ color: g.apricot }}>{splitter}</span> : null}
                    {part}
                </Fragment>
            ))}
        </span>
    );
}

/** The tree the walk builds from the first 1,000 keys with this split character. */
export function KeyTreePreview({ splitter, rows = 6, open = 2, className = "" }: { splitter: string; rows?: number; open?: number; className?: string }) {
    const tree = useMemo(() => L.keyTree(splitter), [splitter]);
    // Open the first folders that hold folders of their own: a folder of 380 ids says less than cache's three.
    const opened = new Set(tree.folders.slice(0, rows).filter((folder) => folder.children.length > 1 && folder.children.length <= 8).slice(0, open).map((folder) => folder.name));
    const example = "cache:fight:9a03f1c2:standings";
    return (
        <div className={`rounded-[10px] px-3 py-2.5 ${className}`} style={{ background: "rgba(255,255,255,0.035)" }} aria-live="polite">
            <p className="text-[12px] leading-5" style={{ color: g.mute }}>
                <SplitKey name={example} splitter={splitter} />
            </p>
            {tree.split === 0 ? (
                <div className="mt-2 text-[12.5px] leading-[1.5]" style={{ color: g.soft }}>
                    <p>{splitter ? <>No key of the first {fmt.int(tree.total)} has <Code>{splitter}</Code>, so they sit in one flat list:</> : <>Without a character, the keys sit in one flat list:</>}</p>
                    <ul className="mt-1.5 space-y-0.5">
                        {tree.leaves.slice(0, 4).map((key) => (
                            <li key={key} className={`${mono} truncate text-[12px]`} style={{ color: g.text }}>
                                {key}
                            </li>
                        ))}
                    </ul>
                    <p className="mt-1" style={{ color: g.mute }}>
                        and {fmt.int(tree.leaves.length - 4)} more at the same level.
                    </p>
                </div>
            ) : (
                <ul className="mt-1.5 text-[12.5px]">
                    {tree.folders.slice(0, rows).map((folder) => (
                        <li key={folder.name}>
                            <div className="flex h-6 items-center gap-2">
                                <Folder size={13} strokeWidth={stroke} style={{ color: opened.has(folder.name) ? g.soft : g.mute }} aria-hidden />
                                <span className={`${mono} min-w-0 flex-1 truncate`} style={{ color: g.text }}>
                                    {folder.name}
                                </span>
                                <span className="shrink-0 tabular-nums" style={{ color: g.mute }}>
                                    {fmt.int(folder.count)}
                                </span>
                            </div>
                            {opened.has(folder.name) ? (
                                <ul className="ml-[6px] pl-[15px]" style={{ boxShadow: `inset 1px 0 0 ${g.line}` }}>
                                    {folder.children.slice(0, 3).map((child) => (
                                        <li key={child.name} className="flex h-[22px] items-center gap-2">
                                            {child.leaf ? <span className="w-[13px]" /> : <Folder size={12} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />}
                                            <span className={`${mono} min-w-0 flex-1 truncate text-[12px]`} style={{ color: g.soft }}>
                                                {child.name}
                                            </span>
                                            <span className="shrink-0 tabular-nums text-[12px]" style={{ color: g.mute }}>
                                                {fmt.int(child.count)}
                                            </span>
                                        </li>
                                    ))}
                                    {folder.children.length > 3 ? (
                                        <li className="flex h-[22px] items-center pl-[21px] text-[12px]" style={{ color: g.mute }}>
                                            {fmt.int(folder.children.length - 3)} more
                                        </li>
                                    ) : null}
                                </ul>
                            ) : null}
                        </li>
                    ))}
                    {tree.folders.length > rows || tree.leaves.length ? (
                        <li className="flex h-6 items-center pl-[21px] text-[12px]" style={{ color: g.mute }}>
                            {[tree.folders.length > rows ? `${tree.folders.length - rows} more folders` : "", tree.leaves.length ? `${fmt.int(tree.leaves.length)} ${tree.leaves.length === 1 ? "key" : "keys"} at the top, like ${tree.leaves[0]}` : ""].filter(Boolean).join(", ")}
                        </li>
                    ) : null}
                </ul>
            )}
        </div>
    );
}

// A warehouse: the cap against the last runs ----------------------------------------------------------------------------------

export function CapChoice({ connection, store, size = "sm" }: { connection: Connection; store: Store; size?: "sm" | "md" }) {
    const cap = store.prefs(connection.id).cap;
    return <Segmented label="Cost cap per query" size={size} options={L.caps} value={String(cap)} onChange={(id) => store.set(connection.id, { cap: Number(id) })} />;
}

/** The bytes of the last runs as bars, the cap as a line across them; a run above the cap is orange. */
export function CapChart({ cap, height = 64, className = "" }: { cap: number; height?: number; className?: string }) {
    const runs = L.recentRuns;
    const top = Math.max(cap * 1.3, ...runs.map((run) => run.bytes)) || 1;
    const capAt = Math.min(1, cap / top);
    return (
        <div className={className}>
            <div className="relative" style={{ height }} role="img" aria-label={`The bytes of the last ${runs.length} runs, against a cap of ${L.capWord(cap)}`}>
                <div className="absolute inset-0 flex items-end gap-[2px]">
                    {runs.map((run) => (
                        <span
                            key={run.id}
                            title={run.cached ? "From the cache, free" : `${fmt.bytes(run.bytes)}, ${fmt.cost(L.costOf(run.bytes))}`}
                            className="min-w-0 flex-1 rounded-t-[2px] transition-colors duration-200"
                            style={{ height: `${Math.max(3, (run.bytes / top) * 100)}%`, background: run.cached || run.bytes === 0 ? "rgba(255,255,255,0.1)" : run.bytes > cap ? g.apricot : "rgba(169,168,164,0.55)" }}
                        />
                    ))}
                </div>
                <div className="pointer-events-none absolute inset-x-0 bottom-0 transition-transform duration-200 motion-reduce:transition-none" style={{ transform: `translateY(${-capAt * height}px)` }}>
                    <div className="h-px w-full" style={{ backgroundImage: `linear-gradient(to right, ${g.text} 55%, transparent 0)`, backgroundSize: "6px 1px", opacity: 0.7 }} />
                    <span className="absolute -top-[18px] right-0 rounded-[5px] px-1.5 text-[11.5px] leading-[16px]" style={{ background: g.sheet, color: g.text }}>
                        {L.capWord(cap)} cap
                    </span>
                </div>
            </div>
            <div className="mt-1.5 flex justify-between text-[11.5px]" style={{ color: g.mute }}>
                <span>10 days ago</span>
                <span>Today</span>
            </div>
        </div>
    );
}

export function AskedRun({ cap }: { cap: number }) {
    if (L.askedRun.bytes <= cap) return null;
    return (
        <p className="text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
            One run asked already: <Code>SELECT * FROM events</Code> would have read {fmt.bytes(L.askedRun.bytes)}, {fmt.cost(L.costOf(L.askedRun.bytes))}, and was cancelled.
        </p>
    );
}

// Vectors: the names of the groups --------------------------------------------------------------------------------------------

export function GroupChips({ named, className = "" }: { named: boolean; className?: string }) {
    return (
        <ul className={`flex flex-wrap gap-1.5 ${className}`} aria-label={named ? "The names of the groups" : "The groups, numbered"}>
            {L.groupNames.map((name, index) => (
                <li key={name} className="inline-flex h-6 items-center gap-1.5 rounded-[7px] px-2 text-[12px]" style={{ background: "rgba(255,255,255,0.05)", color: named ? g.text : g.soft }}>
                    <span aria-hidden className="size-[6px] rounded-full" style={{ background: hues[index % hues.length], opacity: named ? 1 : 0.55 }} />
                    {named ? name : `Group ${index + 1}`}
                </li>
            ))}
        </ul>
    );
}

// Completion: what it puts first ----------------------------------------------------------------------------------------------

export function LearnedChips({ connection, prefs, className = "" }: { connection: Connection; prefs: Prefs; className?: string }) {
    const learned = L.learnedOf(connection);
    if (!learned || !prefs.learned) return null;
    return (
        <ul className={`flex flex-wrap items-center gap-1.5 ${className}`} aria-label="What comes first in the menu">
            <li className="mr-1 text-[12px]" style={{ color: g.mute }}>
                First in the menu
            </li>
            {learned.first.map((name) => (
                <li key={name} className={`${mono} inline-flex h-6 items-center rounded-[7px] px-2 text-[12px]`} style={{ background: "rgba(255,255,255,0.05)", color: g.soft }}>
                    {name}
                </li>
            ))}
        </ul>
    );
}

export function ForgetButton({ connection, store, tone = "quiet" }: { connection: Connection; store: Store; tone?: "quiet" | "ghost" }) {
    const prefs = store.prefs(connection.id);
    const has = Boolean(L.learnedOf(connection)) && prefs.learned;
    return (
        <Button size="sm" tone={tone} disabled={!has} onClick={() => store.askForget(connection.id)}>
            Forget what was learned
        </Button>
    );
}

// The state of a connection that is not connected -----------------------------------------------------------------------------

export function ConnectionNotice({ connection, store, className = "" }: { connection: Connection; store: Store; className?: string }) {
    const prefs = store.prefs(connection.id);
    const [password, setPassword] = useState("");
    const state = connection.state;
    if (state.kind === "connected") return null;
    const box = `rounded-[12px] px-4 py-3 ${className}`;
    if (state.kind === "not-running")
        return (
            <div className={`${box} flex items-center gap-4`} style={{ background: "rgba(255,255,255,0.04)" }}>
                <div className="min-w-0 flex-1">
                    <p className="text-[13px] font-medium">Not running</p>
                    <p className="mt-0.5 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                        Start runs <Code>{state.command}</Code> in a terminal of the workspace. The settings below apply once it is up.
                    </p>
                </div>
                <Button size="sm" tone="quiet" onClick={() => say(`Running ${state.command}`)}>
                    Start
                </Button>
            </div>
        );
    if (state.kind === "needs-password")
        return prefs.password ? (
            <div className={box} style={{ background: "rgba(123,197,143,0.08)" }}>
                <p className="text-[13px] font-medium" style={{ color: g.green }}>
                    Connected
                </p>
                <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                    The password of {state.user} is kept in the Keychain of {L.hostName}, never in a file.
                </p>
            </div>
        ) : (
            <form
                className={box}
                style={{ background: "rgba(255,255,255,0.04)" }}
                onSubmit={(event) => {
                    event.preventDefault();
                    if (!password) return;
                    store.set(connection.id, { password: true });
                    say(`Connected to ${connection.name}`);
                }}
            >
                <p className="text-[13px] font-medium">Needs a password</p>
                <p className="mt-0.5 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                    The address in {connection.source.file} has no password for {state.user}. It stays in the Keychain of {L.hostName}.
                </p>
                <div className="mt-2.5 flex items-center gap-2">
                    <input
                        type="password"
                        aria-label={`Password of ${state.user}`}
                        placeholder={`Password of ${state.user}…`}
                        value={password}
                        autoComplete="off"
                        onChange={(event) => setPassword(event.target.value)}
                        className="h-8 min-w-0 flex-1 rounded-[8px] px-2.5 text-[13px] outline-none placeholder:text-[var(--mute)] focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]"
                        style={{ background: "rgba(255,255,255,0.05)", color: g.text }}
                    />
                    <button type="submit" disabled={!password} className="h-8 shrink-0 rounded-lg bg-[#EDECEA] px-3 text-[13px] font-medium text-[#1A1A19] transition-colors duration-150 hover:bg-white disabled:opacity-40">
                        Connect
                    </button>
                </div>
            </form>
        );
    return (
        <div className={box} style={{ background: "rgba(229,133,123,0.08)" }}>
            <div className="flex items-start gap-4">
                <div className="min-w-0 flex-1">
                    <p className="text-[13px] font-medium" style={{ color: "#F1A79F" }}>
                        Could not connect
                    </p>
                    <p className={`${mono} mt-1 text-[12px] leading-[1.55]`} style={{ color: g.soft }}>
                        {state.error}
                    </p>
                    <p className="mt-1.5 text-[12.5px] leading-[1.5]" style={{ color: g.soft }}>
                        {state.hint}
                    </p>
                </div>
                <Button size="sm" tone="quiet" onClick={() => say(`Trying ${connection.name} again`)}>
                    Try again
                </Button>
            </div>
        </div>
    );
}

/** "Read-only API key" becomes "read-only API key" inside a sentence: only a capital that starts a plain word drops. */
export const lowerFirst = (text: string) => text.replace(/^([A-Z])(?=[a-z])/, (letter) => letter.toLowerCase());

/** An address that breaks only after `@`, `/`, `.` and `,`, never inside a name or after a hyphen. */
export function Address({ text, className = "" }: { text: string; className?: string }) {
    return (
        <span className={`${mono} text-[12px] ${className}`} style={{ color: g.soft }}>
            {text.split(/(?<=[@/.,])/).map((part, index) => (
                <span key={index} className="whitespace-nowrap">
                    {part}
                </span>
            ))}
        </span>
    );
}

export function ConnectionFacts({ connection, labelWidth = 104 }: { connection: Connection; labelWidth?: number }) {
    return (
        <Facts
            labelWidth={labelWidth}
            rows={[
                ["Address", <Address key="a" text={connection.address} />],
                ["Found in", <Source key="s" connection={connection} />],
                ["Server", connection.server || <span key="n" style={{ color: g.mute }}>Not connected yet</span>],
                ["Store", connection.product],
            ]}
        />
    );
}

// The rows of a connection, for the variants that lay settings out as rows ----------------------------------------------------

export type Row = { id: string; label: string; detail: React.ReactNode; control?: React.ReactNode; below?: React.ReactNode };
export type SettingsSection = { id: string; title: string; rows: Row[] };

export function sectionsOf(connection: Connection, store: Store): SettingsSection[] {
    const prefs = store.prefs(connection.id);
    const readOnly = L.readOnlyOf(connection);
    const id = connection.id;
    const out: SettingsSection[] = [
        {
            id: "access",
            title: "Access",
            rows: [
                { id: "tag", label: "Tag", detail: tagDetail(connection, prefs), control: <TagChoice connection={connection} store={store} /> },
                { id: "edits", label: "Edits", detail: editsDetail(connection, prefs), control: <EditsControl connection={connection} store={store} /> },
                ...(readOnly.always
                    ? []
                    : [
                          {
                              id: "read-only",
                              label: readOnly.noun,
                              detail: (
                                  <>
                                      <ReadOnlyWho connection={connection} store={store} /> {readOnly.how}
                                      <ReadOnlyWarning connection={connection} store={store} />
                                  </>
                              ),
                              control: <ReadOnlyAction connection={connection} store={store} />,
                              below: <PasteReadOnly connection={connection} store={store} />,
                          },
                      ]),
                { id: "agents", label: "Agents can read it", detail: agentsDetail(prefs), control: <AgentsControl connection={connection} store={store} /> },
            ],
        },
    ];
    if (connection.kind === "postgres")
        out.push({
            id: "console",
            title: "Console",
            rows: [
                { id: "learned", label: "What completion learned", detail: learnedDetail(connection, prefs), control: <ForgetButton connection={connection} store={store} />, below: <LearnedChips connection={connection} prefs={prefs} className="mt-2.5" /> },
                {
                    id: "timeout",
                    label: "Statement timeout",
                    detail: "A statement that runs longer stops by itself. Stop cancels one sooner.",
                    control: <Segmented label="Statement timeout" size="sm" options={L.timeouts} value={String(prefs.timeout)} onChange={(value) => store.set(id, { timeout: Number(value) })} />,
                },
            ],
        });
    if (connection.kind === "bigquery")
        out.push(
            {
                id: "cost",
                title: "Cost",
                rows: [
                    {
                        id: "cap",
                        label: "Cost cap per query",
                        detail: "A query that would read more asks first, with its cost. The cap goes with each query, so BigQuery itself refuses past it.",
                        control: <CapChoice connection={connection} store={store} />,
                        below: (
                            <div className="mt-3 space-y-2.5 rounded-[10px] px-3 pb-2.5 pt-5" style={{ background: "rgba(255,255,255,0.035)" }}>
                                <CapChart cap={prefs.cap} />
                                <p className="text-[12.5px] leading-[1.5]" style={{ color: g.soft }}>
                                    {capSentence(prefs.cap)}
                                </p>
                                <AskedRun cap={prefs.cap} />
                            </div>
                        ),
                    },
                ],
            },
            { id: "console", title: "Console", rows: [{ id: "learned", label: "What completion learned", detail: learnedDetail(connection, prefs), control: <ForgetButton connection={connection} store={store} />, below: <LearnedChips connection={connection} prefs={prefs} className="mt-2.5" /> }] },
        );
    if (connection.kind === "redis")
        out.push({
            id: "keys",
            title: "Keys",
            rows: [
                {
                    id: "splitter",
                    label: "Split keys on",
                    detail: splitterDetail(),
                    control: <SplitterField value={prefs.splitter} onChange={(value) => store.set(id, { splitter: value })} />,
                    below: connection.state.kind === "connected" ? <KeyTreePreview splitter={prefs.splitter} className="mt-3" /> : null,
                },
            ],
        });
    if (connection.kind === "s3")
        out.push({
            id: "links",
            title: "Files",
            rows: [
                { id: "links", label: "Signed links last", detail: "Copy link signs a private file for this long. S3 allows 7 days at most.", control: <Segmented label="Signed links last" size="sm" options={L.linkLives} value={String(prefs.linkLife)} onChange={(value) => store.set(id, { linkLife: Number(value) })} /> },
                ...(prefs.tag === "production" ? [{ id: "delete", label: "Delete asks for the name", detail: "On Production, deleting a file or a folder asks you to type its name first.", control: <Always /> }] : []),
            ],
        });
    if (connection.kind === "qdrant")
        out.push({
            id: "map",
            title: "Map",
            rows: [
                { id: "names", label: "Name the groups of the map", detail: namesDetail(prefs), control: <Switch on={prefs.nameGroups} onChange={(on) => store.set(id, { nameGroups: on })} label="Name the groups of the map" />, below: <GroupChips named={prefs.nameGroups} className="mt-2.5" /> },
                {
                    id: "similar",
                    label: "Find similar from a sentence",
                    detail: (
                        <>
                            With <Code>{L.embedding.model}</Code>, found in <span className={`${mono} text-[12px]`}>{L.embedding.foundIn}</span>, and the key of <span className={`${mono} text-[12px]`}>{L.embedding.key}</span>. Its {fmt.int(L.embedding.size)} numbers match the collection.
                        </>
                    ),
                    control: <Badge tone="green">Ready</Badge>,
                },
            ],
        });
    if (connection.kind === "dynamodb")
        out.push({ id: "scan", title: "Scans", rows: [{ id: "scan", label: "A scan asks first", detail: "A scan reads every item and costs read units, so it says how many before it runs.", control: <Always /> }] });
    return out;
}

/** The one setting a kind has beyond the tag, edits and agents, in a few words: for a grid cell or a card. */
export function ownSetting(connection: Connection, prefs: Prefs): React.ReactNode {
    switch (connection.kind) {
        case "postgres":
            return `Timeout ${L.timeoutWord(prefs.timeout)}`;
        case "redis":
            return (
                <>
                    Splits on <Code>{prefs.splitter || "nothing"}</Code>
                </>
            );
        case "s3":
            return `Links last ${L.lifeWord(prefs.linkLife)}`;
        case "bigquery":
            return `Cap ${L.capWord(prefs.cap)}`;
        case "qdrant":
            return prefs.nameGroups ? "Names its groups" : "Groups numbered";
        case "dynamodb":
            return "A scan asks first";
        case "sqs":
        case "kafka":
            return "Peeks only";
        default:
            return null;
    }
}

/** The width of the page's box, for the variants that change layout in the dock (about 750 px wide). */
export function useWidth(): [(element: HTMLDivElement | null) => void, number] {
    const [element, setElement] = useState<HTMLDivElement | null>(null);
    const [width, setWidth] = useState(1400);
    useEffect(() => {
        if (!element) return;
        const observer = new ResizeObserver(([entry]) => setWidth(entry.contentRect.width));
        observer.observe(element);
        return () => observer.disconnect();
    }, [element]);
    return [setElement, width];
}
