import type { Slots } from "./layouts";

export function Focus(s: Slots) {
    return <div className="ws-frame focus">
        <aside className="ws-side">{s.machine}{s.nav}{s.projects}{s.profile}</aside>
        <main className="ws-center">{s.header}{s.thread}{s.composer}</main>
        {s.review}
    </div>;
}
