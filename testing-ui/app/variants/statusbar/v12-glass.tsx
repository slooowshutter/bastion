"use client";

// Glass: a sheet of frosted glass that floats a few points above the bottom edge, with the window's gap around it.
// Light catches its top edge; the items sit in it as in a toolbar of macOS.

import { Dot, Hit, speaks, Spread, Value, type BarProps, type StatusItem } from "./items";

function Item({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-[24px] gap-1.5 rounded-[8px] px-2.5 text-[12px] transition-colors duration-150 hover:bg-white/[0.07] data-[active]:bg-white/[0.1]"
            style={{ color: "var(--theme-text)" }}
        >
            {speaks(item) ? <Dot tone={item.tone} /> : <Icon size={13} strokeWidth={1.7} className="shrink-0 opacity-60" />}
            <Value item={item} />
        </Hit>
    );
}

export default function Glass({ left, right, open, openId }: BarProps) {
    return (
        <div className="px-[max(var(--theme-gap,8px),6px)] pb-[max(var(--theme-gap,8px),6px)] pt-1" style={{ background: "var(--theme-window)" }}>
            <div
                className="flex h-[32px] items-center gap-0.5 overflow-hidden rounded-[12px] px-1 backdrop-blur-xl backdrop-saturate-150"
                style={{
                    background: "linear-gradient(to bottom, color-mix(in srgb, var(--theme-raised) 72%, transparent), color-mix(in srgb, var(--theme-raised) 52%, transparent))",
                    boxShadow: "inset 0 1px 0 rgba(255,255,255,0.09), inset 0 0 0 1px rgba(255,255,255,0.05), 0 10px 24px -12px rgba(0,0,0,0.75), 0 1px 3px rgba(0,0,0,0.35)",
                }}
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
