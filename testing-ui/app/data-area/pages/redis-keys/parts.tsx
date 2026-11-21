"use client";

// The parts the five variants of Redis keys share: the type marks, the walk line, the filter, the menus, the header
// of an open key, the view of each type (12.6), the edits and their sheets. Variants arrange them; they draw the same.

import { Braces, Check, ChevronDown, ChevronRight, Database, Ellipsis, Hash, List, ListOrdered, Plus, Quote, Shapes, Trash2, Undo2, Waves, X, type LucideIcon } from "lucide-react";
import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Badge, Button, CodeBlock, Field, IconButton, Kbd, Menu, MenuItem, MenuLabel, Meter, Segmented, SendToAgent, Sheet, Switch, TagMark, Source, Working, dataVars, say, floatShadow, fmt, g, hues, mono, stroke, useDataNav, useDismiss } from "../../kit";
import { connections, previewAssets, type RedisType, type RedisValue } from "../../data";
import type { RedisKeys } from "./controller";
import {
    bytesOf,
    cannotRead,
    clock,
    clockUtc,
    commandOf,
    databases,
    entryTime,
    globToRegExp,
    hex2,
    keyTag,
    leafOf,
    lifetimeLong,
    lifetimeShort,
    loadedOf,
    parseJson,
    patternOf,
    printable,
    readOnlyToken,
    scoreIsTime,
    sizeWords,
    stemOf,
    totalOf,
    typeColor,
    typeOrder,
    typeWord,
    upstash,
    viewAsWord,
    wordsOf,
    type Edit,
    type KeyEntry,
    type ViewAs,
} from "./logic";

export type Density = "calm" | "dense";

// Type marks ----------------------------------------------------------------------------------------------------------

export const typeIcon: Record<RedisType, LucideIcon> = { string: Quote, hash: Hash, list: List, set: Shapes, zset: ListOrdered, stream: Waves, "ReJSON-RL": Braces };
const tint = (hex: string, alpha: number) => `${hex}${Math.round(alpha * 255).toString(16).padStart(2, "0")}`;

/** The colored badge of a key's type. */
export function TypeBadge({ type, className = "" }: { type: RedisType; className?: string }) {
    return (
        <span className={`inline-flex h-5 shrink-0 items-center rounded-[6px] px-1.5 text-[11.5px] font-medium ${className}`} style={{ color: typeColor[type], background: tint(typeColor[type], 0.13) }}>
            {typeWord[type]}
        </span>
    );
}

/** The type as a dot and its word, quieter than a badge. */
export function TypeDot({ type, word = true }: { type: RedisType; word?: boolean }) {
    return (
        <span className="inline-flex shrink-0 items-center gap-1.5 text-[12px]" style={{ color: g.soft }} title={word ? undefined : typeWord[type]}>
            <span aria-hidden className="size-[7px] rounded-full" style={{ background: typeColor[type] }} />
            {word ? typeWord[type] : <span className="sr-only">{typeWord[type]}</span>}
        </span>
    );
}

/** The type as its glyph in a small tinted square, for the columns view. */
export function TypeGlyph({ type, size = 20 }: { type: RedisType; size?: number }) {
    const Icon = typeIcon[type];
    return (
        <span role="img" aria-label={typeWord[type]} title={typeWord[type]} className="inline-flex shrink-0 items-center justify-center rounded-[6px]" style={{ width: size, height: size, background: tint(typeColor[type], 0.14), color: typeColor[type] }}>
            <Icon size={Math.round(size * 0.6)} strokeWidth={1.8} aria-hidden />
        </span>
    );
}

/** The share of each type under a folder, as one thin bar. */
export function TypeMix({ types, count, className = "h-[5px] w-16" }: { types: Record<RedisType, number>; count: number; className?: string }) {
    return (
        <span role="img" aria-label={typeOrder.filter((type) => types[type]).map((type) => `${typeWord[type]} ${types[type]}`).join(", ")} className={`flex shrink-0 gap-[2px] overflow-hidden rounded-full ${className}`}>
            {typeOrder
                .filter((type) => types[type] > 0)
                .map((type) => (
                    <span key={type} className="h-full rounded-full" style={{ width: `${(types[type] / Math.max(1, count)) * 100}%`, minWidth: 3, background: typeColor[type] }} />
                ))}
        </span>
    );
}

// Names, lifetimes, sizes -------------------------------------------------------------------------------------------

/** A key's name in the code font: the folders it sits in quiet, its own part bright. */
export function KeyName({ name, className = "", strike = false }: { name: string; className?: string; strike?: boolean }) {
    return (
        <span className={`${mono} ${strike ? "line-through decoration-[rgba(229,133,123,0.8)]" : ""} ${className}`}>
            <span style={{ color: g.mute }}>{stemOf(name)}</span>
            <span style={{ color: g.text }}>{leafOf(name)}</span>
        </span>
    );
}

/** A row's lifetime: "4 min", "41 s" in apricot when under a minute, "Gone" once it ran out. */
export function Lifetime({ seconds, className = "" }: { seconds: number | null; className?: string }) {
    if (seconds === null) return <span className={className} />;
    if (seconds <= 0)
        return (
            <span className={`text-[12px] ${className}`} style={{ color: g.mute }}>
                Gone
            </span>
        );
    return (
        <span className={`text-[12px] tabular-nums ${className}`} style={{ color: seconds < 60 ? g.apricot : g.mute }} title={`Expires in ${lifetimeLong(seconds)}`}>
            {lifetimeShort(seconds)}
        </span>
    );
}

export function Size({ bytes, className = "" }: { bytes: number; className?: string }) {
    return (
        <span className={`text-[12px] tabular-nums ${className}`} style={{ color: g.mute }} title="MEMORY USAGE, asked only for the keys on screen">
            {fmt.bytes(bytes)}
        </span>
    );
}

// Menus and popovers --------------------------------------------------------------------------------------------------

/** A button that opens a kit menu, and can be open when it first draws (for a screenshot state). */
export function MenuTrigger({ label, children, menu, width = 232, align = "left", className = "", initialOpen = false, title }: { label: string; children: React.ReactNode; menu: (close: () => void) => React.ReactNode; width?: number; align?: "left" | "right"; className?: string; initialOpen?: boolean; title?: string }) {
    const ref = useRef<HTMLButtonElement>(null);
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    useLayoutEffect(() => {
        if (initialOpen && ref.current) setAnchor(ref.current.getBoundingClientRect());
    }, [initialOpen]);
    return (
        <>
            <button
                ref={ref}
                type="button"
                aria-label={label}
                title={title}
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className={`inline-flex shrink-0 items-center gap-1.5 rounded-lg transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)] ${className}`}
            >
                {children}
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={close} width={width} align={align}>
                    {menu(close)}
                </Menu>
            ) : null}
        </>
    );
}

/** A small floating panel for a form (the lifetime of a key), drawn on the window under its anchor. */
function Popover({ anchor, onClose, children, width = 300 }: { anchor: DOMRect; onClose: () => void; children: React.ReactNode; width?: number }) {
    const ref = useDismiss<HTMLDivElement>(true, onClose);
    const left = Math.min(Math.max(8, anchor.right - width), window.innerWidth - width - 8);
    return createPortal(
        <div ref={ref} role="dialog" aria-label="Lifetime" className="fixed z-[200] rounded-[12px] p-3" style={{ left, top: anchor.bottom + 6, width, background: g.menu, boxShadow: floatShadow, color: g.text, ...dataVars }}>
            {children}
        </div>,
        document.body,
    );
}

// The connection, the database, edits ------------------------------------------------------------------------------

/** The connection with its tag and where it came from, and a menu to switch to the other Redis of the project. */
export function ConnectionMenu({ rk, compact = false }: { rk: RedisKeys; compact?: boolean }) {
    const redis = connections.filter((item) => item.kind === "redis");
    return (
        <MenuTrigger
            label={`Connection: ${rk.connection.name}`}
            width={340}
            className="-ml-2 h-8 min-w-0 px-2"
            menu={(close) =>
                redis.map((item) => (
                    <button
                        key={item.id}
                        type="button"
                        role="menuitem"
                        onClick={() => {
                            rk.setConnectionId(item.id === upstash.id ? "upstash" : "local");
                            close();
                        }}
                        className="flex w-full items-start gap-2.5 rounded-lg px-2.5 py-2 text-left transition-colors duration-100 hover:bg-white/[0.06]"
                    >
                        <span className="min-w-0 flex-1">
                            <span className="flex items-center gap-2 text-[13px]" style={{ color: g.text }}>
                                {item.name}
                                <TagMark tag={item.tag} size="sm" />
                            </span>
                            <Source connection={item} className="mt-0.5 block truncate" />
                        </span>
                        {item.id === rk.connection.id ? <Check size={14} strokeWidth={2} className="mt-1 shrink-0" style={{ color: g.soft }} aria-hidden /> : null}
                    </button>
                ))
            }
        >
            <Database size={15} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden className="shrink-0" />
            <span className="truncate text-[13.5px] font-medium" style={{ color: g.text }}>
                {rk.connection.name}
            </span>
            <TagMark tag={rk.connection.tag} size="sm" />
            {compact ? null : <Source connection={rk.connection} className="ml-1 hidden truncate xl:inline" />}
            <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden className="shrink-0" />
        </MenuTrigger>
    );
}

/** The numbered databases that hold keys: `db0`, with its count in the menu. */
export function DbMenu({ rk, large = false }: { rk: RedisKeys; large?: boolean }) {
    return (
        <MenuTrigger
            label={`Database db${rk.db}`}
            width={240}
            className={large ? "h-8 px-2 text-[15px] font-medium" : "h-7 px-2 text-[12.5px]"}
            menu={(close) => (
                <>
                    {databases.map((item) => (
                        <MenuItem
                            key={item.db}
                            selected={item.db === rk.db}
                            hint={`${fmt.int(item.db === rk.db ? rk.total : item.keys)} keys`}
                            onClick={() => {
                                if (item.db !== rk.db) rk.setDb(item.db);
                                close();
                            }}
                        >
                            <span className={mono}>db{item.db}</span>
                        </MenuItem>
                    ))}
                </>
            )}
        >
            <span className={large ? "" : mono} style={{ color: large ? g.text : g.soft }}>
                db{rk.db}
            </span>
            <ChevronDown size={12} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuTrigger>
    );
}

/** Edits: off on a Remote connection until the owner turns them on (12.1). */
export function EditsSwitch({ rk, label = true }: { rk: RedisKeys; label?: boolean }) {
    return (
        <span className="inline-flex shrink-0 items-center gap-2" title={rk.editsOn ? "Edits wait for cmd-S" : `Read only: the browser uses ${readOnlyToken.split(" · ").pop() ?? "the read-only token"}, so Upstash itself refuses writes`}>
            {label ? (
                <span className="text-[12.5px]" style={{ color: rk.editsOn ? g.text : g.mute }}>
                    {rk.editsOn ? "Edits on" : "Read only"}
                </span>
            ) : null}
            <Switch on={rk.editsOn} onChange={rk.setEditsOn} label="Edits" />
        </span>
    );
}

// The walk ----------------------------------------------------------------------------------------------------------

/** "Read 40,000 of 1,204,000 keys", what the filter keeps, and Stop or Read more. */
export function WalkLine({ rk, meter = false, className = "" }: { rk: RedisKeys; meter?: boolean; className?: string }) {
    const share = rk.total ? rk.read / rk.total : 1;
    return (
        <div className={className}>
            <div className="flex min-w-0 items-center gap-2 text-[12.5px]" style={{ color: g.mute }} aria-live="polite">
                {rk.running ? <Working label="Reading keys" /> : null}
                <span className="min-w-0 truncate tabular-nums" data-walk title={rk.duplicates ? `The walk gave ${fmt.int(rk.duplicates)} keys twice. The tree shows each once.` : "SCAN, 1,000 keys a batch. KEYS * is never sent."}>
                    {rk.done ? `Read all ${fmt.int(rk.total)} keys` : `Read ${fmt.int(rk.read)} of ${fmt.int(rk.total)} keys`}
                    {rk.filtering ? <span style={{ color: g.soft }}>, {fmt.int(rk.matching)} match</span> : null}
                </span>
                {rk.running ? (
                    <button type="button" onClick={rk.stop} className="shrink-0 rounded-md px-1.5 py-0.5 font-medium transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: g.soft }}>
                        Stop
                    </button>
                ) : !rk.done ? (
                    <button type="button" onClick={rk.readMore} className="shrink-0 rounded-md px-1.5 py-0.5 font-medium transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: g.text }}>
                        Read more
                    </button>
                ) : null}
            </div>
            {meter ? <Meter value={share} className="mt-2 h-[3px]" color={g.soft} /> : null}
        </div>
    );
}

// The filter ------------------------------------------------------------------------------------------------------

/** The pattern, as MATCH reads it. A word with no `*` is looked for anywhere. cmd-F brings it into focus. */
export function PatternField({ rk, className = "", placeholder = "Filter keys, like session:*" }: { rk: RedisKeys; className?: string; placeholder?: string }) {
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if ((event.metaKey || event.ctrlKey) && event.key === "f") {
                const input = document.querySelector<HTMLInputElement>("input[data-filter]");
                if (!input) return;
                event.preventDefault();
                input.focus();
                input.select();
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, []);
    const typed = rk.pattern.trim();
    const sent = patternOf(typed);
    return (
        <div className={`relative min-w-0 ${className}`}>
            <Field
                value={rk.pattern}
                onChange={(event) => rk.setPattern(event.target.value)}
                onKeyDown={(event) => {
                    if (event.key === "Escape" && rk.pattern) {
                        event.stopPropagation();
                        rk.setPattern("");
                    }
                }}
                placeholder={placeholder}
                aria-label="Filter keys by pattern"
                spellCheck={false}
                inputClassName={`${mono} text-[12.5px] placeholder:font-system placeholder:text-[13px]`}
                data-filter
            />
            {typed && sent !== typed ? (
                <span className={`pointer-events-none absolute right-2.5 top-1/2 -translate-y-1/2 ${mono} text-[11.5px]`} style={{ color: g.mute }} title="A word with no * is looked for anywhere in the name">
                    {sent}
                </span>
            ) : null}
        </div>
    );
}

/** The type menu: one type, or all of them. Counts are of the keys read so far. */
export function TypeMenu({ rk, className = "h-8 px-2.5" }: { rk: RedisKeys; className?: string }) {
    return (
        <MenuTrigger
            label="Filter by type"
            initialOpen={rk.opening.typeMenu}
            width={220}
            className={`text-[12.5px] ${className}`}
            menu={(close) => (
                <>
                    <MenuItem
                        selected={rk.type === null}
                        onClick={() => {
                            rk.setType(null);
                            close();
                        }}
                    >
                        All types
                    </MenuItem>
                    {typeOrder.map((type) => (
                        <MenuItem
                            key={type}
                            selected={rk.type === type}
                            hint={rk.type === null ? fmt.int(rk.root.types[type]) : undefined}
                            onClick={() => {
                                rk.setType(type);
                                close();
                            }}
                        >
                            <span className="inline-flex items-center gap-2">
                                <span aria-hidden className="size-[7px] rounded-full" style={{ background: typeColor[type] }} />
                                {typeWord[type]}
                            </span>
                        </MenuItem>
                    ))}
                </>
            )}
        >
            {rk.type ? <span aria-hidden className="size-[7px] rounded-full" style={{ background: typeColor[rk.type] }} /> : null}
            <span style={{ color: rk.type ? g.text : g.soft }}>{rk.type ? typeWord[rk.type] : "All types"}</span>
            <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuTrigger>
    );
}

/** The page's other actions: delete what the filter keeps, empty the database, the server view. */
export function MoreMenu({ rk, className = "" }: { rk: RedisKeys; className?: string }) {
    const nav = useDataNav();
    const production = rk.connection.tag === "production";
    return (
        <MenuTrigger
            label="More"
            align="right"
            width={260}
            className={`size-8 justify-center ${className}`}
            menu={(close) => (
                <>
                    <MenuItem
                        danger={rk.editsOn && rk.filtering}
                        hint={!rk.editsOn ? "Edits are off" : !rk.filtering ? "Filter first" : undefined}
                        onClick={() => {
                            close();
                            if (rk.editsOn && rk.filtering) rk.askDeleteMatching();
                        }}
                    >
                        <span style={{ color: rk.editsOn && rk.filtering ? undefined : g.mute }}>Delete all matching</span>
                    </MenuItem>
                    <MenuItem
                        hint={production ? "Refused on Production" : !rk.editsOn ? "Edits are off" : undefined}
                        onClick={() => {
                            close();
                            if (rk.editsOn && !production) rk.setSheet({ kind: "empty", typed: "" });
                        }}
                    >
                        <span style={{ color: rk.editsOn && !production ? g.text : g.mute }}>Empty db{rk.db}</span>
                    </MenuItem>
                    <div className="my-1 h-px" style={{ background: g.line }} />
                    <MenuItem onClick={() => (close(), nav.open("redis-server"))}>Server and memory</MenuItem>
                    <MenuItem onClick={() => (close(), nav.open("redis-server", "console"))}>Open the console</MenuItem>
                    <MenuItem onClick={() => (close(), nav.open("queues"))} hint="BullMQ">
                        The strava-sync queue
                    </MenuItem>
                </>
            )}
        >
            <Ellipsis size={16} strokeWidth={stroke} style={{ color: g.soft }} aria-hidden />
        </MenuTrigger>
    );
}

/** "Delete all matching", as a quiet button for the variants that keep it in view while a filter is on. */
export function DeleteMatchingButton({ rk }: { rk: RedisKeys }) {
    if (!rk.filtering || !rk.editsOn) return null;
    return (
        <Button tone="ghost" size="sm" icon={Trash2} onClick={rk.askDeleteMatching} className="hover:!text-[#F1A79F]">
            Delete all matching
        </Button>
    );
}

// Edits waiting for cmd-S --------------------------------------------------------------------------------------------

/** "4 changes wait for cmd-S", Undo, and "Review 4 changes". */
export function PendingBar({ rk, className = "" }: { rk: RedisKeys; className?: string }) {
    const count = rk.pending.length;
    if (!count) return null;
    return (
        <div className={`flex items-center gap-3 rounded-[12px] py-1.5 pl-3.5 pr-1.5 ${className}`} style={{ background: "rgba(232,196,104,0.1)", boxShadow: "inset 0 0 0 1px rgba(232,196,104,0.22)" }} data-pending>
            <span className="size-[7px] shrink-0 rounded-full" style={{ background: g.changedText }} aria-hidden />
            <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: g.text }}>
                {count} {count === 1 ? "change waits" : "changes wait"} for <Kbd>⌘S</Kbd>
            </span>
            <IconButton label="Undo the last change" icon={Undo2} onClick={rk.undo} />
            <Button tone="quiet" size="sm" onClick={() => rk.setSheet({ kind: "review" })}>
                Review {count} {count === 1 ? "change" : "changes"}
            </Button>
        </div>
    );
}

const editsOf = (rk: RedisKeys, key: string) => rk.pending.filter((edit) => edit.key === key);

// The header of an open key ----------------------------------------------------------------------------------------

/** The key's name, its type, lifetime, size and count, Send to agent, and its menu of key edits. */
export function KeyHeader({ rk, entry, value, layout = "wide" }: { rk: RedisKeys; entry: KeyEntry; value: RedisValue; layout?: "wide" | "narrow" }) {
    const seconds = rk.remaining(entry);
    const edits = editsOf(rk, entry.name);
    const rename = edits.find((edit): edit is Extract<Edit, { op: "rename" }> => edit.op === "rename");
    const expire = edits.find((edit): edit is Extract<Edit, { op: "expire" }> => edit.op === "expire");
    const unlink = edits.some((edit) => edit.op === "unlink");
    const [renaming, setRenaming] = useState(Boolean(rk.opening.rename) && rk.editsOn);
    const [lifetimeAnchor, setLifetimeAnchor] = useState<DOMRect | null>(null);
    const menuRef = useRef<HTMLDivElement>(null);
    useLayoutEffect(() => {
        if (rk.opening.lifetime && rk.editsOn && menuRef.current) setLifetimeAnchor(menuRef.current.getBoundingClientRect());
    }, [rk.opening.lifetime, rk.editsOn]);

    const facts = (
        <div className="flex min-w-0 flex-wrap items-center gap-x-3 gap-y-1 text-[12.5px]" style={{ color: g.mute }}>
            <TypeBadge type={entry.type} />
            <span className="tabular-nums">{sizeWords(value)}</span>
            <span className="tabular-nums" data-lifetime style={{ color: expire ? g.changedText : seconds !== null && seconds < 60 ? g.apricot : g.mute }}>
                {expire ? (expire.seconds === null ? "No lifetime after cmd-S" : `Expires in ${lifetimeShort(expire.seconds)} after cmd-S`) : seconds === null ? "No lifetime" : seconds <= 0 ? "Its lifetime ran out" : `Expires in ${lifetimeLong(seconds)}`}
            </span>
            <span className="tabular-nums">{fmt.bytes(entry.bytes)} in memory</span>
        </div>
    );
    return (
        <header className="min-w-0">
            <div className="flex min-w-0 items-start gap-3">
                <div className="min-w-0 flex-1">
                    {renaming ? (
                        <RenameField
                            name={entry.name}
                            onDone={(to) => {
                                setRenaming(false);
                                if (to && to !== entry.name) rk.stage({ key: entry.name, op: "rename", to });
                            }}
                        />
                    ) : (
                        <h2 className="min-w-0 break-all text-[14.5px] leading-[1.45]" title={entry.name}>
                            <KeyName name={entry.name} strike={unlink} />
                            {rename ? (
                                <span className={`${mono} ml-2 rounded-[5px] px-1.5`} style={{ background: g.changed, color: g.changedText }}>
                                    to {rename.to}
                                </span>
                            ) : null}
                        </h2>
                    )}
                    {layout === "wide" ? <div className="mt-2">{facts}</div> : null}
                </div>
                <div ref={menuRef} className="flex shrink-0 items-center gap-1">
                    <SendToAgent tag={keyTag(entry.name, value)} />
                    <MenuTrigger
                        label="Key actions"
                        align="right"
                        width={236}
                        className="size-7 justify-center"
                        menu={(close) => (
                            <>
                                <MenuItem onClick={() => (close(), void navigator.clipboard?.writeText(entry.name), say(`Copied ${entry.name}`))}>Copy the name</MenuItem>
                                <div className="my-1 h-px" style={{ background: g.line }} />
                                {rk.editsOn ? null : <MenuLabel>Turn edits on to change the key</MenuLabel>}
                                <MenuItem onClick={() => (close(), rk.editsOn && setRenaming(true))}>
                                    <span style={{ color: rk.editsOn ? g.text : g.mute }}>Rename</span>
                                </MenuItem>
                                <MenuItem onClick={() => (close(), rk.editsOn && menuRef.current && setLifetimeAnchor(menuRef.current.getBoundingClientRect()))}>
                                    <span style={{ color: rk.editsOn ? g.text : g.mute }}>Change the lifetime</span>
                                </MenuItem>
                                {entry.ttl !== null ? (
                                    <MenuItem onClick={() => (close(), rk.editsOn && rk.stage({ key: entry.name, op: "expire", seconds: null, was: entry.ttl }))}>
                                        <span style={{ color: rk.editsOn ? g.text : g.mute }}>Remove the lifetime</span>
                                    </MenuItem>
                                ) : null}
                                <MenuItem danger={rk.editsOn} onClick={() => (close(), rk.editsOn && rk.stage({ key: entry.name, op: "unlink" }))}>
                                    <span style={{ color: rk.editsOn ? undefined : g.mute }}>Delete the key</span>
                                </MenuItem>
                            </>
                        )}
                    >
                        <Ellipsis size={15} strokeWidth={stroke} style={{ color: g.soft }} aria-hidden />
                    </MenuTrigger>
                </div>
            </div>
            {layout === "narrow" ? <div className="mt-2">{facts}</div> : null}
            {lifetimeAnchor ? (
                <LifetimeEditor
                    anchor={lifetimeAnchor}
                    current={seconds}
                    onClose={() => setLifetimeAnchor(null)}
                    onPick={(next) => {
                        setLifetimeAnchor(null);
                        rk.stage({ key: entry.name, op: "expire", seconds: next, was: entry.ttl });
                    }}
                />
            ) : null}
        </header>
    );
}

function RenameField({ name, onDone }: { name: string; onDone: (to: string | null) => void }) {
    const [text, setText] = useState(name);
    return (
        <input
            autoFocus
            aria-label="New name of the key"
            value={text}
            spellCheck={false}
            onChange={(event) => setText(event.target.value)}
            onKeyDown={(event) => {
                if (event.key === "Enter") onDone(text.trim());
                if (event.key === "Escape") onDone(null);
            }}
            onBlur={() => onDone(null)}
            className={`${mono} h-8 w-full rounded-[8px] px-2.5 text-[14px] outline-none`}
            style={{ background: g.changed, color: g.text, boxShadow: "inset 0 0 0 1px rgba(232,196,104,0.4)" }}
        />
    );
}

const lifetimePresets: [string, number][] = [
    ["1 minute", 60],
    ["15 minutes", 900],
    ["1 hour", 3_600],
    ["1 day", 86_400],
    ["7 days", 604_800],
    ["30 days", 2_592_000],
];

function LifetimeEditor({ anchor, current, onClose, onPick }: { anchor: DOMRect; current: number | null; onClose: () => void; onPick: (seconds: number | null) => void }) {
    const [text, setText] = useState(current === null ? "" : String(Math.round(current)));
    const seconds = Number(text);
    const valid = text.trim() !== "" && Number.isFinite(seconds) && seconds > 0;
    return (
        <Popover anchor={anchor} onClose={onClose} width={296}>
            <p className="text-[13px] font-medium">Change the lifetime</p>
            <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                {current === null ? "It has none now." : `It expires in ${lifetimeLong(current)} now.`}
            </p>
            <div className="mt-3 grid grid-cols-3 gap-1.5">
                {lifetimePresets.map(([label, value]) => (
                    <button key={label} type="button" onClick={() => onPick(value)} className="h-7 rounded-[7px] text-[12.5px] transition-colors duration-150 hover:bg-white/[0.1]" style={{ background: "rgba(255,255,255,0.05)", color: g.text }}>
                        {label}
                    </button>
                ))}
            </div>
            <form
                className="mt-2.5 flex items-center gap-2"
                onSubmit={(event) => {
                    event.preventDefault();
                    if (valid) onPick(seconds);
                }}
            >
                <label className="flex h-8 min-w-0 flex-1 items-center gap-2 rounded-[8px] px-2.5" style={{ background: "rgba(255,255,255,0.05)" }}>
                    <input autoFocus aria-label="Lifetime in seconds" inputMode="numeric" value={text} onChange={(event) => setText(event.target.value.replace(/[^\d]/g, ""))} className={`${mono} min-w-0 flex-1 bg-transparent text-[12.5px] outline-none`} style={{ color: g.text }} />
                    <span className="text-[12px]" style={{ color: g.mute }}>
                        seconds
                    </span>
                </label>
                <Button type="submit" size="sm" tone="primary" disabled={!valid}>
                    Set
                </Button>
            </form>
        </Popover>
    );
}

// The view of each type (12.6) ----------------------------------------------------------------------------------------

/** The open key: the view of its type, or what to do when it is gone. */
export function KeyBody({ rk, entry, value, density = "calm" }: { rk: RedisKeys; entry: KeyEntry; value: RedisValue; density?: Density }) {
    const seconds = rk.remaining(entry);
    if (seconds !== null && seconds <= 0) return <GoneView rk={rk} entry={entry} />;
    const edits = editsOf(rk, entry.name);
    switch (value.type) {
        case "string":
            return <StringView key={entry.name} rk={rk} entry={entry} value={value} edits={edits} density={density} />;
        case "hash":
            return <HashView key={entry.name} rk={rk} entry={entry} value={value} edits={edits} density={density} />;
        case "list":
            return <ListView key={entry.name} rk={rk} entry={entry} value={value} edits={edits} density={density} />;
        case "set":
            return <SetView key={entry.name} rk={rk} entry={entry} value={value} edits={edits} density={density} />;
        case "zset":
            return <ZsetView key={entry.name} rk={rk} entry={entry} value={value} edits={edits} density={density} />;
        case "stream":
            return <StreamView key={entry.name} rk={rk} entry={entry} value={value} density={density} />;
        case "ReJSON-RL":
            return <JsonView key={entry.name} value={value.json} density={density} />;
    }
}

function GoneView({ rk, entry }: { rk: RedisKeys; entry: KeyEntry }) {
    const endedAt = entry.readAt + (entry.ttl ?? 0) * 1000;
    const ago = Math.max(1, Math.round((rk.now - endedAt) / 1000));
    return (
        <div className="flex flex-col items-start px-1 py-6" data-gone>
            <p className="text-[14px] font-medium" style={{ color: g.text }}>
                This key is gone
            </p>
            <p className="mt-1.5 max-w-[52ch] text-[13px] leading-[1.6]" style={{ color: g.mute }}>
                The walk read it at <span title={clockUtc(entry.readAt)}>{clock(entry.readAt)}</span> with {lifetimeShort(entry.ttl ?? 0)} left. Its lifetime ran out {ago < 60 ? `${ago} s` : `${Math.round(ago / 60)} min`} ago, and Redis removed it. The tree keeps it in grey until the next walk.
            </p>
        </div>
    );
}

/** A footer for big keys: what is shown of the whole, and Load more. */
function PageFooter({ shown, total, unit, onMore }: { shown: number; total: number; unit: string; onMore: () => void }) {
    if (total <= shown) return null;
    return (
        <div className="flex items-center gap-3 px-1 py-3 text-[12.5px]" style={{ color: g.mute }}>
            <span className="tabular-nums">
                {fmt.int(shown)} of {fmt.int(total)} {unit}
            </span>
            <Button tone="ghost" size="sm" onClick={onMore}>
                Load more
            </Button>
        </div>
    );
}

const rowHeight = (density: Density) => (density === "calm" ? "min-h-[34px]" : "min-h-[28px]");
const editTint = (edit: Edit | undefined) => (!edit ? undefined : edit.op === "hdel" || edit.op === "srem" || edit.op === "zrem" ? g.deleted : (edit.op === "hset" && edit.was === null) || edit.op === "sadd" || (edit.op === "zadd" && edit.was === null) ? g.added : g.changed);

/** A text box for one value, in place: Return keeps the edit for cmd-S, Escape leaves. */
function InlineInput({ initial, onDone, label, className = "" }: { initial: string; onDone: (value: string | null) => void; label: string; className?: string }) {
    const [text, setText] = useState(initial);
    const done = useRef(false);
    const finish = (value: string | null) => {
        if (done.current) return;
        done.current = true;
        onDone(value);
    };
    return (
        <input
            autoFocus
            aria-label={label}
            value={text}
            spellCheck={false}
            onFocus={(event) => event.currentTarget.select()}
            onChange={(event) => setText(event.target.value)}
            onKeyDown={(event) => {
                if (event.key === "Enter") finish(text);
                if (event.key === "Escape") {
                    event.stopPropagation();
                    finish(null);
                }
            }}
            onBlur={() => finish(text)}
            className={`${mono} h-7 min-w-0 flex-1 rounded-[7px] px-2 text-[12.5px] outline-none ${className}`}
            style={{ background: "rgba(232,196,104,0.12)", color: g.text, boxShadow: "inset 0 0 0 1px rgba(232,196,104,0.45)" }}
        />
    );
}

/** A value of one line that opens in full on click: JSON formatted, long text wrapped. */
function ValueText({ text, open }: { text: string; open: boolean }) {
    const json = useMemo(() => (open ? parseJson(text) : null), [open, text]);
    if (open && json !== null) return <JsonCode value={json} className="py-1.5" />;
    return (
        <span className={`${mono} block text-[12.5px] ${open ? "whitespace-pre-wrap break-all py-1.5" : "truncate"}`} style={{ color: g.text }}>
            {text}
        </span>
    );
}

// Hash: a grid of field and value, with a filter on the field --------------------------------------------------------

function HashView({ rk, entry, value, edits, density }: { rk: RedisKeys; entry: KeyEntry; value: Extract<RedisValue, { type: "hash" }>; edits: Edit[]; density: Density }) {
    const [filter, setFilter] = useState("");
    const [open, setOpen] = useState<string | null>(null);
    const [editing, setEditing] = useState<string | null>(rk.opening.editField && rk.editsOn ? rk.opening.editField : null);
    const [adding, setAdding] = useState(false);
    const added = edits.filter((edit): edit is Extract<Edit, { op: "hset" }> => edit.op === "hset" && edit.was === null && !value.fields.some(([field]) => field === edit.field));
    const rows: [string, string][] = [...value.fields, ...added.map((edit): [string, string] => [edit.field, edit.value])];
    const shown = rows.filter(([field]) => field.toLowerCase().includes(filter.trim().toLowerCase()));
    const fieldWidth = density === "calm" ? "w-[34%] max-w-[220px]" : "w-[28%] max-w-[190px]";
    return (
        <div data-view="hash">
            <div className="mb-2 flex items-center gap-3">
                <Field value={filter} onChange={(event) => setFilter(event.target.value)} placeholder="Filter fields" aria-label="Filter fields" className="w-[220px]" inputClassName="text-[12.5px]" />
                <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    {filter ? `${shown.length} of ${fmt.int(value.total)} fields` : `${fmt.int(value.total)} fields`}
                </span>
            </div>
            <div role="table" aria-label="Fields">
                {shown.map(([field, text]) => {
                    const edit = edits.find((item) => (item.op === "hset" || item.op === "hdel") && item.field === field);
                    const deleted = edit?.op === "hdel";
                    const shownValue = edit?.op === "hset" ? edit.value : text;
                    const isOpen = open === field;
                    return (
                        <div key={field} role="row" className={`group flex items-start gap-3 rounded-[8px] px-2.5 transition-colors duration-100 hover:bg-[var(--tint)] ${rowHeight(density)}`} style={{ background: editTint(edit) }}>
                            <span role="cell" className={`${mono} ${fieldWidth} shrink-0 truncate pt-[7px] text-[12.5px] ${deleted ? "line-through" : ""}`} style={{ color: g.soft }} title={field}>
                                {field}
                            </span>
                            <span role="cell" className={`min-w-0 flex-1 ${deleted ? "line-through decoration-[rgba(229,133,123,0.7)]" : ""}`}>
                                {editing === field ? (
                                    <span className="flex py-[3px]">
                                        <InlineInput
                                            label={`Value of ${field}`}
                                            initial={shownValue}
                                            onDone={(next) => {
                                                setEditing(null);
                                                if (next !== null) rk.stage({ key: entry.name, op: "hset", field, value: next, was: value.fields.find(([name]) => name === field)?.[1] ?? null });
                                            }}
                                        />
                                    </span>
                                ) : (
                                    <button type="button" onClick={() => (rk.editsOn && !deleted ? setEditing(field) : setOpen(isOpen ? null : field))} className="block w-full min-w-0 pt-[7px] text-left" title={rk.editsOn ? "Change the value" : "Open the value in full"}>
                                        <ValueText text={shownValue} open={isOpen} />
                                    </button>
                                )}
                            </span>
                            {rk.editsOn && editing !== field ? (
                                <span className="flex shrink-0 items-center pt-[3px] opacity-0 transition-opacity duration-100 group-focus-within:opacity-100 group-hover:opacity-100">
                                    {edit ? (
                                        <IconButton label={`Take back the change of ${field}`} icon={Undo2} size={26} onClick={() => rk.unstage(edit.id)} />
                                    ) : (
                                        <IconButton label={`Remove the field ${field}`} icon={Trash2} size={26} onClick={() => rk.stage({ key: entry.name, op: "hdel", field, was: text })} />
                                    )}
                                </span>
                            ) : null}
                        </div>
                    );
                })}
            </div>
            {rk.editsOn ? adding ? <AddRow labels={["Field", "Value"]} onDone={(pair) => (setAdding(false), pair && rk.stage({ key: entry.name, op: "hset", field: pair[0], value: pair[1], was: null }))} /> : <AddButton onClick={() => setAdding(true)}>Add a field</AddButton> : null}
        </div>
    );
}

function AddButton({ children, onClick }: { children: React.ReactNode; onClick: () => void }) {
    return (
        <button type="button" onClick={onClick} className="mt-1 flex h-8 items-center gap-2 rounded-[8px] px-2.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: g.soft }}>
            <Plus size={14} strokeWidth={stroke} aria-hidden />
            {children}
        </button>
    );
}

function AddRow({ labels, onDone, numeric }: { labels: [string, string]; onDone: (pair: [string, string] | null) => void; numeric?: boolean }) {
    const [a, setA] = useState("");
    const [b, setB] = useState("");
    const valid = a.trim() !== "" && (!numeric || (b.trim() !== "" && Number.isFinite(Number(b))));
    const input = `${mono} h-7 min-w-0 rounded-[7px] px-2 text-[12.5px] outline-none`;
    return (
        <form
            className="mt-1 flex items-center gap-2 rounded-[8px] px-2.5 py-1"
            style={{ background: g.added }}
            onSubmit={(event) => {
                event.preventDefault();
                if (valid) onDone([a.trim(), b]);
            }}
            onKeyDown={(event) => {
                if (event.key === "Escape") {
                    event.stopPropagation();
                    onDone(null);
                }
            }}
        >
            <input autoFocus aria-label={labels[0]} placeholder={labels[0]} value={a} onChange={(event) => setA(event.target.value)} className={`${input} w-[34%] max-w-[220px]`} style={{ background: "rgba(255,255,255,0.06)", color: g.text }} />
            <input aria-label={labels[1]} placeholder={labels[1]} value={b} onChange={(event) => setB(event.target.value)} className={`${input} flex-1`} style={{ background: "rgba(255,255,255,0.06)", color: g.text }} />
            <Button type="submit" size="sm" tone="quiet" disabled={!valid}>
                Add
            </Button>
            <IconButton label="Cancel" icon={X} size={26} onClick={() => onDone(null)} />
        </form>
    );
}

// List: position and value, from the start or the end --------------------------------------------------------------------

function ListView({ rk, entry, value, edits, density }: { rk: RedisKeys; entry: KeyEntry; value: Extract<RedisValue, { type: "list" }>; edits: Edit[]; density: Density }) {
    const [from, setFrom] = useState<"start" | "end">("start");
    const [open, setOpen] = useState<number | null>(null);
    const [editing, setEditing] = useState<number | null>(null);
    // From the end reads LRANGE -200 -1: the last items, newest pushed last.
    const indexes = useMemo(() => {
        const count = value.items.length;
        return from === "start" ? Array.from({ length: count }, (_, i) => i) : Array.from({ length: count }, (_, i) => value.total - 1 - i);
    }, [from, value.items.length, value.total]);
    const itemAt = (index: number) => {
        if (index < value.items.length) return value.items[index];
        // The tail of a list the engine has not read from the start: made the same way as the rest.
        const offset = value.total - 1 - index;
        return value.items[offset % value.items.length];
    };
    return (
        <div data-view="list">
            <div className="mb-2 flex items-center gap-3">
                <Segmented
                    label="Read the list from"
                    size="sm"
                    value={from}
                    onChange={(next) => setFrom(next)}
                    options={[
                        { id: "start", label: "From the start" },
                        { id: "end", label: "From the end" },
                    ]}
                />
                <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    {fmt.int(value.total)} items
                </span>
            </div>
            <div role="table" aria-label="Items">
                {indexes.map((index) => {
                    const text = itemAt(index);
                    const edit = edits.find((item): item is Extract<Edit, { op: "lset" }> => item.op === "lset" && item.index === index);
                    const isOpen = open === index;
                    return (
                        <div key={index} role="row" className={`flex items-start gap-3 rounded-[8px] px-2.5 transition-colors duration-100 hover:bg-[var(--tint)] ${rowHeight(density)}`} style={{ background: editTint(edit) }}>
                            <span role="cell" className="w-12 shrink-0 pt-[7px] text-right text-[12px] tabular-nums" style={{ color: g.faint }} title={from === "end" ? `Index ${index}, or ${index - value.total} from the end` : `Index ${index}`}>
                                {from === "start" ? index : index - value.total}
                            </span>
                            <span role="cell" className="min-w-0 flex-1">
                                {editing === index ? (
                                    <span className="flex py-[3px]">
                                        <InlineInput label={`Item ${index}`} initial={edit?.value ?? text} onDone={(next) => (setEditing(null), next !== null && rk.stage({ key: entry.name, op: "lset", index, value: next, was: text }))} />
                                    </span>
                                ) : (
                                    <button type="button" onClick={() => (rk.editsOn ? setEditing(index) : setOpen(isOpen ? null : index))} className="block w-full min-w-0 pt-[7px] text-left">
                                        <ValueText text={edit?.value ?? text} open={isOpen} />
                                    </button>
                                )}
                            </span>
                        </div>
                    );
                })}
            </div>
            <PageFooter shown={loadedOf(value)} total={totalOf(value)} unit="items" onMore={() => rk.loadMore(entry)} />
        </div>
    );
}

// Set: one column of members ----------------------------------------------------------------------------------------------

function SetView({ rk, entry, value, edits, density }: { rk: RedisKeys; entry: KeyEntry; value: Extract<RedisValue, { type: "set" }>; edits: Edit[]; density: Density }) {
    const [adding, setAdding] = useState(false);
    const added = edits.filter((edit): edit is Extract<Edit, { op: "sadd" }> => edit.op === "sadd").map((edit) => edit.member);
    return (
        <div data-view="set">
            <div className="mb-2 flex items-center gap-3">
                <span className="text-[12.5px]" style={{ color: g.mute }}>
                    In no order: a set keeps none
                </span>
                <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    {fmt.int(value.total)} members
                </span>
            </div>
            <div role="list" aria-label="Members">
                {[...added, ...value.members].map((member) => {
                    const edit = edits.find((item) => (item.op === "sadd" || item.op === "srem") && item.member === member);
                    return (
                        <div key={member} role="listitem" className={`group flex items-center gap-3 rounded-[8px] px-2.5 transition-colors duration-100 hover:bg-[var(--tint)] ${rowHeight(density)}`} style={{ background: editTint(edit) }}>
                            <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px] ${edit?.op === "srem" ? "line-through decoration-[rgba(229,133,123,0.7)]" : ""}`} style={{ color: g.text }}>
                                {member}
                            </span>
                            {rk.editsOn ? (
                                <span className="opacity-0 transition-opacity duration-100 group-focus-within:opacity-100 group-hover:opacity-100">
                                    {edit ? <IconButton label={`Take back the change of ${member}`} icon={Undo2} size={26} onClick={() => rk.unstage(edit.id)} /> : <IconButton label={`Remove ${member}`} icon={Trash2} size={26} onClick={() => rk.stage({ key: entry.name, op: "srem", member })} />}
                                </span>
                            ) : null}
                        </div>
                    );
                })}
            </div>
            {rk.editsOn ? adding ? <SingleAdd label="Member" onDone={(member) => (setAdding(false), member && rk.stage({ key: entry.name, op: "sadd", member }))} /> : <AddButton onClick={() => setAdding(true)}>Add a member</AddButton> : null}
            <PageFooter shown={loadedOf(value)} total={totalOf(value)} unit="members" onMore={() => rk.loadMore(entry)} />
        </div>
    );
}

function SingleAdd({ label, onDone }: { label: string; onDone: (value: string | null) => void }) {
    const [text, setText] = useState("");
    return (
        <form className="mt-1 flex items-center gap-2 rounded-[8px] px-2.5 py-1" style={{ background: g.added }} onSubmit={(event) => (event.preventDefault(), text.trim() && onDone(text.trim()))}>
            <input autoFocus aria-label={label} placeholder={label} value={text} onChange={(event) => setText(event.target.value)} onKeyDown={(event) => event.key === "Escape" && (event.stopPropagation(), onDone(null))} className={`${mono} h-7 min-w-0 flex-1 rounded-[7px] px-2 text-[12.5px] outline-none`} style={{ background: "rgba(255,255,255,0.06)", color: g.text }} />
            <Button type="submit" size="sm" tone="quiet" disabled={!text.trim()}>
                Add
            </Button>
            <IconButton label="Cancel" icon={X} size={26} onClick={() => onDone(null)} />
        </form>
    );
}

// Sorted set: member and score, sorted by score, either way -------------------------------------------------------------

function ZsetView({ rk, entry, value, edits, density }: { rk: RedisKeys; entry: KeyEntry; value: Extract<RedisValue, { type: "zset" }>; edits: Edit[]; density: Density }) {
    const [order, setOrder] = useState<"high" | "low">("high");
    const [editing, setEditing] = useState<string | null>(null);
    const [adding, setAdding] = useState(false);
    const added = edits.filter((edit): edit is Extract<Edit, { op: "zadd" }> => edit.op === "zadd" && edit.was === null).map((edit): [string, number] => [edit.member, edit.score]);
    const members = useMemo(() => {
        const list = [...value.members, ...added].map(([member, score]): [string, number] => {
            const edit = edits.find((item): item is Extract<Edit, { op: "zadd" }> => item.op === "zadd" && item.member === member);
            return [member, edit ? edit.score : score];
        });
        return list.sort((a, b) => (order === "high" ? b[1] - a[1] : a[1] - b[1]));
    }, [value.members, added, edits, order]);
    const times = members.length > 0 && members.every(([, score]) => scoreIsTime(score));
    const max = Math.max(1, ...members.map(([, score]) => score));
    const min = Math.min(...members.map(([, score]) => score));
    return (
        <div data-view="zset">
            <div className="mb-2 flex items-center gap-3">
                <Segmented
                    label="Order by score"
                    size="sm"
                    value={order}
                    onChange={(next) => setOrder(next)}
                    options={[
                        { id: "high", label: times ? "Newest first" : "Highest first" },
                        { id: "low", label: times ? "Oldest first" : "Lowest first" },
                    ]}
                />
                <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    {fmt.int(value.total)} members
                </span>
            </div>
            <div role="table" aria-label="Members by score">
                {members.map(([member, score], index) => {
                    const edit = edits.find((item) => (item.op === "zadd" || item.op === "zrem") && item.member === member);
                    const rank = order === "high" ? index + 1 : value.total - index;
                    const share = times ? (score - min) / Math.max(1, max - min) : score / max;
                    return (
                        <div key={member} role="row" className={`group flex items-center gap-3 rounded-[8px] px-2.5 transition-colors duration-100 hover:bg-[var(--tint)] ${rowHeight(density)}`} style={{ background: editTint(edit) }}>
                            <span role="cell" className="w-7 shrink-0 text-right text-[12px] tabular-nums" style={{ color: g.faint }}>
                                {rank}
                            </span>
                            <span role="cell" className={`${mono} w-[30%] min-w-0 shrink-0 truncate text-[12.5px] ${edit?.op === "zrem" ? "line-through decoration-[rgba(229,133,123,0.7)]" : ""}`} style={{ color: g.text }}>
                                {member}
                            </span>
                            <span role="cell" className="flex min-w-0 flex-1 items-center gap-3">
                                {times ? null : (
                                    <span className="h-[5px] min-w-0 flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.05)" }}>
                                        <span className="block h-full rounded-full" style={{ width: `${Math.max(1.5, share * 100)}%`, background: index === 0 && order === "high" ? typeColor.zset : tint(typeColor.zset, 0.55) }} />
                                    </span>
                                )}
                                {editing === member ? (
                                    <span className="flex w-[120px] shrink-0">
                                        <InlineInput label={`Score of ${member}`} initial={String(score)} onDone={(next) => (setEditing(null), next !== null && Number.isFinite(Number(next)) && rk.stage({ key: entry.name, op: "zadd", member, score: Number(next), was: value.members.find(([name]) => name === member)?.[1] ?? null }))} />
                                    </span>
                                ) : (
                                    <button type="button" disabled={!rk.editsOn} onClick={() => setEditing(member)} className={`shrink-0 rounded-[6px] px-1 text-right text-[12.5px] tabular-nums enabled:hover:bg-[var(--tint)] ${times ? "ml-auto" : "w-[92px]"}`} style={{ color: g.soft }} title={times ? `${fmt.utc(new Date(score).toISOString())}, score ${score}` : rk.editsOn ? "Change the score" : undefined}>
                                        {times ? `${fmt.local(new Date(score).toISOString())}` : fmt.int(score)}
                                    </button>
                                )}
                            </span>
                            {rk.editsOn ? (
                                <span className="shrink-0 opacity-0 transition-opacity duration-100 group-focus-within:opacity-100 group-hover:opacity-100">
                                    {edit ? <IconButton label={`Take back the change of ${member}`} icon={Undo2} size={26} onClick={() => rk.unstage(edit.id)} /> : <IconButton label={`Remove ${member}`} icon={Trash2} size={26} onClick={() => rk.stage({ key: entry.name, op: "zrem", member, was: score })} />}
                                </span>
                            ) : null}
                        </div>
                    );
                })}
            </div>
            {rk.editsOn ? adding ? <AddRow numeric labels={["Member", "Score"]} onDone={(pair) => (setAdding(false), pair && rk.stage({ key: entry.name, op: "zadd", member: pair[0], score: Number(pair[1]), was: null }))} /> : <AddButton onClick={() => setAdding(true)}>Add a member</AddButton> : null}
            <PageFooter shown={loadedOf(value)} total={totalOf(value)} unit="members" onMore={() => rk.loadMore(entry)} />
        </div>
    );
}

// Stream: the newest entries first, and the consumer groups -------------------------------------------------------------

const ago = (ms: number) => {
    const seconds = Math.max(0, Math.round(ms / 1000));
    return seconds < 5 ? "just now" : seconds < 60 ? `${seconds} s ago` : seconds < 3600 ? `${Math.round(seconds / 60)} min ago` : `${Math.round(seconds / 3600)} h ago`;
};

function StreamView({ rk, entry, value, density }: { rk: RedisKeys; entry: KeyEntry; value: Extract<RedisValue, { type: "stream" }>; density: Density }) {
    const [open, setOpen] = useState<string | null>(null);
    const newest = value.entries.length ? entryTime(value.entries[0].id) : 0;
    // Entries that all carry the same fields read best as columns; a stream of mixed events keeps its pairs.
    const names = (fields: [string, string][]) => fields.map(([field]) => field).join(" ");
    const columns = value.entries.length && value.entries.every((item) => names(item.fields) === names(value.entries[0].fields)) ? value.entries[0].fields.map(([field]) => field) : null;
    const wide = (field: string) => (field.endsWith("_id") && field !== "activity_id" ? "flex-[1.6_1_0]" : "flex-1");
    return (
        <div data-view="stream">
            <section aria-label="Consumer groups" className="mb-5">
                <div className="mb-2 flex items-baseline gap-3">
                    <h3 className="text-[13px] font-medium" style={{ color: g.text }}>
                        Consumer groups
                    </h3>
                    <span className="text-[12px]" style={{ color: g.mute }}>
                        {value.groups.length ? "How far each one has read, and what it has not confirmed" : ""}
                    </span>
                </div>
                {value.groups.length ? (
                    <div className={density === "calm" ? "grid gap-2 [grid-template-columns:repeat(auto-fill,minmax(240px,1fr))]" : "space-y-0.5"}>
                        {value.groups.map((group) => {
                            const behind = group.lag > 1000;
                            const tone = behind ? g.apricot : group.lag > 0 ? g.text : g.green;
                            const delivered = entryTime(group.lastDelivered);
                            return density === "calm" ? (
                                <div key={group.name} className="rounded-[10px] px-3.5 py-3" style={{ background: behind ? "rgba(242,166,90,0.08)" : "rgba(255,255,255,0.035)", boxShadow: behind ? "inset 0 0 0 1px rgba(242,166,90,0.25)" : undefined }} data-group={group.name}>
                                    <div className="flex items-center gap-2">
                                        <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`} style={{ color: g.text }}>
                                            {group.name}
                                        </span>
                                        <span className="text-[12px]" style={{ color: g.mute }}>
                                            {group.consumers} {group.consumers === 1 ? "consumer" : "consumers"}
                                        </span>
                                    </div>
                                    <p className="mt-2 text-[13px] tabular-nums" style={{ color: tone }}>
                                        {group.lag === 0 ? "Up to date" : `${fmt.int(group.lag)} entries behind`}
                                    </p>
                                    <p className="mt-0.5 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                        {group.pending ? `${fmt.int(group.pending)} not confirmed` : "All confirmed"}
                                    </p>
                                    <p className="text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                        Last read {ago(newest - delivered)}
                                    </p>
                                </div>
                            ) : (
                                <div key={group.name} className="flex h-7 items-center gap-3 rounded-[7px] px-2.5 text-[12.5px]" style={{ background: behind ? "rgba(242,166,90,0.08)" : undefined }} data-group={group.name}>
                                    <span className={`${mono} w-[150px] shrink-0 truncate`} style={{ color: g.text }}>
                                        {group.name}
                                    </span>
                                    <span className="w-[90px] shrink-0" style={{ color: g.mute }}>
                                        {group.consumers} {group.consumers === 1 ? "consumer" : "consumers"}
                                    </span>
                                    <span className="w-[140px] shrink-0 tabular-nums" style={{ color: tone }}>
                                        {group.lag === 0 ? "Up to date" : `${fmt.int(group.lag)} behind`}
                                    </span>
                                    <span className="min-w-0 flex-1 truncate tabular-nums" style={{ color: g.mute }}>
                                        {group.pending ? `${fmt.int(group.pending)} not confirmed` : "All confirmed"}, last read {ago(newest - delivered)}
                                    </span>
                                </div>
                            );
                        })}
                    </div>
                ) : (
                    <p className="text-[12.5px]" style={{ color: g.mute }}>
                        None. BullMQ reads this stream with XREAD, without a group.
                    </p>
                )}
            </section>
            <div className="mb-1.5 flex items-baseline gap-3">
                <h3 className="text-[13px] font-medium" style={{ color: g.text }}>
                    Newest entries
                </h3>
                <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    {fmt.int(value.total)} entries
                </span>
            </div>
            <div aria-label="Entries, newest first">
                {columns ? (
                    <div aria-hidden className="flex h-7 items-center gap-3 px-2.5 text-[12px]" style={{ color: g.mute }}>
                        <span className="w-[64px] shrink-0">
                            Time
                        </span>
                        {columns.map((field) => (
                            <span key={field} className={`${mono} min-w-0 truncate ${wide(field)}`}>
                                {field}
                            </span>
                        ))}
                    </div>
                ) : null}
                {value.entries.map((item) => {
                    const time = entryTime(item.id);
                    const isOpen = open === item.id;
                    return (
                        <button key={item.id} type="button" onClick={() => setOpen(isOpen ? null : item.id)} aria-expanded={isOpen} className={`flex w-full items-start gap-3 rounded-[8px] px-2.5 text-left transition-colors duration-100 hover:bg-[var(--tint)] ${rowHeight(density)}`} style={{ background: isOpen ? "rgba(255,255,255,0.05)" : undefined }}>
                            <span className="w-[64px] shrink-0 pt-[7px] text-[12.5px] tabular-nums" style={{ color: g.soft }} title={`${clockUtc(time)}, id ${item.id}`}>
                                {clock(time)}
                            </span>
                            <span className={`min-w-0 flex-1 pt-[7px] ${mono} text-[12.5px] ${isOpen ? "pb-2" : "truncate"}`}>
                                {isOpen ? (
                                    <span className="grid gap-x-4 gap-y-1" style={{ gridTemplateColumns: "max-content minmax(0,1fr)" }}>
                                        <span style={{ color: g.mute }}>id</span>
                                        <span style={{ color: g.soft }}>{item.id}</span>
                                        {item.fields.map(([field, text]) => (
                                            <Fragment key={field}>
                                                <span style={{ color: g.mute }}>{field}</span>
                                                <span className="break-all" style={{ color: g.text }}>
                                                    {text}
                                                </span>
                                            </Fragment>
                                        ))}
                                    </span>
                                ) : columns ? (
                                    <span className="flex min-w-0 gap-3">
                                        {item.fields.map(([field, text], index) => (
                                            <span key={field} className={`min-w-0 truncate ${wide(field)}`} style={{ color: index === 0 ? g.text : g.soft }}>
                                                {text}
                                            </span>
                                        ))}
                                    </span>
                                ) : (
                                    item.fields.map(([field, text], index) => (
                                        <Fragment key={field}>
                                            {index ? <span className="inline-block w-3" /> : null}
                                            <span style={{ color: g.mute }}>{field} </span>
                                            <span style={{ color: index === 0 ? g.text : g.soft }}>{text}</span>
                                        </Fragment>
                                    ))
                                )}
                            </span>
                        </button>
                    );
                })}
            </div>
            <PageFooter shown={loadedOf(value)} total={totalOf(value)} unit="entries" onMore={() => rk.loadMore(entry)} />
        </div>
    );
}

// JSON: a tree that folds and opens --------------------------------------------------------------------------------------

const jsonColor = { key: g.soft, string: hues[1], number: hues[2], literal: hues[3], punct: g.mute };

/** A JSON value, formatted and colored. */
export function JsonCode({ value, className = "" }: { value: unknown; className?: string }) {
    const text = JSON.stringify(value, null, 2) ?? "";
    const parts: React.ReactNode[] = [];
    const pattern = /("(?:\\.|[^"\\])*")(\s*:)?|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|\b(true|false|null)\b|([{}[\],])/g;
    let last = 0;
    let match: RegExpExecArray | null;
    let i = 0;
    while ((match = pattern.exec(text))) {
        if (match.index > last) parts.push(text.slice(last, match.index));
        const [whole, str, colon, num, lit] = match;
        const color = str ? (colon ? jsonColor.key : jsonColor.string) : num ? jsonColor.number : lit ? jsonColor.literal : jsonColor.punct;
        parts.push(
            <span key={i++} style={{ color }}>
                {colon ? str : whole}
            </span>,
        );
        if (colon) parts.push(<span key={i++} style={{ color: jsonColor.punct }}>{colon}</span>);
        last = match.index + whole.length;
    }
    parts.push(text.slice(last));
    return <pre className={`${mono} whitespace-pre-wrap break-words text-[12.5px] leading-[20px] ${className}`}>{parts}</pre>;
}

function preview(value: unknown): string {
    if (Array.isArray(value)) return `[${value.length} ${value.length === 1 ? "item" : "items"}]`;
    if (value && typeof value === "object") {
        const entries = Object.entries(value as Record<string, unknown>);
        const inner = entries
            .slice(0, 3)
            .map(([key, item]) => `${key}: ${item && typeof item === "object" ? (Array.isArray(item) ? "[…]" : "{…}") : JSON.stringify(item)}`)
            .join(", ");
        return `{ ${inner}${entries.length > 3 ? ", …" : ""} }`;
    }
    return JSON.stringify(value) ?? "";
}

function Scalar({ value }: { value: unknown }) {
    const color = typeof value === "string" ? jsonColor.string : typeof value === "number" ? jsonColor.number : jsonColor.literal;
    return <span style={{ color }}>{typeof value === "number" ? value : JSON.stringify(value)}</span>;
}

function JsonNode({ name, value, depth, path, open, toggle, density }: { name: string | null; value: unknown; depth: number; path: string; open: Set<string>; toggle: (path: string) => void; density: Density }) {
    const branch = value !== null && typeof value === "object";
    const isOpen = open.has(path);
    const pad = 8 + depth * 18;
    const row = `flex w-full items-center gap-1.5 rounded-[7px] pr-2 text-left ${mono} text-[12.5px] ${density === "calm" ? "h-[28px]" : "h-[24px]"}`;
    if (!branch)
        return (
            <div className={row} style={{ paddingLeft: pad + 18 }} role="treeitem">
                {name !== null ? (
                    <span className="shrink-0" style={{ color: jsonColor.key }}>
                        {name}
                        <span style={{ color: jsonColor.punct }}>:</span>
                    </span>
                ) : null}
                <span className="min-w-0 truncate">
                    <Scalar value={value} />
                </span>
            </div>
        );
    const entries = Array.isArray(value) ? value.map((item, index) => [String(index), item] as const) : Object.entries(value as Record<string, unknown>);
    return (
        <div role="treeitem" aria-expanded={isOpen}>
            <button type="button" onClick={() => toggle(path)} className={`${row} transition-colors duration-100 hover:bg-[var(--tint)]`} style={{ paddingLeft: pad }}>
                <ChevronRight size={13} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${isOpen ? "rotate-90" : ""}`} style={{ color: g.mute }} aria-hidden />
                {name !== null ? (
                    <span className="shrink-0" style={{ color: jsonColor.key }}>
                        {name}
                        <span style={{ color: jsonColor.punct }}>:</span>
                    </span>
                ) : (
                    <span style={{ color: g.mute }}>$</span>
                )}
                <span className="min-w-0 truncate" style={{ color: g.mute }}>
                    {isOpen ? (Array.isArray(value) ? `[${entries.length}]` : `{${entries.length}}`) : preview(value)}
                </span>
            </button>
            {isOpen ? (
                <div role="group">
                    {entries.map(([key, item]) => (
                        <JsonNode key={key} name={key} value={item} depth={depth + 1} path={`${path}.${key}`} open={open} toggle={toggle} density={density} />
                    ))}
                </div>
            ) : null}
        </div>
    );
}

/** RedisJSON: a tree that folds and opens. It opens on the first two levels. */
export function JsonView({ value, density = "calm" }: { value: unknown; density?: Density }) {
    const initial = useMemo(() => {
        const set = new Set(["$"]);
        if (value && typeof value === "object") for (const [key, item] of Object.entries(value as Record<string, unknown>)) if (Array.isArray(item)) set.add(`$.${key}`);
        return set;
    }, [value]);
    const [open, setOpen] = useState(initial);
    const toggle = (path: string) =>
        setOpen((set) => {
            const next = new Set(set);
            if (next.has(path)) next.delete(path);
            else next.add(path);
            return next;
        });
    const everyPath = useMemo(() => {
        const paths: string[] = [];
        const walk = (item: unknown, path: string) => {
            if (item && typeof item === "object") {
                paths.push(path);
                for (const [key, child] of Array.isArray(item) ? item.map((child, index) => [String(index), child] as const) : Object.entries(item as Record<string, unknown>)) walk(child, `${path}.${key}`);
            }
        };
        walk(value, "$");
        return paths;
    }, [value]);
    return (
        <div data-view="json">
            <div className="mb-2 flex items-center gap-1">
                <Button tone="ghost" size="sm" onClick={() => setOpen(new Set(everyPath))}>
                    Open all
                </Button>
                <Button tone="ghost" size="sm" onClick={() => setOpen(new Set(["$"]))}>
                    Fold all
                </Button>
                <span className="ml-auto text-[12.5px]" style={{ color: g.mute }}>
                    Read with JSON.GET
                </span>
            </div>
            <div role="tree" aria-label="JSON">
                <JsonNode name={null} value={value} depth={0} path="$" open={open} toggle={toggle} density={density} />
            </div>
        </div>
    );
}

// String: text, JSON, a number, bytes, an image, and "View as" ------------------------------------------------------------

function detected(value: Extract<RedisValue, { type: "string" }>): ViewAs {
    return value.encoding === "json" ? "json" : value.encoding === "png" ? "image" : value.encoding === "gzip" || value.encoding === "msgpack" ? "hex" : "text";
}

function StringView({ rk, entry, value, edits, density }: { rk: RedisKeys; entry: KeyEntry; value: Extract<RedisValue, { type: "string" }>; edits: Edit[]; density: Density }) {
    const [as, setAs] = useState<ViewAs>(rk.opening.viewAs ?? "auto");
    const [rows, setRows] = useState(64);
    const [editing, setEditing] = useState(false);
    const shown: ViewAs = as === "auto" ? detected(value) : as;
    const pendingSet = edits.find((edit): edit is Extract<Edit, { op: "set" }> => edit.op === "set");
    const text = pendingSet?.value ?? value.text;
    const isBytes = value.encoding === "gzip" || value.encoding === "png" || value.encoding === "msgpack";
    const bytes = useMemo(() => (isBytes ? bytesOf(entry.name, value.text, value.bytes, rows * 16) : [...new TextEncoder().encode(text)]), [isBytes, entry.name, value.text, value.bytes, rows, text]);
    const first = bytes.slice(0, 2).map(hex2).join(" ");

    let body: React.ReactNode;
    if (editing) {
        body = <StringEditor initial={text} onDone={(next) => (setEditing(false), next !== null && rk.stage({ key: entry.name, op: "set", value: next, was: value.text }))} />;
    } else if (shown === "hex") {
        body = <HexDump bytes={bytes} total={isBytes ? value.bytes : bytes.length} onMore={() => setRows((count) => count + 64)} />;
    } else if (shown === "image") {
        body =
            value.encoding === "png" ? (
                <figure className="flex flex-col items-start" data-view="image">
                    <div className="overflow-hidden rounded-[10px]" style={{ background: "rgba(255,255,255,0.035)", boxShadow: `0 0 0 1px ${g.line}` }}>
                        {/* The fake Redis holds no real bytes: the picture is the bucket's own cover, the same one the app renders from. */}
                        {/* eslint-disable-next-line @next/next/no-img-element */}
                        <img src={previewAssets.cover} width={1200} height={630} alt="The Open Graph picture of the fight Office 10k a day" className="block aspect-[1200/630] w-full max-w-[560px] object-cover" />
                    </div>
                    <figcaption className="mt-2 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                        PNG, 1,200 by 630 pixels, {fmt.bytes(value.bytes)}
                    </figcaption>
                </figure>
            ) : (
                <Refused text={cannotRead("image", first)} />
            );
    } else if (shown === "gzip") {
        body = value.decoded ? (
            <div data-view="decoded">
                <p className="mb-2 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    Opened from {fmt.int(value.bytes)} bytes of gzip
                </p>
                <JsonCode value={parseJson(value.decoded) ?? value.decoded} className="rounded-[10px] px-3.5 py-3" />
            </div>
        ) : (
            <Refused text={cannotRead("gzip", first)} />
        );
    } else if (shown === "json") {
        const json = parseJson(text);
        body = json !== null ? <JsonCode value={json} className="rounded-[10px] px-3.5 py-3" /> : <Refused text={`This value is not JSON. It starts with ${JSON.stringify(text.slice(0, 12))}.`} />;
    } else if (shown === "text") {
        if (value.encoding === "number" && !pendingSet)
            body = (
                <div data-view="number">
                    <p className="text-[34px] font-medium leading-none tracking-[-0.02em] tabular-nums" style={{ color: g.text }}>
                        {Number(text).toLocaleString("en-US")}
                    </p>
                    <p className="mt-2 text-[12.5px]" style={{ color: g.mute }}>
                        A whole number. INCR and DECR change it in one step.
                    </p>
                </div>
            );
        else body = <pre className={`${mono} whitespace-pre-wrap break-all rounded-[10px] px-3.5 py-3 text-[12.5px] leading-[20px]`} style={{ color: g.text, background: pendingSet ? g.changed : "rgba(255,255,255,0.035)" }}>{isBytes ? bytes.map(printable).join("") : text}</pre>;
    } else {
        body = <Refused text={cannotRead(shown, first)} />;
    }

    return (
        <div data-view="string">
            <div className="mb-3 flex items-center gap-2">
                <span className="text-[12.5px]" style={{ color: g.mute }}>
                    View as
                </span>
                <MenuTrigger
                    label="View as"
                    initialOpen={rk.opening.viewAsMenu}
                    width={232}
                    className="h-7 px-2 text-[12.5px]"
                    menu={(close) => (
                        <>
                            {(["auto", "text", "json", "hex"] as ViewAs[]).map((option) => (
                                <MenuItem key={option} selected={as === option} hint={option === "auto" ? viewAsWord[detected(value)] : undefined} onClick={() => (setAs(option), close())}>
                                    {viewAsWord[option]}
                                </MenuItem>
                            ))}
                            <MenuLabel>Decode</MenuLabel>
                            {(["msgpack", "gzip", "brotli", "php", "java", "pickle", "image"] as ViewAs[]).map((option) => (
                                <MenuItem key={option} selected={as === option} onClick={() => (setAs(option), close())}>
                                    {viewAsWord[option]}
                                </MenuItem>
                            ))}
                        </>
                    )}
                >
                    <span style={{ color: g.text }}>{as === "auto" ? viewAsWord[detected(value)] : viewAsWord[as]}</span>
                    <ChevronDown size={12} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                </MenuTrigger>
                {value.encoding === "gzip" && shown !== "gzip" ? (
                    <button type="button" onClick={() => setAs("gzip")} className="rounded-md px-1.5 py-0.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: g.soft }}>
                        It starts with 1f 8b: open it as gzip
                    </button>
                ) : null}
                <span className="ml-auto flex items-center gap-2">
                    {rk.editsOn && !isBytes && !editing ? (
                        <Button tone="ghost" size="sm" onClick={() => setEditing(true)}>
                            Edit the value
                        </Button>
                    ) : null}
                    {pendingSet ? <Badge tone="orange">Waits for cmd-S</Badge> : null}
                </span>
            </div>
            <div className={density === "dense" ? "text-[12.5px]" : ""}>{body}</div>
        </div>
    );
}

function Refused({ text }: { text: string }) {
    return (
        <p className="rounded-[10px] px-3.5 py-3 text-[13px] leading-[1.55]" style={{ background: "rgba(255,255,255,0.035)", color: g.soft }}>
            {text}
        </p>
    );
}

function StringEditor({ initial, onDone }: { initial: string; onDone: (value: string | null) => void }) {
    const [text, setText] = useState(initial);
    return (
        <div>
            <textarea
                autoFocus
                aria-label="The value"
                value={text}
                spellCheck={false}
                onChange={(event) => setText(event.target.value)}
                onKeyDown={(event) => event.key === "Escape" && (event.stopPropagation(), onDone(null))}
                className={`${mono} block min-h-[160px] w-full resize-y rounded-[10px] px-3.5 py-3 text-[12.5px] leading-[20px] outline-none`}
                style={{ background: g.changed, color: g.text, boxShadow: "inset 0 0 0 1px rgba(232,196,104,0.4)" }}
            />
            <div className="mt-2 flex justify-end gap-2">
                <Button tone="ghost" size="sm" onClick={() => onDone(null)}>
                    Cancel
                </Button>
                <Button tone="quiet" size="sm" onClick={() => onDone(text)}>
                    Keep for cmd-S
                </Button>
            </div>
        </div>
    );
}

function HexDump({ bytes, total, onMore }: { bytes: number[]; total: number; onMore: () => void }) {
    const rows = Math.ceil(bytes.length / 16);
    return (
        <div data-view="hex">
            <div className={`${mono} overflow-x-auto rounded-[10px] px-3.5 py-3 text-[12.5px] leading-[20px]`} style={{ background: "rgba(255,255,255,0.035)" }}>
                {Array.from({ length: rows }, (_, row) => {
                    const slice = bytes.slice(row * 16, row * 16 + 16);
                    return (
                        <div key={row} className="flex gap-5 whitespace-pre">
                            <span style={{ color: g.faint }}>{(row * 16).toString(16).padStart(8, "0")}</span>
                            <span style={{ color: g.soft }}>
                                {slice.slice(0, 8).map(hex2).join(" ")}
                                {"  "}
                                {slice.slice(8).map(hex2).join(" ")}
                            </span>
                            <span style={{ color: g.mute }}>{slice.map(printable).join("")}</span>
                        </div>
                    );
                })}
            </div>
            <PageFooter shown={bytes.length} total={total} unit="bytes" onMore={onMore} />
        </div>
    );
}

// Sheets: Review N changes, Delete all matching, Empty a database --------------------------------------------------------

export function Sheets({ rk }: { rk: RedisKeys }) {
    const sheet = rk.sheet;
    if (!sheet) return null;
    if (sheet.kind === "review") {
        const count = rk.pending.length;
        if (!count) return null;
        return (
            <Sheet
                title={`Review ${count} ${count === 1 ? "change" : "changes"}`}
                detail={<>cmd-S sends them together to {upstash.name}, in one MULTI and EXEC, so the app never sees half of them.</>}
                onClose={() => rk.setSheet(null)}
                width={620}
                actions={
                    <>
                        <Button tone="ghost" onClick={() => (rk.discard(), rk.setSheet(null))}>
                            Discard all
                        </Button>
                        <Button tone="primary" onClick={rk.send}>
                            Send {count} {count === 1 ? "change" : "changes"}
                            <span className="ml-1 text-[12px] opacity-60">⌘S</span>
                        </Button>
                    </>
                }
            >
                <ul className="mb-3 space-y-0.5">
                    {rk.pending.map((edit) => (
                        <li key={edit.id} className="group flex h-8 items-center gap-2.5 rounded-[8px] px-2 text-[13px] hover:bg-[var(--tint)]">
                            <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: edit.op === "hdel" || edit.op === "srem" || edit.op === "zrem" || edit.op === "unlink" ? g.red : (edit.op === "hset" && edit.was === null) || edit.op === "sadd" ? g.green : g.changedText }} />
                            <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                                {wordsOf(edit)}
                            </span>
                            <span className={`${mono} max-w-[46%] truncate text-[12px]`} style={{ color: g.mute }}>
                                {leafOf(edit.key)}
                            </span>
                            <IconButton label={`Take back: ${wordsOf(edit)}`} icon={Undo2} size={26} onClick={() => rk.unstage(edit.id)} />
                        </li>
                    ))}
                </ul>
                <CodeBlock code={["MULTI", ...rk.pending.map(commandOf), "EXEC"].join("\n")} />
            </Sheet>
        );
    }
    if (sheet.kind === "empty") return <EmptySheet rk={rk} typed={sheet.typed} />;
    const pattern = <span className={`${mono} rounded-[5px] px-1 text-[0.95em]`} style={{ background: "rgba(255,255,255,0.07)" }}>{sheet.pattern}</span>;
    const typeWords = sheet.type ? `${typeWord[sheet.type]} ` : "";
    if (sheet.phase === "counting")
        return (
            <Sheet title="Counting the keys to delete" detail={<>The walk reads every key once, 1,000 at a time, to count the {typeWords ? `${typeWords.toLowerCase()}keys` : "keys"} matching {pattern}. Nothing is deleted yet.</>} onClose={() => rk.setSheet(null)} width={520} danger actions={<Button tone="ghost" onClick={() => rk.setSheet(null)}>Cancel</Button>}>
                <Progress value={sheet.read / Math.max(1, rk.total)} left={`Read ${fmt.int(sheet.read)} of ${fmt.int(rk.total)} keys`} right={`${fmt.int(sheet.matched)} match`} />
            </Sheet>
        );
    if (sheet.phase === "confirm") {
        if (!sheet.matched)
            return <Sheet title="No key matches" detail={<>The walk read all {fmt.int(rk.total)} keys and none matches {pattern}.</>} onClose={() => rk.setSheet(null)} width={480} actions={<Button tone="quiet" onClick={() => rk.setSheet(null)}>Close</Button>} />;
        return (
            <Sheet
                title={`Delete ${fmt.int(sheet.matched)} ${typeWords}keys matching ${sheet.pattern}?`}
                detail={<>They go in batches of 1,000 with UNLINK, so Redis frees the memory in the background and keeps answering the app. This cannot be undone.</>}
                onClose={() => rk.setSheet(null)}
                danger
                width={540}
                actions={
                    <>
                        <Button tone="ghost" onClick={() => rk.setSheet(null)}>
                            Cancel
                        </Button>
                        <Button tone="danger" onClick={rk.confirmDelete} data-confirm-delete>
                            Delete {fmt.int(sheet.matched)} keys
                        </Button>
                    </>
                }
            >
                <SampleKeys rk={rk} pattern={sheet.pattern} type={sheet.type} total={sheet.matched} />
            </Sheet>
        );
    }
    if (sheet.phase === "deleting")
        return (
            <Sheet title={`Deleting the keys matching ${sheet.pattern}`} detail="UNLINK, 1,000 keys a batch. Stop ends it after the batch that runs." onClose={() => undefined} danger width={520} actions={<Button tone="quiet" onClick={rk.stopDelete}>Stop</Button>}>
                <Progress value={sheet.deleted / Math.max(1, sheet.matched)} color={g.red} left={`Deleted ${fmt.int(sheet.deleted)} of ${fmt.int(sheet.matched)} keys`} />
            </Sheet>
        );
    return (
        <Sheet title={`Stopped after ${fmt.int(sheet.deleted)} keys`} detail={<>{fmt.int(sheet.matched - sheet.deleted)} keys matching {pattern} are still there. Delete all matching again to go on.</>} onClose={() => rk.setSheet(null)} width={500} actions={<Button tone="quiet" onClick={() => rk.setSheet(null)}>Close</Button>} />
    );
}

function Progress({ value, left, right, color = g.soft }: { value: number; left: string; right?: string; color?: string }) {
    return (
        <div className="pb-1 pt-1" data-progress>
            <Meter value={value} color={color} className="h-1.5" />
            <div className="mt-2.5 flex items-center gap-3 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                <span>{left}</span>
                {right ? (
                    <span className="ml-auto" style={{ color: g.text }}>
                        {right}
                    </span>
                ) : null}
            </div>
        </div>
    );
}

function SampleKeys({ rk, pattern, type, total }: { rk: RedisKeys; pattern: string; type: RedisType | null; total: number }) {
    const sample = useMemo(() => {
        const match = globToRegExp(pattern);
        const names: string[] = [];
        const visit = (folder: typeof rk.root) => {
            for (const entry of folder.keys.values()) {
                if (names.length >= 4) return;
                if ((!type || entry.type === type) && match.test(entry.name)) names.push(entry.name);
            }
            for (const child of folder.folders.values()) if (names.length < 4) visit(child);
        };
        visit(rk.root);
        return names.sort();
    }, [rk.root, pattern, type]);
    if (!sample.length) return null;
    return (
        <div className="mb-1 rounded-[10px] px-3.5 py-2.5" style={{ background: "rgba(255,255,255,0.035)" }}>
            {sample.map((name) => (
                <div key={name} className="truncate py-0.5 text-[12.5px]">
                    <KeyName name={name} />
                </div>
            ))}
            <p className="mt-1 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                and {fmt.int(Math.max(0, total - sample.length))} more
            </p>
        </div>
    );
}

function EmptySheet({ rk, typed }: { rk: RedisKeys; typed: string }) {
    const name = `db${rk.db}`;
    return (
        <Sheet
            title={`Empty ${name}?`}
            detail={<>This deletes all {fmt.int(rk.total)} keys of {name}: the sessions, the caches and the strava-sync queue. Type {name} to confirm.</>}
            onClose={() => rk.setSheet(null)}
            danger
            width={480}
            actions={
                <>
                    <Button tone="ghost" onClick={() => rk.setSheet(null)}>
                        Cancel
                    </Button>
                    <Button tone="danger" disabled={typed !== name} onClick={rk.emptyDb}>
                        Empty {name}
                    </Button>
                </>
            }
        >
            <Field icon={null} autoFocus value={typed} onChange={(event) => rk.setSheet({ kind: "empty", typed: event.target.value })} placeholder={name} aria-label={`Type ${name} to confirm`} inputClassName={`${mono} text-[13px]`} className="mb-2" />
        </Sheet>
    );
}

// What shows when nothing is open, or the connection is not there ------------------------------------------------------

/** The right side before a key is picked: what a click shows, in a sentence. */
export function NoKey({ rk }: { rk: RedisKeys }) {
    return (
        <div className="flex h-full flex-col items-center justify-center px-8 text-center">
            <p className="text-[14px] font-medium" style={{ color: g.text }}>
                {rk.root.count ? "Pick a key to open it" : rk.filtering ? "No key matches yet" : "No keys read yet"}
            </p>
            <p className="mt-1.5 max-w-[44ch] text-[13px] leading-[1.6]" style={{ color: g.mute }}>
                {rk.root.count
                    ? "A key opens with the view of its type: text, fields, items, members, scores, entries or a JSON tree."
                    : rk.filtering
                      ? `The walk read ${fmt.int(rk.read)} of ${fmt.int(rk.total)} keys. Read more to look further.`
                      : rk.total === 0
                        ? `db${rk.db} holds no keys.`
                        : "The walk is reading the first batch."}
            </p>
        </div>
    );
}

/** The local Redis of compose.yaml, when it is not running (12.1). */
export function LocalState({ rk }: { rk: RedisKeys }) {
    const command = rk.connection.state.kind === "not-running" ? rk.connection.state.command : "";
    return (
        <div className="flex h-full flex-col items-center justify-center px-8 text-center" data-local>
            {rk.localStarted === "started" ? (
                <>
                    <p className="text-[14px] font-medium" style={{ color: g.text }}>
                        Valkey 8.1 is running, and db0 is empty
                    </p>
                    <p className="mt-1.5 max-w-[46ch] text-[13px] leading-[1.6]" style={{ color: g.mute }}>
                        Keys show here as the app writes them. Start the web app to fill it.
                    </p>
                </>
            ) : (
                <>
                    <p className="text-[14px] font-medium" style={{ color: g.text }}>
                        {rk.connection.name} is not running
                    </p>
                    <p className="mt-1.5 max-w-[46ch] text-[13px] leading-[1.6]" style={{ color: g.mute }}>
                        The service redis of compose.yaml is stopped. Start runs <span className={mono}>{command}</span> on Home Mac.
                    </p>
                    <div className="mt-4 flex items-center gap-2">
                        <Button tone="primary" onClick={rk.startLocal} disabled={rk.localStarted === "starting"}>
                            {rk.localStarted === "starting" ? "Starting" : "Start"}
                        </Button>
                        <Button tone="ghost" onClick={() => rk.setConnectionId("upstash")}>
                            Back to {upstash.name}
                        </Button>
                    </div>
                </>
            )}
        </div>
    );
}

// Lists that draw only the rows in view ---------------------------------------------------------------------------------

/** The rows of a long list that are in view, for a list of one row height. */
export function useRows(count: number, height: number) {
    const ref = useRef<HTMLDivElement>(null);
    const [view, setView] = useState({ top: 0, height: 900 });
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const update = () => setView({ top: element.scrollTop, height: element.clientHeight });
        update();
        element.addEventListener("scroll", update, { passive: true });
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => {
            element.removeEventListener("scroll", update);
            observer.disconnect();
        };
    }, []);
    const first = Math.max(0, Math.floor(view.top / height) - 10);
    const last = Math.min(count, Math.ceil((view.top + view.height) / height) + 10);
    const reveal = useCallback(
        (index: number) => {
            const element = ref.current;
            if (!element || index < 0) return;
            const top = index * height;
            if (top < element.scrollTop || top + height > element.scrollTop + element.clientHeight) element.scrollTop = Math.max(0, top - element.clientHeight / 3);
        },
        [height],
    );
    return { ref, first, last, before: first * height, after: Math.max(0, count - last) * height, reveal };
}

/** Brings the open key into view when it changes, once its row exists. */
export function useRevealSelected(rows: { kind: string; entry?: KeyEntry }[], selected: string | null, reveal: (index: number) => void) {
    const shownFor = useRef<string | null>(null);
    useEffect(() => {
        if (!selected || shownFor.current === selected) return;
        const index = rows.findIndex((row) => row.kind === "key" && row.entry?.name === selected);
        if (index >= 0) {
            shownFor.current = selected;
            requestAnimationFrame(() => reveal(index));
        }
    }, [rows, selected, reveal]);
}
