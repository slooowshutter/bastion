"use client";

import { ChevronRight, GitBranch, MessageSquare, PanelLeft, PanelRight, Plus } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { models } from "../../shared/data";
import { designs } from "./layouts";
import { groups, type Project } from "./sample";
import { Machine, Navigation, ProjectList } from "./sidebar";
import { Composer, Thread } from "./thread";
import { Home } from "./home";
import { Inspector, type Tab } from "./inspector";
import { Switcher } from "./switcher";

const all = groups.flatMap(group => group.items);
const key = "workspace.variant";
const titles: Record<string, string> = { home: "Home", needs: "Needs you", new: "New workspace" };

export default function WorkspaceExplorer() {
    const [spotlight, highlight] = useState("");
    const [active, setActive] = useState(0);
    const [current, setCurrent] = useState("import");
    const [machine, setMachine] = useState("14");
    const [panel, setPanel] = useState<boolean>();
    const [side, setSide] = useState(true);
    const [mobile, setMobile] = useState(false);
    const [drawer, setDrawer] = useState(false);
    const [search, setSearch] = useState(false);
    const [archived, setArchived] = useState<string[]>([]);
    const [tab, select] = useState<Tab>("Changes");
    const [file, choose] = useState(0);
    const [open, expand] = useState([false, true]);
    const [details, setDetails] = useState<Record<number, boolean>>({});
    const [model, pick] = useState(models[0].name);
    const [effort, setEffort] = useState("High");
    const [drafts, setDrafts] = useState<Record<string, string>>({});
    const [notes, setNotes] = useState<Record<string, string[]>>({});
    const [notice, notify] = useState("");
    const design = designs[active];
    const project = all.find(item => item.id === current);
    const visible = all.filter(item => !archived.includes(item.id));
    const inbox = visible.filter(item => item.agent === "needs-you" || item.agent === "error" || (item.status === "in-review" && item.agent === "idle"));
    const home = current === "home" || current === "needs";
    const showSidebar = mobile ? drawer : side;
    const showPanel = Boolean(project && (panel ?? (design.review && !mobile)));
    const main = useRef<HTMLDivElement>(null);
    const scrollPosition = useRef(0);

    useEffect(() => {
        function size() {
            setMobile(window.innerWidth < 960);
            setPanel(undefined);
            setDrawer(false);
        }
        size();
        const match = window.matchMedia("(max-width: 959px)");
        match.addEventListener("change", size);
        function read() {
            const params = new URLSearchParams(location.search);
            const target = params.get("show") ?? (location.protocol === "file:" ? "dashboard:home" : null);
            if (target === "dashboard:home") setCurrent("home");
            if (target === "chat:tools") expand([true, false]);
            if (target === "sidebar:workspaces" && match.matches) setDrawer(true);
            highlight(target ?? "");
            try {
                const id = params.get("v") ?? localStorage.getItem(key);
                setActive(Math.max(0, designs.findIndex(entry => entry.id === id)));
            } catch (error) { console.warn("Could not read the selected design", error); }
        }
        read();
        window.addEventListener("popstate", read);
        return () => { match.removeEventListener("change", size); window.removeEventListener("popstate", read); };
    }, []);

    useEffect(() => {
        if (!spotlight) return;
        const timer = setTimeout(() => highlight(""), 3200);
        return () => clearTimeout(timer);
    }, [spotlight]);

    useEffect(() => {
        if (!notice) return;
        const timer = setTimeout(() => notify(""), 2400);
        return () => clearTimeout(timer);
    }, [notice]);

    useEffect(() => {
        if (main.current) main.current.scrollTop = scrollPosition.current;
    }, [active, current]);

    function switchDesign(index: number) {
        scrollPosition.current = main.current?.scrollTop ?? 0;
        setActive(index);
        setPanel(undefined);
        highlight("");
        // Local files cannot replace their query string in every browser.
        if (location.protocol !== "file:") {
            const url = new URL(location.href);
            url.searchParams.set("v", designs[index].id);
            url.searchParams.delete("show");
            window.history.replaceState(null, "", url);
        }
        try { localStorage.setItem(key, designs[index].id); }
        catch (error) { console.warn("Could not save your design selection", error); }
    }

    function visit(id: string) {
        setCurrent(id);
        highlight("");
        setDrawer(false);
        setPanel(undefined);
        setSearch(false);
        scrollPosition.current = 0;
    }

    function archive(item: Project) {
        const restoring = archived.includes(item.id);
        setArchived(restoring ? archived.filter(id => id !== item.id) : [...archived, item.id]);
        if (!restoring && current === item.id) visit("home");
        notify(restoring ? "Workspace restored" : "Workspace moved to Archived");
    }

    function showSearch() {
        setSearch(true);
        setSide(true);
        setDrawer(true);
    }

    useEffect(() => {
        function keydown(event: KeyboardEvent) {
            if (event.key === "Escape") {
                setDrawer(false);
                setSearch(false);
                if (window.innerWidth < 960) setPanel(false);
            }
            if (event.metaKey || event.ctrlKey) {
                if (event.key === "k") { event.preventDefault(); showSearch(); }
                if (event.key === "n") { event.preventDefault(); visit("new"); }
            }
        }
        window.addEventListener("keydown", keydown);
        return () => window.removeEventListener("keydown", keydown);
    }, []);

    const draft = drafts[current] ?? "";
    function change(value: string) { setDrafts({ ...drafts, [current]: value }); }
    function send() {
        if (!draft.trim()) return;
        setNotes({ ...notes, [current]: [...(notes[current] ?? []), draft.trim()] });
        change("");
        notify("Preview only. No message was sent to an agent.");
        requestAnimationFrame(() => { if (main.current) main.current.scrollTop = main.current.scrollHeight; });
    }
    function reveal(index: number) {
        choose(index);
        select("Changes");
        setPanel(true);
    }

    const layout = design.layout;
    const overlay = mobile && (drawer || showPanel);
    return <div className="ws-explorer" data-show={spotlight} data-sidebar={showSidebar} data-review={showPanel}>
        <a className="ws-skip" href="#conversation">Skip to conversation</a>
        {overlay && <button className="ws-backdrop" aria-label="Close panel" onClick={() => {setDrawer(false); setPanel(false);}}/>}
        {layout({
            machine: <Machine value={machine} select={setMachine} toggle={() => mobile ? setDrawer(false) : setSide(false)} search={showSearch}/>,
            nav: <Navigation current={current} visit={visit} count={inbox.length}/>,
            projects: <ProjectList active={current} visit={visit} archive={archive} archived={archived} search={search} closeSearch={() => setSearch(false)}/>,
            profile: <div className="ws-profile"><span>ML</span><strong>Marc</strong><small>Personal</small></div>,
            header: <header className="ws-header">
                {!showSidebar && <button aria-label="Show sidebar" title="Show sidebar" onClick={() => mobile ? setDrawer(true) : setSide(true)}><PanelLeft/></button>}
                {project && <span className="ws-repo">{project.repo}<ChevronRight/></span>}
                <h1>{project?.title ?? titles[current]}</h1>
                {project && <span className="ws-branch"><GitBranch/>{project.branch.split("/").pop()}</span>}
                <div className="ws-actions">
                    <button aria-label="New workspace" title="New workspace" onClick={() => visit("new")}><Plus/></button>
                    {project && <button aria-label="Workspace inspector" aria-pressed={showPanel} title="Toggle workspace inspector" onClick={() => setPanel(!showPanel)}><PanelRight/></button>}
                </div>
            </header>,
            thread: <div className="ws-scroll" ref={main} id="conversation" tabIndex={-1}>
                <article className="ws-thread">
                    {home ? <Home projects={visible} inbox={inbox} onlyInbox={current === "needs"} visit={visit}/> :
                        current === "import" ? <Thread open={open} reveal={reveal} notify={notify}
                            details={details} onDetail={(id, value) => setDetails(prev => prev[id] === value ? prev : { ...prev, [id]: value })}
                            toggle={index => expand(open.map((value, i) => index === i ? !value : value))}/> :
                        <div className="ws-start"><MessageSquare/><h2>{project?.title ?? "New workspace"}</h2><p>{project?.preview ?? "What would you like to work on?"}</p></div>}
                    {notes[current]?.map((note, i) => <div key={i} className="ws-prompt">{note}</div>)}
                </article>
            </div>,
            composer: !home && <Composer value={draft} change={change} send={send} model={model} pick={pick} effort={effort} setEffort={setEffort} machine={machine}/>,
            review: showPanel && project && <Inspector branch={project.branch} tab={tab} select={select} file={file} choose={choose} dismiss={() => setPanel(false)}/>,
        })}
        {notice && <span role="status" className="ws-toast">{notice}</span>}
        <Switcher active={active} select={switchDesign}/>
    </div>;
}
