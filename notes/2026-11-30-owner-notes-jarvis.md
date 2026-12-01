# Owner notes, Jarvis on the Mac: voice that drives the app, views like Notion, a screen made on demand, from 30 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered jv-1, so that they do not collide with the notes of other workspaces. Background: docs/TODO.md section 107.

## jv-1, 30 Nov 2026: control the app by voice, like Jarvis

> Hey, so we should add something inside the todo.md, which is the voice agent. When I'm on my computer, I should be able to control the app just like Jarvis, with Iron Man, where I can just talk and be like, okay, show me this, show me that, show me this, show me that, show me this page, show me this thing, show me the other workspace. And then we can just get the knowledge from my workspace. Maybe we can have views, you know, similar to Notion databases, with some Kanban board, calendars, tables, all those views inside the app. And then we can just tell the voice agent, okay, show me this and show me that, like what's the status for this, what's the status for that. And then it can just generate UI on demand.

Answer given: section 107 of docs/TODO.md, idea only. A view is data (a list, a layout, a filter, a grouping), so one `show` tool covers going to a page, a Notion-like view, and a view made on demand. The Mac first, hold a key to talk, read only in version 1, and a first test in testing-ui before any code.

## jv-2, 30 Nov 2026: more research, and Jev for speed

> Yeah, can you add that we potentially, that we need to do some more research for this, and also we potentially might use Jev for that, because the LLM might be a little bit slow to respond, but like Jev might be very, very fast, you know. So add this. Jev is a decision model.

Answer given: section 107.6 of docs/TODO.md. Every field of a view is a closed list, so Jev answers each one as a `choice`, all in one call, and moves the screen while Haiku speaks. Below a confidence threshold, Haiku's `show` decides. Five research items, then a first test that times Jev against Haiku on the same sentences. Section 107 now also names the own voice agent of part 23 (Azure Speech and Haiku) in place of ElevenLabs.

## jv-3, 30 Nov 2026: Jev in steps, the category first, then the detail

> Hey, can we do two calls with the dev? For example, we ask a question and we choose an answer, and then depending on the answer we give, like for example, like needs more information, we give it more information. Or like if, for example, we say like we route it to a category, and then from the category we give it more detail inside the category. For example, if it has to choose like a very specific detail in something. Because here, for example, for the app, there's like all the workspace, all the names, all the tabs name, all the projects, the projects with the context. Do we give all the context of every single workspace and conversation inside it? You know, maybe you can do kind of like a discovery tool where it goes like maybe in one, and then it goes in another one. For example, like it asks for like, oh, workspace, and then let me inside the workspace, and then we give it information, or with a new question, and then it goes on. Is that how it would work? Could we make it work like that?

("the dev" is Jev, as speech to text wrote it.)

Answer given: yes, section 107.6.1 of docs/TODO.md. Jev walks a map of the app one level at a time and sees only the names of the next level, never what a chat contains. Three steps take about 0.6 s at Jev's median. When two options are close, the agent asks which one. 107.6 now also holds the bench of 30 Nov (Jev 1.14: 97.4% right, 180 ms median; Haiku 5.5: 100% right, 859 ms).

## jv-4, 30 Nov 2026: how do we build it, then the full demo

> so what do we do? how ?

> how to we build this

Answer given: seven steps, from the Talk demo of prague-v1 to the engine and the Mac app, with part 23 merged and the OpenRouter key in charlot's Vault first.

> let's do it make me the full demo plos

Answer given: the demo at testing-ui `/jarvis`, built in this workspace, apart from prague-v1's Talk demo. Its measures are in docs/TODO.md 107.6.2: steps 16 of 16 at 549 ms median, one call 15 of 16 at 249 ms; by voice, the screen 571 ms after the words.
