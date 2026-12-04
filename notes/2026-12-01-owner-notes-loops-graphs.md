# Owner notes, loops and graphs of agents, from 1 Dec 2026

Word for word, as PLAN.md section 7 asks. Numbered lg-1, so that they do not collide with the notes of other workspaces. What they answer is section 113 of `docs/TODO.md`.

## lg-1, 1 Dec 2026: what people mean by loops and graphs of agents

> what do poepl inthech talk about when they talk about their loops aof agent, sometimes graphs

Answer: a loop is one agent that works, a check that reads the result, and another round until the check passes (the Ralph loop, `/goal`, maker and checker). A graph is several steps drawn as boxes and arrows: in a chain, in parallel, with a router, or with an arrow back that makes a loop (LangGraph, Claude Code's workflows). "Graphs" also means charts, such as METR's chart of how long agents work alone. The owner's builder trains are already a graph with loops: builders in parallel, the gate as the check, the lead as the merge.

## lg-2, 1 Dec 2026: put it in the to-do list; can every agent do it?

> we should propose that in the todo.md do you know if we can do agent loop and graph with claude agent sdk, codex, opencode andtigravity etc...?

Answer: yes, in two ways. Each harness now has its own loop and sub-agents, for its own agent only. Bastion's engine already drives every agent the same way, so one runner in the engine gives loops and graphs to all of them, mixed. Antigravity on the owner's Google login is the exception: its terms refuse prompts written by another program. Section 113 of `docs/TODO.md`.

## lg-3, 1 Dec 2026: Chief on top

> anyway we're gonna have the chief on top right

Answer: yes. Chief draws the plan, picks the agents and the checks, and is woken when a box fails or needs the owner. The runner in the engine only keeps the order, so a run does not live in Chief's context. Added to section 113 of `docs/TODO.md`.
