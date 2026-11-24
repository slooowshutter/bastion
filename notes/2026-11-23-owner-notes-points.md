# Owner notes, every point of a voice note done and checked, from 23 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered pt-1, so that they do not collide with the notes of other workspaces. The design is in `docs/TODO.md` section 101.

## pt-1, 23 Nov 2026: ten points of recorded feedback, done in full and checked by the parent agent

> when i record myself and give 10 points of feedback in recording then it should make a list with al 10 points and tell the agent to do it. can we pass this in context somehow tell teh agent do to them all thill done and verified by parent agent ?

Answer: yes, added as `docs/TODO.md` section 101, before "Still to do for this list", which became 102 (99 and 100 are held by PRs #122 and #123). The recording becomes a numbered list, each point with the owner's own words and one line of "done means", shown for 5 seconds before it is sent. The engine keeps the list, not the chat: it is in the first prompt, the agent marks points with tools on the `pitwall` MCP server, and the open points are sent again after each compaction, so they never fall out of the context. When a turn ends with points open, the engine pushes the agent again (a Stop hook done by the engine, so it works for Codex and OpenCode too), at most 3 pushes that close nothing. Then the parent (the workspace agent of 99, or a Reviewer chat until 99 exists) checks each point in a fresh context, against the owner's words, with proof; misses go back, up to 3 rounds, then to "Needs you". The owner gets one list with ✅, 🟠 and 🔴. It does not need Chief, so it can come before 93. A first test with no Bastion code, a `/points` skill and a Stop hook in Claude Code, is in 101.5. Read "thill" as "till". Idea only.
