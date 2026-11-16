// What the tour asks of the app at one moment. Every field is a state to reach, not a click to replay,
// so a visitor can scroll back and forth, or click around in the app, and the next beat still lands right.

import type { DashboardPageId } from "../dashboard";
import type { SectionId } from "../variants/v11-settings";

export type Shot = {
    /** The workspace in front. */
    workspace?: string;
    /** Puts the workspace back as on load, so its agent waits for an answer again. Applied once, on the way in. */
    fresh?: boolean;
    /** Back to the first arrangement of the dock. Applied once, on the way in. */
    layout?: "default";
    /** Tabs to bring forward, by panel id: "chat:tie-rule", "changes", "checks", "search", "files", "term:tests". */
    front?: string[];
    /** A tab that takes the whole window. Left out: no tab does. */
    maximize?: string;
    /** A Data page opened as a tab, by its id: "home", "sql-structure", "redis-keys". */
    data?: string;
    /** The Dashboard tab, on this page. */
    dashboard?: DashboardPageId;
    /** The file whose diff the Changes tab shows. */
    change?: string;
    /** A file opened in the editor, with a line that flashes. */
    file?: { path: string; line?: number };
    /** The text in the Search tab. */
    search?: string;
    /** The tool groups of the chat that are open, by their key ("m2-1"). */
    tools?: string[];
    /** The command bar, open with this text. Left out: closed. */
    palette?: string;
    /** The Settings window, on this section. Left out: closed. */
    settings?: SectionId;
};

/** What the landing page calls inside the frame. */
export type Demo = {
    apply: (shot: Shot) => Promise<void>;
    /** True while the visitor drives the app: the wheel then scrolls the app's own panels, not the page. */
    free: boolean;
};

export const ONCE: (keyof Shot)[] = ["fresh", "layout"];
