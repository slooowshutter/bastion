import { Check, ChevronDown, ChevronRight, CircleCheck, Folder, GitBranch, ListChecks, Maximize2, Minus, PanelRightClose, Terminal } from "lucide-react";
import { useState } from "react";
import { changes, checks, files } from "./sample";
import { FileMark } from "./thread";

export const tabs = ["Changes", "Files", "Checks"] as const;
export type Tab = (typeof tabs)[number];

export function Inspector({ branch, tab, select, file, choose, dismiss }: {
    branch: string; tab: Tab; select: (next: Tab) => void; file: number; choose: (index: number) => void; dismiss: () => void;
}) {
    const [expanded, expand] = useState(true);
    const [terminal, setTerminal] = useState(true);
    const [large, maximize] = useState(false);
    const selected = files[file];
    const changeList = tab === "Changes";
    return <aside className="ws-review" aria-label="Workspace inspector">
        <div className="ws-inspect-head"><GitBranch/><span>{branch}</span>
            <span className="ws-delta"><ins>+{changes.plus}</ins><del>−{changes.minus}</del></span>
            <button title="Close inspector" aria-label="Close inspector" onClick={dismiss}><PanelRightClose/></button>
        </div>
        <div className="ws-tabs">{tabs.map(name => <button key={name} onClick={() => select(name)} aria-pressed={tab === name}>{name}
            {name === "Changes" && <span>{files.length}</span>}</button>)}</div>
        <div className="ws-inspect-body">
        {tab === "Checks" ? <div className="ws-checks">
            <h3><ListChecks/>All checks passed</h3>
            {checks.map(check => <div key={check}><CircleCheck/>{check}</div>)}
        </div> : <>
            <div className="ws-files">{files.map((item, index) => <button key={item.name} aria-pressed={index === file} onClick={() => { choose(index); expand(true); }}>
                <FileMark/><span>{item.name}</span>
                {changeList ? <span className="ws-delta"><ins>+{item.plus}</ins><del>−{item.minus}</del></span> : <small><Folder/>{item.folder}</small>}
            </button>)}</div>
            <section className="ws-diff">
                <button aria-expanded={expanded} onClick={() => expand(!expanded)}>
                    {expanded ? <ChevronDown/> : <ChevronRight/>}{selected.folder} / <b>{selected.name}</b>
                </button>
                {expanded && <div tabIndex={0} role="region" aria-label="File preview" className="ws-code">
                    {selected.diff.filter(line => changeList || line[0] !== "-").map((line, i) => <div key={i} data-sign={changeList ? line[0] : " "}>
                        <span>{selected.line+i}</span><b>{changeList ? line[0] : " "}</b>
                        <code>{line.slice(1).split(/\b(struct|let|var|true|false|func|return|if)\b/g).map((part,k) =>
                            k % 2 ? <em key={k}>{part}</em> : part
                        )}</code>
                    </div>)}
                </div>}
            </section>
        </>}
        </div>
        <div className={"ws-console" + (large && terminal ? " is-large" : "")}>
            <div>
                <button onClick={() => setTerminal(!terminal)} aria-expanded={terminal}><Terminal/>Terminal</button>
                <button aria-label={large ? "Restore terminal" : "Expand terminal"} onClick={() => { setTerminal(true); maximize(!large); }}><Maximize2/></button>
                <button aria-label={terminal ? "Hide terminal" : "Show terminal"} onClick={() => setTerminal(!terminal)}>{terminal ? <Minus/> : <ChevronDown/>}</button>
            </div>
            {terminal && <div className="ws-log">
                <code><b>❯</b> swift test --filter ImportTests</code>
                <code>Build complete! (2.8s)</code>
                <code className="ws-pass"><Check/> 4 tests passed in 0.38s</code>
                <code><b>❯</b> <i/></code>
            </div>}
        </div>
    </aside>;
}
