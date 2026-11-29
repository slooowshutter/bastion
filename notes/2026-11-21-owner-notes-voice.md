# Owner notes, voice agent, from 21 Nov 2026

Each message of the owner about the voice agent, word for word, from a chat on 21 Nov in the evening. Numbered voice-1, so that they do not collide with the notes of other workspaces. The design is in `docs/TODO.md` sections 73 and 74 (the voice agent), 40.1 (the feedback tool) and 75 (the files map).

## voice-1, 21 Nov 2026: the voice PRs, and is Chief built?

> did you see pr just added about adding voice agent ot the app ios (desktop too) (is the chief implemented yet?

Answer: PRs #86 (section 59) and #87 (section 60) only edit `docs/TODO.md`. Chief is not built: it is in the plans and in the web design (`testing-ui/`) only, and the Mac app's Needs you page leaves out "Chief's mark" for lack of data.

## voice-2, 21 Nov 2026: what Chief is for in the voice agent

> so that i can have voice agent make pr and stuff when listening to music on lock screen

Answer: orders and PRs by voice need Chief. The engine already has `CreateWorkspace`, `CreateChat`, `SendPrompt` and `CreatePullRequest`, so a first Chief is one Claude Code chat with those as tools. Now in 74.3.

## voice-3, 21 Nov 2026

> what do you think of all this?

Answer: shape B (the voice agent passes work to Chief) is right; build Chief first, voice on the iPhone first; "tonight" looked tight for all of it. The owner disagreed in voice-4.

## voice-4, 21 Nov 2026: a feedback tool, a files map, and version 1 without Chief

> add a feedback toold so the agent can submit feedback for new tools or bad design or errors! we need to store that somewhere do we have a db ?
>
> So we would be nice to add inside  the to-do or that we add a mapping of like, you know sometimes we have mini files that need the app to work in OPTC in the project directory or inside OPT slash or inside .file whatever folder meant We need to document those files inside the the app settings to tell the user what those are for and then how they work. If they want to delete it because whatever or copy them or I don't know. We just explain what they are, what they use for. And then also yeah whatever. But yeah we need to build the voice agent. And I think wait what it would be to tight for all of this. This is not that hard to make. We already have the app working. And it's fine if the drop lower quality while they make it sound. That's fine expected. We don't need to make the chief maybe then. We need to make just the ideas and the dashboard that would be fine too.

Answer: yes, each engine has a SQLite database (`state/bastion.db`). The feedback tool is 40.1 (`send_feedback`, a `feedback` table, a Feedback page). The files map is section 75. Version 1 of the voice agent has no Chief: ideas and the dashboard (73).

## voice-5, 21 Nov 2026: what version 1 is for

> I just want to be able to talk to an agent that IDs brainstorm with it and then it to write all those stuff so I can access them later on because I'll do all my ideas.

Answer: section 73.1. A brainstorm partner by voice that saves each idea into Ideas (19), with the whole talk, and an Ideas screen on the phone and the Mac to find them later.
