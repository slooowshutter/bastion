"use client";

// Chips: each item a small chip, tinted by its state. Plain information stays on the faintest tint;
// a state takes its own color, so what needs you is the only warm thing at the bottom of the window.

import { Hit, Spread, toneColor, Value, type BarProps, type StatusItem } from "./items";

function Chip({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    const plain = item.tone === "plain";
    const color = toneColor[item.tone];
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-[22px] gap-1.5 rounded-[7px] px-2 text-[12px] transition-[filter,background-color] duration-100 hover:brightness-125 data-[active]:brightness-125"
            style={{ background: plain ? "var(--theme-tint)" : `color-mix(in srgb, ${color} 15%, transparent)`, color: plain ? "var(--theme-text)" : `color-mix(in srgb, ${color} 80%, var(--theme-text))`, boxShadow: plain ? "inset 0 0 0 1px var(--theme-line)" : `inset 0 0 0 1px color-mix(in srgb, ${color} 22%, transparent)` }}
        >
            <Icon size={12.5} strokeWidth={1.8} className="shrink-0" style={{ color: plain ? "var(--theme-mute)" : color }} />
            <Value item={item} />
        </Hit>
    );
}

export default function Chips({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[32px] items-center gap-1 overflow-hidden px-2" style={{ background: "var(--theme-window)" }}>
            <Spread
                className="items-center gap-1"
                left={left.map((item) => (
                    <Chip key={item.id} item={item} open={open} openId={openId} />
                ))}
                right={right.map((item) => (
                    <Chip key={item.id} item={item} open={open} openId={openId} />
                ))}
            />
        </div>
    );
}
