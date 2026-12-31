import type { Slots } from "./layouts";

export function Ink(s: Slots) {
    return <div className="ws-frame ink">
        <aside className="ws-side">{s.machine}{s.nav}{s.projects}{s.profile}</aside>
        <main className="ws-center">{s.header}<div className="ws-book">{s.thread}{s.composer}</div></main>
        {s.review}
    </div>;
}
