"use client";

// What every design of /phone shares: the iPhone around it, a row that swipes, and the text marks.

import { animate, motion, useMotionValue, useTransform, type MotionValue, type PanInfo } from "framer-motion";
import { createContext, useContext, useEffect, useRef, useState } from "react";
import { parseRich } from "./data";

/** Light or dark, picked on the page (as the iPhone's own setting would be). Every design draws both. */
export const AppearanceContext = createContext<"light" | "dark">("light");
export const useDark = () => useContext(AppearanceContext) === "dark";

/** iPhone 17 Pro, in points. The designs keep `SAFE_TOP` and `SAFE_BOTTOM` free, as the real phone does. */
export const SCREEN = { width: 402, height: 874 };
export const SAFE_TOP = 62;
export const SAFE_BOTTOM = 34;

/** The phone: its bezel, the island, the status bar and the home bar, over a screen of 402 × 874. */
export function PhoneFrame({ children, tone = "light", background = "#000" }: { children: React.ReactNode; tone?: "light" | "dark"; background?: string }) {
    const ink = tone === "light" ? "#fff" : "#000";
    return (
        <div className="relative shrink-0 rounded-[68px] bg-[#1c1c1f] p-[12px] shadow-[0_0_0_1.5px_#3a3a3f,0_0_0_5px_#0c0c0e,0_40px_120px_-20px_rgba(0,0,0,.7)]">
            <div className="relative overflow-hidden rounded-[56px]" style={{ width: SCREEN.width, height: SCREEN.height, background, fontFamily: "var(--font-system)" }} data-phone-screen>
                {children}
                {/* The status bar and the island float over every screen, as on the phone. */}
                <div className="pointer-events-none absolute inset-x-0 top-0 z-[100] flex h-[54px] items-center justify-between px-[34px] pt-[6px]" style={{ color: ink }}>
                    <span className="w-[54px] text-center text-[17px] font-semibold tracking-[-0.2px]">9:41</span>
                    <span className="flex items-center gap-[6px]">
                        <svg width="19" height="12" viewBox="0 0 19 12" fill="currentColor"><rect x="0" y="8" width="3.2" height="4" rx="1" /><rect x="5" y="5.5" width="3.2" height="6.5" rx="1" /><rect x="10" y="3" width="3.2" height="9" rx="1" /><rect x="15" y="0" width="3.2" height="12" rx="1" /></svg>
                        <svg width="17" height="12" viewBox="0 0 17 12" fill="currentColor"><path d="M8.5 2.4c2.3 0 4.4.9 6 2.4l1.2-1.2A10.2 10.2 0 0 0 8.5.7 10.2 10.2 0 0 0 1.3 3.6l1.2 1.2a8.5 8.5 0 0 1 6-2.4Zm0 3.3c1.4 0 2.7.5 3.7 1.4l1.2-1.2a7 7 0 0 0-9.8 0l1.2 1.2c1-.9 2.3-1.4 3.7-1.4Zm0 3.3c.6 0 1.1.2 1.5.6L8.5 11 7 9.6c.4-.4.9-.6 1.5-.6Z" /></svg>
                        <svg width="27" height="13" viewBox="0 0 27 13" fill="none"><rect x=".5" y=".5" width="23" height="12" rx="3.8" stroke="currentColor" opacity=".4" /><rect x="2" y="2" width="17" height="9" rx="2.5" fill="currentColor" /><path d="M25 4.5v4c.8-.3 1.3-1.1 1.3-2s-.5-1.7-1.3-2Z" fill="currentColor" opacity=".45" /></svg>
                    </span>
                </div>
                <div className="pointer-events-none absolute left-1/2 top-[11px] z-[101] h-[37px] w-[125px] -translate-x-1/2 rounded-full bg-black" />
                <div className="pointer-events-none absolute bottom-[8px] left-1/2 z-[100] h-[5px] w-[139px] -translate-x-1/2 rounded-full" style={{ background: ink, opacity: 0.9 }} />
            </div>
        </div>
    );
}

export type SwipeAction = { id: string; label: string; icon: React.ReactNode; color: string; onAction: () => void };

/**
 * A row that swipes, as in Mail. Swipe left shows `trailing`, swipe right shows `leading`; a long swipe runs the
 * first action of that side. A tap on the row while it is open closes it.
 */
export function SwipeRow({
    children,
    leading = [],
    trailing = [],
    actionWidth = 76,
    className,
    radius = 0,
}: {
    children: React.ReactNode;
    leading?: SwipeAction[];
    trailing?: SwipeAction[];
    actionWidth?: number;
    className?: string;
    radius?: number;
}) {
    const x = useMotionValue(0);
    const [width, setWidth] = useState(SCREEN.width);
    const [open, setOpen] = useState<"leading" | "trailing" | null>(null);
    const [armed, setArmed] = useState(false);
    // The click that ends a drag must not reach the row.
    const dragged = useRef(false);
    const full = width * 0.55;
    const leadW = leading.length * actionWidth;
    const trailW = trailing.length * actionWidth;
    const leadOpacity = useTransform(x, [0, 24], [0, 1]);
    const trailOpacity = useTransform(x, [-24, 0], [1, 0]);

    useEffect(() => x.on("change", (v) => setArmed(Math.abs(v) > full)), [x, full]);

    const settle = (to: number, side: typeof open) => {
        animate(x, to, { type: "spring", stiffness: 520, damping: 44 });
        setOpen(side);
    };
    const run = (action: SwipeAction, side: "leading" | "trailing") => {
        animate(x, side === "leading" ? width : -width, { duration: 0.22, ease: "easeIn" }).then(() => {
            action.onAction();
            x.set(0);
            setOpen(null);
        });
    };
    const onDragEnd = (_: unknown, info: PanInfo) => {
        // ponytail: a small push from speed only, so a quick short flick opens the actions instead of archiving.
        const v = x.get() + Math.max(-60, Math.min(60, info.velocity.x * 0.03));
        dragged.current = true;
        if (v < -full && trailing[0]) return run(trailing[0], "trailing");
        if (v > full && leading[0]) return run(leading[0], "leading");
        if (v < -trailW / 2 && trailW) return settle(-trailW, "trailing");
        if (v > leadW / 2 && leadW) return settle(leadW, "leading");
        settle(0, null);
    };

    // As in iOS, the actions share the revealed width; past the full-swipe point the first one takes it all.
    const shown = useTransform(x, (v) => Math.abs(v));
    const side = (actions: SwipeAction[], where: "leading" | "trailing") => (
        <motion.div className={`absolute inset-y-0 flex w-full ${where === "leading" ? "left-0" : "right-0 flex-row-reverse"}`} style={{ opacity: where === "leading" ? leadOpacity : trailOpacity }}>
            {actions.map((action, i) => (
                <SwipeButton key={action.id} action={action} shown={shown} count={actions.length} min={actionWidth} first={i === 0} armed={armed} where={where} onRun={() => run(action, where)} />
            ))}
        </motion.div>
    );

    return (
        <div ref={(node) => {
                if (node && node.offsetWidth !== width) setWidth(node.offsetWidth);
            }} className={`relative overflow-hidden ${className ?? ""}`} style={{ borderRadius: radius }}>
            {leading.length > 0 && side(leading, "leading")}
            {trailing.length > 0 && side(trailing, "trailing")}
            <motion.div
                drag="x"
                dragDirectionLock
                dragElastic={0.08}
                dragMomentum={false}
                dragConstraints={{ left: trailing.length ? -width : 0, right: leading.length ? width : 0 }}
                style={{ x, touchAction: "pan-y" }}
                onDragEnd={onDragEnd}
                onDragStart={() => (dragged.current = true)}
                onClickCapture={(e) => {
                    if (dragged.current) {
                        dragged.current = false;
                        e.stopPropagation();
                        return;
                    }
                    if (open) {
                        e.stopPropagation();
                        settle(0, null);
                    }
                }}
                className="relative"
            >
                {children}
            </motion.div>
        </div>
    );
}

function SwipeButton({ action, shown, count, min, first, armed, where, onRun }: { action: SwipeAction; shown: MotionValue<number>; count: number; min: number; first: boolean; armed: boolean; where: "leading" | "trailing"; onRun: () => void }) {
    const width = useTransform(shown, (v) => (armed ? (first ? v : 0) : Math.max(min, v / count)));
    return (
        <motion.button
            onClick={onRun}
            className="flex h-full shrink-0 items-center overflow-hidden text-[12px] font-medium text-white"
            style={{ background: action.color, width, justifyContent: armed && first ? (where === "leading" ? "flex-end" : "flex-start") : "center", padding: armed && first ? "0 26px" : 0 }}
        >
            <span className="flex w-[64px] flex-col items-center gap-[3px]">
                {action.icon}
                {action.label}
            </span>
        </motion.button>
    );
}

/** Text with its marks drawn: `code`, **bold** and [[file:line]]. Each design passes its own classes. */
export function Rich({ text, code, bold, file }: { text: string; code?: string; bold?: string; file?: string }) {
    return (
        <>
            {parseRich(text).map((span, i) =>
                span.type === "code" ? (
                    <code key={i} className={code}>
                        {span.value}
                    </code>
                ) : span.type === "bold" ? (
                    <strong key={i} className={bold}>
                        {span.value}
                    </strong>
                ) : span.type === "file" ? (
                    <span key={i} className={file}>
                        {span.value}
                    </span>
                ) : (
                    <span key={i}>{span.value}</span>
                ),
            )}
        </>
    );
}
