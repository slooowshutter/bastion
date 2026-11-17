"use client";

// Icons: a row of icons and numbers, no words. A state is a dot on the corner of its icon; a share or a count is a small number.
// The words come with the pointer, in the tooltip. The calmest bar that still says everything.

import { Hit, Spread, figure, toneColor, type BarProps, type StatusItem } from "./items";

function Glyph({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    const number = item.id === "update" ? null : figure(item);
    const color = toneColor[item.tone];
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-[24px] min-w-[28px] justify-center gap-1.5 rounded-[7px] px-1.5 text-[11.5px] transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)] data-[active]:bg-[var(--theme-press)]"
            style={{ color: "var(--theme-soft)" }}
        >
            <span className="relative flex">
                <Icon size={15} strokeWidth={1.6} />
                {item.tone !== "plain" ? <span className="absolute -right-[2px] -top-[2px] size-[6px] rounded-full" style={{ background: color, boxShadow: "0 0 0 1.5px var(--theme-window)" }} /> : null}
            </span>
            {number ? <span className="font-medium tabular-nums">{number}</span> : null}
        </Hit>
    );
}

export default function Icons({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[30px] items-center gap-0.5 overflow-hidden px-2" style={{ background: "var(--theme-window)", boxShadow: "inset 0 1px 0 var(--theme-line)" }}>
            <Spread
                className="items-center gap-0.5"
                left={left.map((item) => (
                    <Glyph key={item.id} item={item} open={open} openId={openId} />
                ))}
                right={right.map((item) => (
                    <Glyph key={item.id} item={item} open={open} openId={openId} />
                ))}
            />
        </div>
    );
}
