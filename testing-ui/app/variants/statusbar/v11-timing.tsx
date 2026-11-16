"use client";

// Timing: the timing screen on a pit wall. Near black, cells apart by a hairline, a strip of color on the left of each cell
// in the color of its state (green: good, purple: running, yellow: wait, red: wrong), and bold numbers that never jump.

import { Hit, Spread, type BarProps, type StatusItem, type Tone } from "./items";

const timing: Record<Tone, string> = { plain: "#4A4A4F", ok: "#3DDC84", busy: "#A970FF", warn: "#FFD43B", error: "#FF5A52", accent: "var(--theme-accent)" };

function Cell({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const color = timing[item.tone];
    return (
        <Hit item={item} open={open} active={openId === item.id} className="relative h-full gap-2 pl-3 pr-3 transition-colors duration-100 hover:bg-white/[0.05] data-[active]:bg-white/[0.08]" style={{ boxShadow: "inset -1px 0 0 #1E1E21" }}>
            <span className="absolute inset-y-[5px] left-0 w-[3px] rounded-r-[2px]" style={{ background: color }} />
            <span className="rounded-[3px] px-1 text-[10px] font-medium leading-[15px]" style={{ background: "#1C1C1F", color: "#8E8E96" }}>
                {item.short}
            </span>
            <span className="text-[12.5px] font-semibold tabular-nums tracking-[-0.01em]" style={{ color: item.tone === "plain" || item.tone === "accent" ? "#F4F4F6" : color }}>
                {item.diff ? (
                    <>
                        <span style={{ color: timing.ok }}>+{item.diff[0]}</span> <span style={{ color: timing.error }}>−{item.diff[1]}</span>
                    </>
                ) : (
                    item.text
                )}
            </span>
            {item.meter !== undefined ? (
                <span className="flex gap-[2px]" aria-hidden>
                    {[0, 1, 2, 3, 4].map((step) => (
                        <span key={step} className="h-[9px] w-[3px] rounded-[1px]" style={{ background: item.meter! > step * 20 ? (item.tone === "plain" ? "#F4F4F6" : color) : "#2A2A2E" }} />
                    ))}
                </span>
            ) : null}
        </Hit>
    );
}

export default function Timing({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[30px] items-stretch overflow-hidden" style={{ background: "#0B0B0C", boxShadow: "inset 0 1px 0 #1E1E21" }}>
            <Spread
                className="items-stretch"
                left={left.map((item) => (
                    <Cell key={item.id} item={item} open={open} openId={openId} />
                ))}
                right={
                    <>
                        <span className="w-px" style={{ background: "#1E1E21" }} />
                        {right.map((item) => (
                            <Cell key={item.id} item={item} open={open} openId={openId} />
                        ))}
                    </>
                }
            />
        </div>
    );
}
