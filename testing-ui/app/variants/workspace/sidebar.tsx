import { Archive, AudioLines, Blocks, Check, ChevronDown, ChevronsUpDown, CircleDashed, CircleDotDashed, Command, House, Inbox, Layers, MountainSnow, PanelLeft, Pin, Plus, Search, X, Zap } from "lucide-react";
import { useState } from "react";
import { groups, type Project } from "./sample";

export function Badge({ repo }: { repo: string }) {
    const Icon = repo === "bastion" ? Layers : repo === "fitfight" ? Zap : repo === "voice-agent" ? AudioLines : repo === "pitlane" ? MountainSnow : Blocks;
    return <span aria-hidden="true" className="ws-badge" data-repo={repo}><Icon/></span>;
}

export function Machine({ value, select, toggle, search }: {
    value: string; select: (id: string) => void; toggle: () => void; search: () => void;
}) {
    return <div className="ws-machine" data-local={value === "This Mac"}>
        <div className="ws-top">
            <svg width="25" height="25" aria-hidden="true" viewBox="0 0 24 24" fill="currentColor">
                <path d="M3 4h4v4h3V4h4v4h3V4h4v7H3zm0 9h18v7h-7v-4h-4v4H3z"/>
            </svg>
            <strong>Bastion</strong>
            <button title="Search workspaces" aria-label="Search workspaces" onClick={search}><Search/></button>
            <button title="Hide sidebar" aria-label="Hide sidebar" onClick={toggle}><PanelLeft/></button>
        </div>
        <label className="ws-machine-select">
            <i aria-hidden="true"/><span>{value}</span><ChevronsUpDown/>
            <select aria-label="Machine" value={value} onChange={event => select(event.target.value)}><option>14</option><option>This Mac</option></select>
        </label>
    </div>;
}

export function Navigation({ visit, current, count }: { visit: (id: string) => void; current: string; count: number }) {
    return <nav className="ws-nav" aria-label="Workspace navigation">
        {[
            { id: "home", text: "Home", icon: House }, { id: "needs", text: "Needs you", icon: Inbox },
            { id: "new", text: "New workspace", icon: Plus },
        ].map(({ id, text, icon: Icon }) => <button key={id} onClick={() => visit(id)} aria-label={text} title={text} aria-pressed={id === current}>
            <Icon/><span>{text}</span>{id === "needs" && count > 0 && <small>{count}</small>}{id === "new" && <kbd><Command/>N</kbd>}
        </button>)}
    </nav>;
}

export function ProjectList({ active, visit, search, closeSearch, archive, archived }: {
    active: string; visit: (id: string) => void; search: boolean; closeSearch: () => void; archive: (item: Project) => void; archived: string[];
}) {
    const [query, setQuery] = useState("");
    const [closed, setClosed] = useState<string[]>([]);
    const extra = groups.flatMap(group => group.items).filter(item => archived.includes(item.id));
    const visible = groups.map(group => ({...group, items: group.items.filter(item => !archived.includes(item.id))}));
    if (extra.length) visible.push({ title: "Archived", items: extra });
    const filtered = visible.map(group => ({...group, items: group.items.filter(item => !search || item.title.toLowerCase().includes(query.toLowerCase()))}));
    return <div className="ws-projects" data-demo="workspaces">
        {search && <div className="ws-search"><Search/><input autoComplete="off" name="query" aria-label="Filter workspaces" placeholder="Search workspaces…"
            ref={input => { if (input) input.focus(); }} value={query} onChange={e => setQuery(e.target.value)}/>
            <button aria-label="Clear search" onClick={() => { setQuery(""); closeSearch(); }}><X/></button></div>}
        {filtered.every(group => !group.items.length) && <p>No matching workspaces</p>}
        {filtered.map(({title, items}, i) => {
            const Icon = [Pin, CircleDotDashed, CircleDashed, Check, Archive][i];
            const open = search || !closed.includes(title);
            if (!items.length) return null;
            return <section key={title}>
                <button className="ws-category" aria-expanded={open} onClick={() => setClosed(open ? [...closed, title] : closed.filter(name => name !== title))}>
                    <Icon/>{title}<ChevronDown/>
                </button>
                {open && items.map(item => <div key={item.id} className="ws-item" data-active={active === item.id}>
                    <button onClick={() => visit(item.id)} title={item.title} aria-current={active === item.id ? "page" : undefined}>
                        <Badge repo={item.repo}/><span className="ws-work-name">{item.title}</span>
                    </button>
                    <button className="ws-archive" title={i === 4 ? "Restore" : "Archive"} aria-label={(i === 4 ? "Restore " : "Archive ") + item.title}
                        onClick={() => archive(item)}><Archive/></button>
                </div>)}
            </section>;
        })}
    </div>;
}
