"use client";

import { useEffect, useState } from "react";
import { IdeProvider } from "./ide-state";

/** One design alone on a page, with the shared state. Sizes live in localStorage, so it renders only in the browser. */
export function Preview({ children }: { children: React.ReactNode }) {
    const [mounted, setMounted] = useState(false);
    useEffect(() => setMounted(true), []);
    if (!mounted) return null;
    return <IdeProvider>{children}</IdeProvider>;
}
