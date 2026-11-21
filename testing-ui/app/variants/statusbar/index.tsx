"use client";

// The status bar of Graphite Dock (v11), along the whole bottom of the window, as in VS Code and Cursor.
// One list of items (items.tsx), twenty looks (one file each). Settings → Status bar shows or hides it,
// picks its look and what it shows; a right-click on the bar does the same, as in VS Code.

import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { AnimatePresence, motion } from "framer-motion";
import { Check, EyeOff, Settings2 } from "lucide-react";
import { VariantSwitcher } from "../../shared/variant-switcher";
import { openSettings, useSettings } from "../v11-palette";
import { catalog, groups, itemKey, styles } from "./catalog";
import { Dot, toneColor, useStatusItems, type BarActions, type BarProps, type StatusItem } from "./items";
import Classic from "./v01-classic";
import Quiet from "./v02-quiet";
import Hairline from "./v03-hairline";
import Islands from "./v04-islands";
import Powerline from "./v05-powerline";
import Meters from "./v06-meters";
import Rings from "./v07-rings";
import Tmux from "./v08-tmux";
import Chips from "./v09-chips";
import Instrument from "./v10-instrument";
import Timing from "./v11-timing";
import Glass from "./v12-glass";
import Pulse from "./v13-pulse";
import Breadcrumb from "./v14-breadcrumb";
import Sentence from "./v15-sentence";
import Icons from "./v16-icons";
import Mood from "./v17-mood";
import MenuBar from "./v18-menubar";
import Unfold from "./v19-unfold";
import Well from "./v20-well";

const looks: Record<string, (props: BarProps) => React.ReactNode> = {
    classic: Classic,
    quiet: Quiet,
    hairline: Hairline,
    islands: Islands,
    powerline: Powerline,
    meters: Meters,
    rings: Rings,
    tmux: Tmux,
    chips: Chips,
    instrument: Instrument,
    timing: Timing,
    glass: Glass,
    pulse: Pulse,
    breadcrumb: Breadcrumb,
    sentence: Sentence,
    icons: Icons,
    mood: Mood,
    menubar: MenuBar,
    unfold: Unfold,
    well: Well,
};

const ease: [number, number, number, number] = [0.2, 0, 0, 1];
const menuShadow = "0 0 0 1px rgba(255,255,255,0.08), 0 28px 56px -16px rgba(8,8,6,0.9), 0 6px 14px -6px rgba(8,8,6,0.6)";

type Pop = { kind: "item"; item: StatusItem; anchor: HTMLElement } | { kind: "context"; x: number; y: number };

/** The bar. `preview`: drawn inside Settings, where it shows even while hidden, and opens nothing. */
export function StatusBar({ actions, preview = false }: { actions: BarActions; preview?: boolean }) {
    const { get } = useSettings();
    const { left, right, all } = useStatusItems(actions);
    const [pop, setPop] = useState<Pop | null>(null);
    const ref = useRef<HTMLDivElement>(null);
    const shown = get("statusBar.show") === true;
    const Look = looks[String(get("statusBar.style"))] ?? Classic;

    // The floating pickers of the testing UI sit above the bar, whatever its height.
    useLayoutEffect(() => {
        if (preview) return;
        const element = ref.current;
        const root = document.documentElement;
        if (!element || !shown) {
            root.style.removeProperty("--statusbar-h");
            return;
        }
        const observer = new ResizeObserver(() => root.style.setProperty("--statusbar-h", `${element.offsetHeight}px`));
        observer.observe(element);
        return () => {
            observer.disconnect();
            root.style.removeProperty("--statusbar-h");
        };
    }, [preview, shown]);

    if (!shown && !preview) return null;

    const open = (item: StatusItem, anchor: HTMLElement) => {
        if (preview) return;
        if (item.menu) setPop((now) => (now?.kind === "item" && now.item.id === item.id ? null : { kind: "item", item, anchor }));
        else {
            setPop(null);
            item.run?.();
        }
    };
    // The open menu follows the newest values: a model picked in it shows its check at once.
    const live = pop?.kind === "item" ? (all.find((item) => item.id === pop.item.id) ?? pop.item) : null;

    return (
        <div
            ref={ref}
            role="contentinfo"
            aria-label="Status bar"
            className={`relative shrink-0 select-none ${preview ? "pointer-events-none" : ""}`}
            onContextMenu={(event) => {
                if (preview) return;
                event.preventDefault();
                setPop({ kind: "context", x: event.clientX, y: event.clientY });
            }}
        >
            <Look left={left} right={right} open={open} openId={live?.id ?? null} busy={all.some((item) => item.id === "working" && item.tone === "busy")} />
            <AnimatePresence>
                {pop?.kind === "item" && live?.menu ? <ItemMenu key={live.id} item={live} anchor={pop.anchor} close={() => setPop(null)} /> : null}
                {pop?.kind === "context" ? <ContextMenu key="context" x={pop.x} y={pop.y} close={() => setPop(null)} /> : null}
            </AnimatePresence>
        </div>
    );
}

/** Closes on a click elsewhere or Escape. A click on the item that opened it is left to the item, which closes it. */
function useOutside(close: () => void, anchor?: HTMLElement) {
    const ref = useRef<HTMLDivElement>(null);
    useEffect(() => {
        const onPointer = (event: PointerEvent) => {
            const target = event.target as Node;
            if (ref.current?.contains(target) || anchor?.contains(target)) return;
            close();
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") close();
        };
        window.addEventListener("pointerdown", onPointer);
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("pointerdown", onPointer);
            window.removeEventListener("keydown", onKey);
        };
    }, [close, anchor]);
    return ref;
}

function Layer({ children }: { children: React.ReactNode }) {
    const root = typeof document === "undefined" ? null : document.getElementById("v11-root");
    return root ? createPortal(children, root) : null;
}

function Sheet({ left, bottom, width, label, refEl, children }: { left: number; bottom: number; width: number; label: string; refEl: React.Ref<HTMLDivElement>; children: React.ReactNode }) {
    return (
        <motion.div
            ref={refEl}
            role="menu"
            aria-label={label}
            initial={{ opacity: 0, y: 4 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: 4, transition: { duration: 0.1 } }}
            transition={{ duration: 0.14, ease }}
            className="fixed z-[60] max-h-[min(560px,70dvh)] overflow-y-auto rounded-[12px] p-1.5 text-[13px]"
            style={{ left, bottom, width, background: "var(--theme-menu, #2A2A29)", color: "var(--theme-text, #EDECEA)", boxShadow: menuShadow }}
        >
            {children}
        </motion.div>
    );
}

function ItemMenu({ item, anchor, close }: { item: StatusItem; anchor: HTMLElement; close: () => void }) {
    const ref = useOutside(close, anchor);
    const menu = item.menu;
    if (!menu) return null;
    const box = anchor.getBoundingClientRect();
    const width = 300;
    const left = Math.max(8, Math.min(box.left, window.innerWidth - width - 8));
    return (
        <Layer>
            <Sheet refEl={ref} left={left} bottom={window.innerHeight - box.top + 6} width={width} label={menu.title}>
                <p className="px-2.5 pb-1 pt-1.5 text-[12px]" style={{ color: "var(--theme-mute, #908F89)" }}>
                    {menu.title}
                </p>
                {menu.rows.map((row) => (
                    <button
                        key={row.id}
                        type="button"
                        role="menuitem"
                        disabled={!row.run}
                        onClick={() => {
                            row.run?.();
                            close();
                        }}
                        className="flex w-full items-start gap-2.5 rounded-lg px-2.5 py-[7px] text-left transition-colors duration-100 enabled:hover:bg-white/[0.06] disabled:cursor-default"
                    >
                        <span className="flex h-[19px] w-2 shrink-0 items-center justify-center">{row.tone ? <Dot tone={row.tone} /> : null}</span>
                        <span className="min-w-0 flex-1">
                            <span className="block truncate whitespace-pre leading-[19px]">{row.text}</span>
                            {row.detail ? (
                                <span className="block truncate text-[12px] leading-[17px]" style={{ color: "var(--theme-mute, #908F89)" }}>
                                    {row.detail}
                                </span>
                            ) : null}
                        </span>
                        {row.selected ? <Check size={14} strokeWidth={1.8} className="mt-[3px] shrink-0" /> : null}
                    </button>
                ))}
                {menu.footer ? (
                    <>
                        <div className="mx-2.5 my-1 h-px" style={{ background: "var(--theme-line, rgba(255,255,255,0.07))" }} />
                        <button
                            type="button"
                            role="menuitem"
                            onClick={() => {
                                menu.footer?.run();
                                close();
                            }}
                            className="flex h-8 w-full items-center rounded-lg px-2.5 text-left transition-colors duration-100 hover:bg-white/[0.06]"
                            style={{ color: "var(--theme-soft, #A9A8A4)" }}
                        >
                            {menu.footer.text}
                        </button>
                    </>
                ) : null}
            </Sheet>
        </Layer>
    );
}

/** The right-click menu, as VS Code's: every item with a check, then hide the bar or open its settings. */
function ContextMenu({ x, y, close }: { x: number; y: number; close: () => void }) {
    const ref = useOutside(close);
    const { get, set } = useSettings();
    const width = 252;
    return (
        <Layer>
            <Sheet refEl={ref} left={Math.max(8, Math.min(x, window.innerWidth - width - 8))} bottom={window.innerHeight - y + 4} width={width} label="Status bar">
                {groups.map((group, index) => (
                    <div key={group.id}>
                        {index > 0 ? <div className="mx-2.5 my-1 h-px" style={{ background: "var(--theme-line, rgba(255,255,255,0.07))" }} /> : null}
                        {catalog
                            .filter((item) => item.group === group.id)
                            .map((item) => {
                                const on = get(itemKey(item.id)) === true;
                                return (
                                    <button
                                        key={item.id}
                                        type="button"
                                        role="menuitemcheckbox"
                                        aria-checked={on}
                                        onClick={() => set(itemKey(item.id), !on)}
                                        className="flex h-[30px] w-full items-center gap-2.5 rounded-lg px-2.5 text-left transition-colors duration-100 hover:bg-white/[0.06]"
                                    >
                                        <span className="flex w-3.5 shrink-0 justify-center">{on ? <Check size={14} strokeWidth={1.8} /> : null}</span>
                                        {item.name}
                                    </button>
                                );
                            })}
                    </div>
                ))}
                <div className="mx-2.5 my-1 h-px" style={{ background: "var(--theme-line, rgba(255,255,255,0.07))" }} />
                <button
                    type="button"
                    role="menuitem"
                    onClick={() => {
                        set("statusBar.show", false);
                        close();
                    }}
                    className="flex h-[30px] w-full items-center gap-2.5 rounded-lg px-2.5 text-left transition-colors duration-100 hover:bg-white/[0.06]"
                >
                    <EyeOff size={14} strokeWidth={1.6} className="shrink-0" style={{ color: toneColor.plain }} />
                    Hide the status bar
                </button>
                <button
                    type="button"
                    role="menuitem"
                    onClick={() => {
                        openSettings("statusbar");
                        close();
                    }}
                    className="flex h-[30px] w-full items-center gap-2.5 rounded-lg px-2.5 text-left transition-colors duration-100 hover:bg-white/[0.06]"
                >
                    <Settings2 size={14} strokeWidth={1.6} className="shrink-0" style={{ color: toneColor.plain }} />
                    Status bar settings
                </button>
            </Sheet>
        </Layer>
    );
}

/** The floating picker of looks, beside the other pickers. Gone while the bar is hidden. */
export function StatusBarPicker() {
    const { get, set } = useSettings();
    if (get("statusBar.show") !== true) return null;
    return <VariantSwitcher feature="pitwall-statusbar" items={styles} activeId={String(get("statusBar.style"))} onSelect={(id) => set("statusBar.style", id)} placement="third" label="Bar" />;
}
