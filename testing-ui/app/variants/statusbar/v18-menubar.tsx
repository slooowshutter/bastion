"use client";

// Menu bar: the bar at the top of the Mac, brought to the bottom. The Mac's name in bold like an app's name,
// words in the text color at the left like menus, and at the right, the extras: monochrome icons, the 5-hour window as a battery.

import { Hit, Spread, Value, toneColor, type BarProps, type StatusItem } from "./items";

/** The share left of a window, drawn as the battery of the menu bar. */
function Battery({ used }: { used: number }) {
    const left = Math.max(0, 100 - used);
    return (
        <svg width="24" height="12" viewBox="0 0 24 12" aria-hidden className="shrink-0">
            <rect x="0.5" y="0.5" width="20" height="11" rx="3" fill="none" stroke="currentColor" strokeOpacity="0.45" />
            <rect x="2" y="2" width={(17 * left) / 100} height="8" rx="1.6" fill={left < 15 ? toneColor.error : "currentColor"} />
            <path d="M22 4.2v3.6c.8-.3 1.3-1 1.3-1.8s-.5-1.5-1.3-1.8z" fill="currentColor" fillOpacity="0.45" />
        </svg>
    );
}

function Menu({ item, open, openId, first }: { item: StatusItem; open: BarProps["open"]; openId: string | null; first: boolean }) {
    return (
        <Hit item={item} open={open} active={openId === item.id} className="h-[22px] gap-1.5 rounded-[5px] px-2 text-[13px] transition-colors duration-100 hover:bg-white/[0.1] data-[active]:bg-white/[0.14]" style={{ color: "var(--theme-text)", fontWeight: first ? 700 : 400 }}>
            {item.tone !== "plain" && !first ? <span className="size-[5px] rounded-full" style={{ background: toneColor[item.tone] }} /> : null}
            <Value item={item} quiet={!first} />
        </Hit>
    );
}

function Extra({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    return (
        <Hit item={item} open={open} active={openId === item.id} className="h-[22px] gap-1.5 rounded-[5px] px-2 text-[12.5px] transition-colors duration-100 hover:bg-white/[0.1] data-[active]:bg-white/[0.14]" style={{ color: "var(--theme-text)" }}>
            {item.id === "usage" && item.meter !== undefined ? <Battery used={item.meter} /> : <Icon size={14.5} strokeWidth={1.75} className="shrink-0" />}
            <Value item={item} quiet />
        </Hit>
    );
}

export default function MenuBar({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[28px] items-center overflow-hidden px-2 backdrop-blur-2xl" style={{ background: "color-mix(in srgb, var(--theme-raised) 70%, var(--theme-window))", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.06), 0 -1px 0 rgba(0,0,0,0.35)", fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif' }}>
            <Spread
                left={left.map((item, index) => (
                    <Menu key={item.id} item={item} open={open} openId={openId} first={index === 0} />
                ))}
                right={right.map((item) => (
                    <Extra key={item.id} item={item} open={open} openId={openId} />
                ))}
            />
        </div>
    );
}
