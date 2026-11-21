"use client";

// <AuiTheme>: every affectUI item inside it wears the theme the app wears (colors, lines, radii, face, accent).
// The class "dark" gives the items their dark values; "aui-theme" sets the shared --aui-* variables (aui-theme.css)
// and re-declares each item's own colors from the theme (aui-theme.generated.css, written by scripts/aui-sync.mjs).

import type { CSSProperties, ReactNode } from "react";
import "./aui-theme.generated.css";
import "./aui-theme.css";

export function AuiTheme({ children, className, style }: { children: ReactNode; className?: string; style?: CSSProperties }) {
    return (
        <div className={`aui-theme dark${className ? ` ${className}` : ""}`} style={style}>
            {children}
        </div>
    );
}
