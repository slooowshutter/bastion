"use client";

// /jarvis: the demo of docs/TODO.md 107, Jarvis on the Mac. It wears the Notion theme without saving it, so the main
// page keeps the owner's own theme.

import { useEffect, useState } from "react";
import { setTheme, ThemeExplorer } from "../variants/theme-explorer";
import { Jarvis } from "./jarvis";

export default function JarvisPage() {
    const [mounted, setMounted] = useState(false);
    useEffect(() => {
        setTheme("notion", false);
        setMounted(true);
    }, []);
    if (!mounted) return null;
    return (
        <>
            <ThemeExplorer hidden />
            <Jarvis />
        </>
    );
}
