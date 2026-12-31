"use client";

// Small things every variant of the landing page may use. Nothing here has a look of its own beyond the theme.

import { BastionIcon } from "../shared/bastion-icon";
import type { CSSProperties } from "react";
import { setTheme, themes, useTheme } from "../variants/theme-explorer";

/** An agent's own 3 by 3 pattern, mirrored left to right, from its id: the same face affectUI's Avatar draws. */
export function markPattern(id: string): number[] {
    let h = 0;
    for (const c of id) h = (h * 31 + c.charCodeAt(0)) >>> 0;
    for (let k = 0; k < 64; k++) {
        const bits = (h >> (k % 26)) & 63;
        const cells = [0, 1, 2].flatMap((row) => {
            const a = (bits >> (row * 2)) & 1;
            const b = (bits >> (row * 2 + 1)) & 1;
            return [a, b, a];
        });
        if (cells.filter(Boolean).length >= 5) return cells;
        h = (h * 1103515245 + 12345) >>> 0;
    }
    return [1, 0, 1, 0, 1, 0, 1, 0, 1];
}

const WAVE = [0, 120, 240, 120, 240, 360, 240, 360, 480];

/**
 * The agent's pixel mark at any size: affectUI's Avatar stops at 40 px, a landing page wants it at 400.
 * `size` is the side of the tile: px as a number, or any CSS length ("0.86em"). `tile` draws the rounded tile behind the mark.
 * `working` makes it twinkle in a wave.
 */
export function AgentMark({ seed, size, color = "var(--theme-accent)", working = false, tile = true, className, style }: { seed: string; size: number | string; color?: string; working?: boolean; tile?: boolean; className?: string; style?: CSSProperties }) {
    if (seed === "bastion") {
        return <BastionIcon size={size} aria-label="Bastion" className={className} style={{ display: "inline-block", flex: "none", borderRadius: "19%", ...style }} />;
    }
    const cells = markPattern(seed);
    const side = typeof size === "number" ? `${size}px` : size;
    const square = `calc(var(--mark) * ${tile ? 0.135 : 0.28})`;
    return (
        <span
            className={className}
            role="img"
            aria-label={`The mark of ${seed}`}
            style={
                {
                    "--mark": side,
                    display: "inline-grid",
                    placeItems: "center",
                    width: "var(--mark)",
                    height: "var(--mark)",
                    flex: "none",
                    borderRadius: "calc(var(--mark) * 0.3)",
                    background: tile ? "linear-gradient(var(--theme-raised), color-mix(in srgb, var(--theme-raised) 70%, var(--theme-window)))" : undefined,
                    boxShadow: tile ? "inset 0 0 0 1px var(--theme-line)" : undefined,
                    ...style,
                } as CSSProperties
            }
        >
            <style href="landing-agent-mark" precedence="default">{`
                @keyframes landing-mark { 0%, 100% { opacity: 1; } 50% { opacity: 0.2; } }
                .landing-mark[data-working] i { animation: landing-mark 1.2s ease-in-out infinite both; }
                .landing-mark[data-working] i:not([data-on]) { opacity: 0.14; animation-name: none; }
                @media (prefers-reduced-motion: reduce) { .landing-mark[data-working] i { animation: none; } }
            `}</style>
            <span className="landing-mark" data-working={working ? "" : undefined} aria-hidden style={{ display: "grid", gridTemplateColumns: `repeat(3, ${square})`, gridAutoRows: square, gap: `calc(${square} * 0.5)` }}>
                {cells.map((on, index) => (
                    <i key={index} data-on={on ? "" : undefined} style={{ borderRadius: `calc(${square} / 4)`, background: color, opacity: on ? 1 : 0, animationDelay: `${WAVE[index]}ms` }} />
                ))}
            </span>
        </span>
    );
}

/** Every theme as a swatch. A click changes the theme of the page and of the app inside it, at once. */
export function ThemeSwatches({ className, size = 28 }: { className?: string; size?: number }) {
    const active = useTheme();
    return (
        <div className={className} role="radiogroup" aria-label="Theme" style={{ display: "flex", flexWrap: "wrap", gap: Math.round(size * 0.3) }}>
            {themes.map((theme) => {
                const [windowColor, sheet, , , , accent] = theme.colors;
                const selected = theme.id === active;
                return (
                    <button
                        key={theme.id}
                        type="button"
                        role="radio"
                        aria-checked={selected}
                        aria-label={theme.name}
                        title={theme.name}
                        onClick={() => setTheme(theme.id)}
                        style={{
                            width: size,
                            height: size,
                            borderRadius: size * 0.32,
                            background: `linear-gradient(135deg, ${sheet} 0 50%, ${windowColor} 50% 100%)`,
                            boxShadow: selected ? `0 0 0 2px var(--theme-window), 0 0 0 3.5px ${accent}` : "inset 0 0 0 1px rgba(255,255,255,0.14)",
                            position: "relative",
                            cursor: "pointer",
                            transition: "transform 150ms, box-shadow 150ms",
                            transform: selected ? "scale(1.08)" : undefined,
                        }}
                    >
                        <span aria-hidden style={{ position: "absolute", right: size * 0.18, bottom: size * 0.18, width: size * 0.26, height: size * 0.26, borderRadius: 999, background: accent }} />
                    </button>
                );
            })}
        </div>
    );
}

/** The name of the theme in front, for a caption beside the swatches. */
export function useThemeName(): string {
    const active = useTheme();
    return themes.find((theme) => theme.id === active)?.name ?? "";
}
