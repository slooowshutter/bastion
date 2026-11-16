# Notes of the owner, 16 Nov 2026

Word for word, as PLAN.md section 7 asks. The numbers go on from `2026-11-15-owner-notes.md` (note 71 is the last there).

## Note 72: the owner's notes in every project, and when an agent saves a memory or a fact (idea only, no build)

> Dod the Dude, can you anything to do MDF maybe somewhere already exists otherwise just make a new point That The for the context of the agents, You know, like in say the project repos and stuff like this. There's one thing that has been created here is that there's like the notes folder with the owner notes And like, things I think this just context for other agents. The see the thought process every day Um, Haven't read it fully but think he's nice to so I'd inside the   project I should do something similar for every single project. And that the main agent also should know when to save a memory, save a fact and stuff like that, you know.

Then, after a first answer that wrote the rule into the global `~/.claude/CLAUDE.md`:

> no in the docs/todo.md aille aille aille revert what you did

Answer: the global `CLAUDE.md` is back as it was (same 1,180 bytes). The idea is `docs/TODO.md` section 42, next to the memory of section 32, which covered memory but not the notes. It has two parts. First, a `notes/` folder in every project, in git: one file per day, one note per message that carries an idea, a decision, a direction or a correction, with the owner's words kept as they are and an answer. The engine writes the quote itself, so the words are exact. "Set up this project" (28.6) proposes the folder, and each project gets a Notes tab. Second, one table of where each thing that an agent learns goes: the owner's ideas and decisions in `notes/`; a fact that every agent must follow in the repository's `AGENTS.md`; how the owner wants agents to work in memory; and what only the chat needs, nowhere. Agents save in the same turn without being asked, and the reply shows one line of what was saved. A scan on 16 Nov found that only this project, of the 51 in Conductor, has a `notes/` folder. It also found that the memory "Gate in the foreground" is about this repository but the sandboxed builders cannot read it, so section 42.4 proposes to move it into `AGENTS.md`. "MDF" is read as "an `.md` file", to confirm. "Still to do for this list" is now section 43.
