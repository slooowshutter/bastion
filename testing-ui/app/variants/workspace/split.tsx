import type { Slots } from "./layouts";

export function Split(s: Slots) {
    return <div className="ws-frame split">
        <aside className="ws-side"><div className="ws-rail">{s.nav}{s.profile}</div>
            <div className="ws-tree">{s.machine}{s.projects}</div></aside>
        <main className="ws-center">{s.header}{s.thread}{s.composer}</main>
        {s.review}
    </div>;
}
