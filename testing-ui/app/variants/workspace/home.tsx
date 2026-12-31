import { ArrowUpRight, CircleAlert, GitPullRequest, Plus, Terminal } from "lucide-react";
import { workspaces } from "../../shared/data";
import { Badge } from "./sidebar";
import type { Project } from "./sample";

type Props = {
    projects: Project[];
    inbox: Project[];
    onlyInbox: boolean;
    visit: (id: string) => void;
};

export function Home({ projects, inbox, onlyInbox, visit }: Props) {
    const working = projects.filter(item => item.agent === "working");
    const recent = projects.filter(item => !working.includes(item) && !inbox.includes(item));
    const order = workspaces.map(item => item.id);
    recent.sort((a, b) => order.indexOf(a.id) - order.indexOf(b.id));
    function list(title: string, items: Project[], queue = false) {
        return <section>
            <h3>{title}<small>{items.length}</small></h3>
            {items.length === 0 && <p>{queue ? "You’re all caught up." : "No workspaces here yet."}</p>}
            {items.map(item => {
                const Icon = item.agent === "error" ? CircleAlert : item.agent === "needs-you" ? Terminal : GitPullRequest;
                return <button key={item.id} onClick={() => visit(item.id)} data-agent={item.agent}>
                    {queue ? <Icon/> : <Badge repo={item.repo}/>}
                    <span><strong>{item.title}</strong><small>{item.preview}</small></span>
                    <time>{item.updated}</time><ArrowUpRight/>
                </button>;
            })}
        </section>;
    }

    return <div className="ws-home">
        <header><h2>{onlyInbox ? "Needs you" : "Today"}</h2>
            <button onClick={() => visit("new")}><Plus/>New workspace</button>
        </header>
        <div className="ws-queues" data-demo="home">
            {list("For review", inbox, true)}
            {!onlyInbox && list("Agents at work", working)}
        </div>
        {!onlyInbox && list("Recent workspaces", recent)}
    </div>;
}
