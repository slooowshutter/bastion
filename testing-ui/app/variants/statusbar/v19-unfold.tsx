"use client";

// Unfold: a ribbon, 8 points high, with a short line for each item in the color of its state. It takes almost nothing from the window.
// The pointer (or Tab) opens it into a full bar; it folds back when the pointer leaves, unless one of its menus is open.

import { Hit, Spread, toneColor, Value, type BarProps, type StatusItem } from "./items";

function Item({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    const color = item.tone === "plain" ? "var(--theme-faint)" : toneColor[item.tone];
    return (
        <Hit item={item} open={open} active={openId === item.id} className="relative h-[24px] gap-1.5 rounded-[6px] px-2 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]" style={{ color: "var(--theme-text)" }}>
            <span className="sb-unfold-word flex items-center gap-1.5">
                <Icon size={13} strokeWidth={1.7} className="shrink-0" style={{ color: item.tone === "plain" ? "var(--theme-mute)" : color }} />
                <Value item={item} />
            </span>
            <span className="sb-unfold-mark absolute inset-x-2 bottom-[2px] h-[2px] rounded-full" style={{ background: color }} />
        </Hit>
    );
}

const css = `
.sb-unfold { height: 8px; transition: height 180ms cubic-bezier(0.2, 0, 0, 1); }
.sb-unfold:hover, .sb-unfold:focus-within, .sb-unfold[data-open] { height: 30px; }
.sb-unfold .sb-unfold-row { transform: translateY(-22px); transition: transform 180ms cubic-bezier(0.2, 0, 0, 1); }
.sb-unfold:hover .sb-unfold-row, .sb-unfold:focus-within .sb-unfold-row, .sb-unfold[data-open] .sb-unfold-row { transform: none; }
.sb-unfold .sb-unfold-word { opacity: 0; transition: opacity 140ms; }
.sb-unfold:hover .sb-unfold-word, .sb-unfold:focus-within .sb-unfold-word, .sb-unfold[data-open] .sb-unfold-word { opacity: 1; }
.sb-unfold:hover .sb-unfold-mark, .sb-unfold:focus-within .sb-unfold-mark, .sb-unfold[data-open] .sb-unfold-mark { opacity: 0; }
.sb-unfold .sb-unfold-mark { transition: opacity 140ms; }
@media (prefers-reduced-motion: reduce) { .sb-unfold, .sb-unfold .sb-unfold-row { transition: none; } }
`;

export default function Unfold({ left, right, open, openId }: BarProps) {
    return (
        <div className="sb-unfold overflow-hidden" data-open={openId ? "" : undefined} style={{ background: "var(--theme-window)" }}>
            <style>{css}</style>
            <div className="sb-unfold-row flex h-[30px] items-center gap-0.5 px-2">
                <Spread
                    className="items-center gap-0.5"
                    left={left.map((item) => (
                        <Item key={item.id} item={item} open={open} openId={openId} />
                    ))}
                    right={right.map((item) => (
                        <Item key={item.id} item={item} open={open} openId={openId} />
                    ))}
                />
            </div>
        </div>
    );
}
