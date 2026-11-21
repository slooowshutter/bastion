"use client";

// Quiet: the bar is the window itself. No line, no fill: faint words that come up when the pointer passes.
// A state that matters keeps a small dot in its color; every detail waits for the hover.

import { Dot, Hit, speaks, Spread, Value, type BarProps, type StatusItem } from "./items";

function Item({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="group h-[22px] gap-1.5 rounded-[6px] px-2 text-[12px] text-[var(--theme-mute,#908F89)] transition-colors duration-150 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)] data-[active]:bg-[var(--theme-tint)] data-[active]:text-[var(--theme-text)]"
        >
            {speaks(item) ? <Dot tone={item.tone} size={5} /> : null}
            <Value item={item} quiet />
            {item.detail ? (
                <span className="max-w-0 overflow-hidden opacity-0 transition-[max-width,opacity] duration-200 ease-out group-hover:max-w-[180px] group-hover:opacity-100 group-data-[active]:max-w-[180px] group-data-[active]:opacity-100 motion-reduce:transition-none" style={{ color: "var(--theme-faint)" }}>
                    {item.detail}
                </span>
            ) : null}
        </Hit>
    );
}

export default function Quiet({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[28px] items-center gap-0.5 px-2.5" style={{ background: "var(--theme-window)" }}>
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
    );
}
