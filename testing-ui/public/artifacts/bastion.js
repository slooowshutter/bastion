// The small library Bastion adds to an artifact (docs/TODO.md 94 and 109). The page asks the app around it, by a
// message between windows, and gets back only the answer: it reaches no other site, no storage and no key.
//
//   Keys of the Vault (109): the page names a key, and Bastion makes the call with it. The app asks the owner the
//   first time and holds a cap in dollars for each day.
//     const answer = await bastion.api("openrouter", "/api/v1/chat/completions", { model, messages });
//
//   Reads: what the page said it reads when it was saved. The owner sees each one beside the page and can turn it off.
//     const { rows, total } = await bastion.sql("pg-prod", "select status from fights");   one SELECT or WITH, read only
//     await bastion.workspace();     the workspace the page belongs to
//     await bastion.workspaces();    every workspace
//     await bastion.agents();        every agent, with what it cost today
//     await bastion.open(id);        opens a workspace in Bastion
(() => {
    const waiting = new Map();
    let next = 1;
    addEventListener("message", (event) => {
        if (event.source !== parent) return;
        const reply = event.data;
        if (!reply || (reply.type !== "bastion.api.reply" && reply.type !== "bastion.read.reply")) return;
        const call = waiting.get(reply.id);
        if (!call) return;
        waiting.delete(reply.id);
        if (reply.ok) call.resolve(reply.data);
        else call.reject(new Error(reply.error));
    });
    const ask = (message, outside) => {
        if (parent === window) return Promise.reject(new Error(outside));
        return new Promise((resolve, reject) => {
            const id = next++;
            waiting.set(id, { resolve, reject });
            parent.postMessage({ ...message, id }, "*");
        });
    };
    const read = (tool, args = {}) => ask({ type: "bastion.read", tool, args }, "Open this page in Bastion to read its data.");
    window.bastion = Object.freeze({
        api: (key, path, body) => ask({ type: "bastion.api", key, path, body }, "Open this page in Bastion to use your keys."),
        sql: (connection, query) => read("sql", { connection, query }),
        workspace: (id) => read("workspace", { id }),
        workspaces: () => read("workspaces"),
        agents: () => read("agents"),
        open: (id) => read("open", { id }),
    });
})();
