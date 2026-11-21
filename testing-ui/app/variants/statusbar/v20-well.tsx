"use client";

// Well: the bar is sunk into the window, with the gap and the corners of the panels above it, so it reads as one more panel,
// a shallow tray. In the flush themes (no gap, no corners) it becomes a flush bar on a line, as the panels do.

import { Hit, Spread, toneColor, Value, type BarProps, type StatusItem } from "./items";

function Item({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-[22px] gap-1.5 rounded-[calc(var(--theme-panel-radius,10px)*0.5)] px-2 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]"
            style={{ color: "var(--theme-soft)" }}
        >
            <Icon size={13} strokeWidth={1.7} className="shrink-0" style={{ color: item.tone === "plain" ? "var(--theme-faint)" : toneColor[item.tone] }} />
            <span style={{ color: item.tone === "plain" ? "var(--theme-soft)" : "var(--theme-text)" }}>
                <Value item={item} />
            </span>
        </Hit>
    );
}

export default function Well({ left, right, open, openId }: BarProps) {
    return (
        <div className="px-[var(--theme-gap,8px)] pb-[var(--theme-gap,8px)]" style={{ background: "var(--theme-window)" }}>
            <div
                className="flex h-[30px] items-center gap-0.5 overflow-hidden rounded-[var(--theme-panel-radius,10px)] px-1.5"
                style={{ background: "color-mix(in srgb, var(--theme-window) 65%, black)", boxShadow: "inset 0 1px 2px rgba(0,0,0,0.45), inset 0 0 0 1px var(--theme-line), 0 1px 0 rgba(255,255,255,0.03)" }}
            >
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
