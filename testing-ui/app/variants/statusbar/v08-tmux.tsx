"use client";

// tmux: the status line of a terminal. Monospaced, lower case keys, the Mac and the last item in accent blocks at both ends,
// and the values in the colors of their state. For the owner who lives in the terminal.

import { Hit, Spread, figure, toneColor, type BarProps, type StatusItem } from "./items";

const mono = "font-[family-name:var(--code-font)]";
const key = (item: StatusItem) => item.short.toLowerCase();

function Block({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    return (
        <Hit item={item} open={open} active={openId === item.id} className="h-full px-2.5 font-semibold transition-[filter] duration-100 hover:brightness-110 data-[active]:brightness-110" style={{ background: "var(--theme-accent)", color: "var(--theme-ink)" }}>
            {item.id === "host" ? `[${item.text.toLowerCase().replace(" ", "-")}]` : item.id === "notifications" ? `${item.text} new` : item.text}
        </Hit>
    );
}

function Pair({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    return (
        <Hit item={item} open={open} active={openId === item.id} className="h-full gap-[1ch] px-[1ch] transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]">
            <span style={{ color: "var(--theme-faint)" }}>{key(item)}</span>
            {item.diff ? (
                <span>
                    <span style={{ color: toneColor.ok }}>+{item.diff[0]}</span>
                    <span style={{ color: toneColor.error }}>-{item.diff[1]}</span>
                </span>
            ) : (
                <span style={{ color: item.tone === "plain" ? "var(--theme-text)" : toneColor[item.tone] }}>{figure(item) ?? item.text}</span>
            )}
        </Hit>
    );
}

export default function Tmux({ left, right, open, openId }: BarProps) {
    const [first, ...rest] = left;
    const last = right.at(-1);
    const middle = last ? right.slice(0, -1) : right;
    return (
        <div className={`flex h-[22px] items-stretch overflow-hidden text-[11.5px] ${mono}`} style={{ background: "color-mix(in srgb, var(--theme-window) 70%, black)", boxShadow: "inset 0 1px 0 var(--theme-line)" }}>
            {first ? <Block item={first} open={open} openId={openId} /> : null}
            <Spread
                className="items-stretch"
                left={rest.map((item) => (
                    <Pair key={item.id} item={item} open={open} openId={openId} />
                ))}
                right={
                    <>
                        {middle.map((item) => (
                            <Pair key={item.id} item={item} open={open} openId={openId} />
                        ))}
                        {last ? <Block item={last} open={open} openId={openId} /> : null}
                    </>
                }
            />
        </div>
    );
}
