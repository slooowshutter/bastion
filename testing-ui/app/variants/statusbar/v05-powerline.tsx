"use client";

// Powerline: the bar of a terminal prompt. Colored segments that point into each other:
// the Mac in the accent, then darker steps toward the middle; the right side mirrors it back to the accent.

import { Hit, Spread, Value, toneColor, type BarProps, type StatusItem } from "./items";

const H = 24;
const tip = 9;
// The steps from the edge toward the middle: accent, then the theme's raised and menu tones, then the window.
const fills = ["var(--theme-accent)", "color-mix(in srgb, var(--theme-accent) 28%, var(--theme-raised))", "var(--theme-raised)", "color-mix(in srgb, var(--theme-raised) 55%, var(--theme-window))"];
const fillAt = (index: number) => fills[Math.min(index, fills.length - 1)];

function Segment({ item, open, openId, index, side }: { item: StatusItem; open: BarProps["open"]; openId: string | null; index: number; side: "left" | "right" }) {
    const Icon = item.icon;
    const first = index === 0;
    const fill = fillAt(index);
    const shape = side === "left" ? `polygon(0 0, calc(100% - ${tip}px) 0, 100% 50%, calc(100% - ${tip}px) 100%, 0 100%${first ? "" : `, ${tip}px 50%`})` : `polygon(${tip}px 0, 100% 0${first ? "" : `, calc(100% - ${tip}px) 50%`}, 100% 100%, ${tip}px 100%, 0 50%)`;
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className={`h-full gap-1.5 text-[12px] transition-[filter] duration-100 hover:brightness-125 data-[active]:brightness-125 ${side === "left" ? (first ? "pl-3 pr-5" : "pl-[18px] pr-5") : first ? "pl-5 pr-3" : "pl-5 pr-[18px]"}`}
            style={{ clipPath: shape, background: fill, color: first ? "var(--theme-ink)" : "var(--theme-text)", fontWeight: first ? 600 : 400, marginLeft: side === "left" && !first ? -tip + 2 : undefined, marginRight: side === "right" && !first ? -tip + 2 : undefined }}
        >
            <Icon size={13} strokeWidth={1.8} className="shrink-0" style={{ color: first ? undefined : item.tone === "plain" ? "var(--theme-soft)" : toneColor[item.tone] }} />
            <Value item={item} quiet={first} />
        </Hit>
    );
}

export default function Powerline({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex items-stretch overflow-hidden" style={{ height: H, background: "var(--theme-window)" }}>
            <Spread
                className="items-stretch"
                left={left.map((item, index) => (
                    <Segment key={item.id} item={item} open={open} openId={openId} index={index} side="left" />
                ))}
                right={
                    <div className="flex shrink-0 flex-row-reverse items-stretch">
                        {[...right].reverse().map((item, index) => (
                            <Segment key={item.id} item={item} open={open} openId={openId} index={index} side="right" />
                        ))}
                    </div>
                }
            />
        </div>
    );
}
