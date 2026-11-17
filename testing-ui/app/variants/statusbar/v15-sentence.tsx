"use client";

// Sentence: the bar says where things are in plain words, as a person would tell you.
// "On Home Mac, bern/standings-tie-break, 2 to push. 3 of 5 checks passed." Each phrase is a click.

import { Hit, Spread, toneColor, type BarProps, type StatusItem } from "./items";

/** The words around each value. The value itself stays the item's text, so every look shows the same content. */
const phrase: Partial<Record<StatusItem["id"], (item: StatusItem) => [string, string, string]>> = {
    host: (item) => ["On ", item.text, ""],
    branch: (item) => ["", item.text, item.detail ? `, ${item.detail}` : ""],
    changes: (item) => ["", item.text, item.detail ? ` in ${item.detail}` : ""],
    checks: (item) => ["", item.text, " checks passed"],
    stage: (item) => ["", item.text, item.detail ? `, ${item.detail}` : ""],
    servers: (item) => ["", item.text, item.tone === "warn" ? `, ${item.detail}` : ""],
    terminals: (item) => ["", item.text, ""],
    needsYou: (item) => ["", item.text, ""],
    working: (item) => ["", item.text, ""],
    retry: (item) => ["", item.text, ""],
    cursor: (item) => ["", item.text, ""],
    indent: (item) => ["", item.text, ""],
    encoding: (item) => ["", item.text, ""],
    language: (item) => ["", item.text, ""],
    model: (item) => ["", item.text, item.detail ? `, ${item.detail.toLowerCase()}` : ""],
    context: (item) => ["Context ", item.text, " full"],
    usage: (item) => ["", item.text, " of 5 hours"],
    fable: (item) => ["", item.text, " of Fable"],
    reset: (item) => ["Resets at ", item.text, ""],
    cost: (item) => ["", item.text, " this week"],
    update: (item) => ["", item.text, ""],
    notifications: (item) => ["", item.text, " new"],
};

function Phrase({ item, open, openId, last }: { item: StatusItem; open: BarProps["open"]; openId: string | null; last: boolean }) {
    const [before, value, after] = (phrase[item.id] ?? ((x: StatusItem) => ["", x.text, ""]))(item);
    const color = item.tone === "plain" ? "var(--theme-text)" : item.tone === "accent" ? "var(--theme-accent)" : toneColor[item.tone];
    return (
        <>
            <Hit item={item} open={open} active={openId === item.id} className="-mx-[3px] h-[22px] whitespace-pre rounded-[5px] px-[3px] transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]">
                <span style={{ color: "var(--theme-mute)" }}>{before}</span>
                <span className="tabular-nums" style={{ color }}>
                    {value}
                </span>
                <span style={{ color: "var(--theme-mute)" }}>{after}</span>
            </Hit>
            <span className={last ? "" : "mr-[0.4em]"} style={{ color: "var(--theme-mute)" }}>
                {last ? "." : ","}
            </span>
        </>
    );
}

export default function Sentence({ left, right, open, openId }: BarProps) {
    const line = (items: StatusItem[]) =>
        items.map((item, index) => (
            <span key={item.id} className="flex shrink-0 items-center">
                <Phrase item={item} open={open} openId={openId} last={index === items.length - 1} />
            </span>
        ));
    return (
        <div className="flex h-[30px] items-center overflow-hidden px-3 text-[12.5px]" style={{ background: "var(--theme-window)", fontFamily: "var(--theme-font-body, inherit)" }}>
            <Spread left={line(left)} right={line(right)} />
        </div>
    );
}
