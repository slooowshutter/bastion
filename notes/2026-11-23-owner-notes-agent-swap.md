# Owner notes, changing the agent of a chat, from 23 Nov 2026

Each message of the owner about changing the agent of a chat in the middle, word for word, from a chat on 23 Nov (workspace papeete). Numbered swap-1, so that they do not collide with the notes of other workspaces. The design is in `docs/TODO.md` section 85, the contract in `CONTRACTS-14.md`.

## swap-1, 23 Nov 2026: is there a rule against it?

> do we really have smething tha says we cna't swap the models together mid convo? like claude to codex to opencode to codex to claude?

Answer: yes, one line: "The agent of a chat never changes" (CONTRACTS-5.md 3.3), a cut of part 5 to keep it small. The model changes inside one agent (CONTRACTS-5.md 11.3); `run_agent` lets one agent ask another for one task (CONTRACTS-4.md 13).

## swap-2, 23 Nov 2026

> when are we planning to work on it?

Answer: not planned. It was in no part of PLAN.md and in no section of `docs/TODO.md`.

## swap-3, 23 Nov 2026

> let's work on it then?

Answer: recorded as a to-do with a full design (PR #110): an agent new to the chat gets a text of the chat that the engine writes; an agent that comes back continues its own session. Five open questions, each with a proposed answer.

## swap-4, 23 Nov 2026: the numbers

> what are 82/76/77?

Answer: 76 is the iOS Simulator inside Pitwall, 77 is Bastion in a web browser. 82 was the guess for this one, but PR #107 holds 82 and 83. Then other workspaces turned out to hold 81 (part 12, yellowknife) and 84 (apia), so this one is section 85.

## swap-5, 23 Nov 2026: the status of the PR, and the plan

> why is this pr "in review' it shoudl be in progress eh i dont like having it there ...
>
> okay then let's plan anyway this pr to implement this

Answer: the workspace is set to in progress and PR #110 is a draft. No answer came on the five open questions of 85.7, so the proposed answers hold (silence means agreed). The plan is part 14: `CONTRACTS-14.md` and its cards, in this PR.
