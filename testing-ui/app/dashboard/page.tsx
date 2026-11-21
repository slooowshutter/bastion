"use client";

import { DashboardStandalone } from "./shell";

// /dashboard: the Dashboard alone in its window. ?page=<id> sets the page, &bare hides the theme picker (screenshots).
export default function Route() {
    return <DashboardStandalone />;
}
