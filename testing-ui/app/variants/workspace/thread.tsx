import { ArrowUp, Check, ChevronDown, ChevronRight, Copy, FileText, Globe, Image, Minus, PencilLine, Plus, Search, Terminal, Users, Wrench, X } from "lucide-react";
import { useState } from "react";
import { efforts, models } from "../../shared/data";
import { files, reply, tools, type Step } from "./sample";

const marks = { Search, Read: FileText, "Read image": Image, Agent: Users, Edit: PencilLine, Bash: Terminal };

export function FileMark({ image }: { image?: boolean }) {
    return image ? <Image className="ws-img-mark" /> : <svg className="ws-swift" viewBox="0 0 20 20" fill="none" aria-hidden="true">
        <path fill="currentColor" d="M12.5 1.7c4.4 3.2 6 7.3 4.3 11 1.3 1.7 1.7 3.3 1.1 5.2-1.6-2.8-3.1-2.8-5.3-2-4.1 1.8-8.6-.9-11.4-5.4 3.3 2.2 5.9 2.8 9.4 1.7C7.2 9.6 4.2 6.1 1.8 2.8 5.1 5.7 7.6 7.1 9.1 8 8.3 7 6.5 4.7 5.4 3c3.4 3.1 6 4.8 8 5.9.9-2.1.5-4.8-.9-7.2Z" />
    </svg>;
}

type Reveal = (file: number) => void;

type Details = { details: Record<number, boolean>; onDetail: (id: number, value: boolean) => void };

function Tool({ step, reveal, id, details, onDetail }: { step: Step; reveal: Reveal; id: number } & Details) {
    const Icon = marks[step.kind];
    return <details className="ws-step" open={details[id] ?? false} onToggle={event => onDetail(id, event.currentTarget.open)}>
        <summary>
            <span className="ws-step-icon"><Icon/><Plus/><Minus/></span>
            <span>{step.kind}</span>
            {"file" in step ? <button className="ws-chip" onClick={e => {e.preventDefault(); reveal(step.file);}}>
                <FileMark />{step.title}
            </button> : <code>{step.kind === "Read image" && <FileMark image/>}{step.title}</code>}
            {step.kind === "Edit" && <span className="ws-delta"><ins>+{files[step.file].plus}</ins><del>−{files[step.file].minus}</del></span>}
        </summary>
        <pre>{step.kind === "Bash" && "$ " + step.title + "\n"}{step.output}</pre>
    </details>;
}

function Activity({ start, end, expanded, toggle, reveal, ...details }: {
    start: number; end: number; expanded: boolean; toggle: () => void; reveal: Reveal;
} & Details) {
    const steps = tools.slice(start, end);
    const agents = steps.filter(s => s.kind === "Agent").length;
    return <section className="ws-activity" data-demo={start ? "edits" : "tools"}>
        <button className="ws-summary" aria-expanded={expanded} onClick={toggle}>
            <Wrench/><span>{steps.length} tools, {start ? "1 message" : "2 messages"}{agents > 0 && ", 1 subagent"}</span>
            <span className="ws-symbols">{Array.from(new Set(steps.map(s => s.kind))).map(kind => {
                const Icon = marks[kind];
                return <Icon key={kind} />;
            })}</span>
            <ChevronRight className="ws-caret"/>
        </button>
        {expanded && <div className="ws-steps">
            <p>{start ? "I’ll update the filter and check that switching it keeps your selection." : "I’ll check how Bastion recognizes workspaces that are already here."}</p>
            {steps.map((step, index) => <div key={step.title}>
                {!start && index === 4 && <p>The existing importer already matches each workspace by repository and path.</p>}
                <Tool step={step} reveal={reveal} id={start + index} {...details}/>
            </div>)}
        </div>}
    </section>;
}

export function Thread({ reveal, open, toggle, notify, ...details }: {
    reveal: Reveal; open: boolean[]; toggle: (index: number) => void; notify: (message: string) => void;
} & Details) {
    const [copied, copy] = useState(false);
    async function copyReply() {
        try {
            await navigator.clipboard.writeText(reply);
            copy(true);
            setTimeout(() => copy(false), 1800);
        } catch (error) {
            console.warn("Clipboard access failed", error);
            notify("Select the reply and press ⌘C to copy it.");
        }
    }
    return <>
        <div className="ws-prompt">Can we import workspaces from Conductor without creating duplicates?</div>
        <Activity {...details} start={0} end={6} expanded={open[0]} toggle={() => toggle(0)} reveal={reveal} />
        <p>Yes. Bastion can match each workspace by repository and path. It skips any you’ve already imported and leaves Conductor untouched.</p>
        <div className="ws-prompt">Show only active workspaces by default. Keep the others one click away.</div>
        <Activity {...details} start={6} end={9} expanded={open[1]} toggle={() => toggle(1)} reveal={reveal} />
        <div className="ws-answer">
            <h2>{reply.split(". ")[0]}.</h2>
            <p>You’ll see <strong>14 of 26 workspaces</strong> when you open <strong>Settings → Import</strong>. Turn on <strong>Show archived</strong> to see the other 12. Your selection stays intact when you switch filters.</p>
            <div className="ws-receipt">
                <button onClick={copyReply} title={copied ? "Copied" : "Copy reply"} aria-label="Copy reply">{copied ? <Check/> : <Copy/>}</button>
                <span>Opus 5.5</span><span>2:18 PM</span>
            </div>
        </div>
    </>;
}

export function Composer({ value, change, send, model, pick, effort, setEffort, machine }: {
    value: string; change: (draft: string) => void; send: () => void;
    model: string; pick: (model: string) => void; effort: string; setEffort: (name: string) => void; machine: string;
}) {
    const [attachment, attach] = useState("");
    return <footer className="ws-foot">
        <form className="ws-composer" onSubmit={e => { e.preventDefault(); send(); attach(""); }}>
            {attachment && <button className="ws-attachment" type="button" onClick={() => attach("")}><FileText/>{attachment}<X/></button>}
            <textarea name="draft" rows={1} placeholder="Ask a follow-up…" aria-label="Ask a follow-up" value={value}
                onChange={event => change(event.target.value)} onKeyDown={event => {
                    if (event.key === "Enter" && !event.nativeEvent.isComposing && !event.shiftKey) {
                        event.preventDefault();
                        event.currentTarget.form?.requestSubmit();
                    }
                }} />
            <div className="ws-controls">
                <label className="ws-attach" title="Attach file"><Plus/><input type="file" aria-label="Attach file" onChange={event => {
                    attach(event.target.files?.[0]?.name ?? "");
                    event.target.value = "";
                }}/></label>
                <label>{model}<ChevronDown/><select aria-label="Model" value={model} onChange={e => pick(e.target.value)}>
                    {models.map(option => <option key={option.id}>{option.name}</option>)}
                </select></label>
                <label>{effort}<ChevronDown/><select aria-label="Effort" value={effort} onChange={e => setEffort(e.target.value)}>
                    {efforts.map(option => <option key={option}>{option}</option>)}
                </select></label>
                <span className="ws-run"><Globe/>Runs on {machine}</span>
                <button className="ws-send" aria-label="Send message" disabled={!value.trim()}><ArrowUp/></button>
            </div>
        </form>
    </footer>;
}
