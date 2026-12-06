# Owner notes, the map that teaches you your own app, from 30 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered cm-1, so that they do not collide with the notes of other workspaces. The design is in `docs/TODO.md` 100.16 to 100.22.

cm-1 to cm-5 are the owner's own words from a call with the voice agent on the way home (19:43 to 19:55, Paris time), speech to text, so a few words may be misheard. cm-6 and cm-7 came as the voice agent's written notes of the same evening; the owner's raw words for them were not in the export. cm-8 to cm-11 are his messages in the chat that followed.

## cm-1, 19:47: the AI teaches the human, in pictures, at the depth you choose

> Yeah, we, we- okay, so we need to have an option for the AI to actually teach the human rather than the human teach the AI. When, for example, like a guy is want to understand his product, for example, we could have like an easy visual with maybe like art, not necessarily art, but like you know illustration, animation. about all this stuff. to explain it to the person to, so we can understand everything. And like how deep you want to understand it.

> Yeah, and maybe he can help you, like, with the cookies, with those what? And then you can see it from, like, a high and can go deeper in the level. But not just, like, from, like, a feature, like a render to the code. Maybe we can see more in the detail, we can build a UI for that. I don't know.

Answer: already the core of `docs/TODO.md` 100 (21 Nov, hyper important). "Cookies" is read as quizzes, not confirmed: 100.16 makes them optional and off by default.

## cm-2, 19:49: the first user is the owner, on Bastion

> Uh, well, we can try on my project, and then we can try to understand the the rest.

> The IDE. That is now called Bastion.

Answer: Bastion is the first test (100.16, 100.22 decision 3).

## cm-3, 19:51: a 3D map of the codebase, like a transformer visualization

> Yeah, so you know how, like, imagine imagine, for example, like, you do, like, a 3D illustration of, like, a code base, for example. So, like, you take you know, there's 2 things. I mean, like, it depends for what what what there is, depending on the API, for example, if it's like a service, maybe. Let's talk, for example, like, from a web app. perspective, okay? You would be able to, like, kind of, like, illustrate and, like, in real time and navigate through it for a code base and to understand, like, how it's built and what it's made for. Okay. And so, like, what you should do is that you should like make like imagine like a 3D visual where you can see like imagine like a trans like a you know transformer like the neural net. You know when they ex- like they ex- they show it like many like blocks and squares like and then you can turn them around and zoom and see in, in individual neurons and stuff like that. Like it would be the same but for a code base and for a link between the UI and uh, all the code in like Python. And so you should be able to take, for example, like a component or like like a function, like an API call, like a, s- a- a function or, or anything, you know, and like it down to like another layer, what it belongs to the category. Maybe like it's like API, maybe it's backend, maybe it's just like a you know like all the like, all the bullshit for like packages and all the thing that you have on on the main directory Maybe and then and then from those categories, so comp composant, API, stuff like that, you could have so like you have you this would be like one level down, and can you see what I mean?

Answer: 100.16, the zoom map, in layers that turn in 3D.

## cm-4, 19:52: the levels, down to the file and line, and the why

> Yeah, okay. And then and then and then that would be what, like one level down, um, because level 0 is like, uh, you know, the the the the the visual. The screen, for example. And then but then there will also be API, for example, for the server because it can do both. And then what there would be is that you would also see like th- like uh, dependencies and and and service that we call with the API. And then that would be layer uh like uh the other one so one. And then from each thing, so for example, like components, you would go down to like what does what, and then at the end you can even see like the the, the link to the file, uh, at the right line. To see like what impacts what directly in the UI. And um and it would be crazy to see this so that people can actually understand. And maybe the link between all the API and stuff, they can be like schemas, other like maybe other like like widgets or stuff to open like panels, for example, that really explain like what's this, why did he take the decision, of this? Because also like mm, there's a lot of like notes with the owner inside the the repo right now. So like you understand the t- decision choice, you can look at the Git history also. Mm, and then you can see why some decisions were were were made.

Answer: the levels in 100.16, the why in 100.17.

## cm-5, 19:53: an agent classifies the whole repo first

> Um, and then and, then- and and then after that you would have like like all the levels down there until the code, and then you can navigate in 3D but then everything has to be analyzed by the NLM but like like to be classified it has to be like exposed and everything

Answer: 100.16, "Who places each file". For Bastion the whole repo up front, for other projects when first opened (100.22 decision 3).

## cm-6, the same evening: each PR on the map (the voice agent's note)

> Idea (from tonight's call, Nov 30): on every PR, show how the change affects the map.
>
> - For each PR, show the whole graph / architecture before and after the change, and what changed.
> - The analysis is done by an independent agent, separate from the one that wrote the code, to limit hallucinations.
> - Goal: help the user see exactly what the PR does, visually.
> - Why it matters: it gives people a reason to open the map every week, not just on day one, and it fits into code review where they already spend time.
> - To check: each claim should point to the actual diff so people can verify it.
>
> The critique we talked through, for reference:
> - A codebase is a huge graph; in 3D it can turn into a hairball, so the real work is deciding what to hide.
> - LLM labels can be confidently wrong; a wrong map is worse than none, so link every claim back to the code.
> - The map goes stale unless it updates on every commit, which costs more on big repos.
> - The "why" panels depend on good commit messages and repo notes. Your answer: worst case, you can still see the code itself.
> - Similar tools (Sourcetrail, CodeSee) struggled to keep people coming back. The PR view above is your answer to that.

Answer: 100.18, and the risks in 100.20.

## cm-7, the same evening: the database on the map (the voice agent's note)

> Idea (from tonight's call, Nov 30): add a database view to the map.
>
> Why: the database is very important, and changes to it are easy to miss. You keep adding things, you don't see the files, and you end up with duplication.
>
> What it shows:
> - The change itself, e.g. the database added one table, one column, one row.
> - For a data change, what will be updated (e.g. "this will update all these values") and the future state of the database after the change.
> - Not the actual values: just the new columns, with a little of the existing ones next to them for context.
> - For a new column: that it's being added, how it will be filled, and the condition under which it gets filled.
>
> How it looks:
> - Everything is connected by edges (lines) to the other views (UI, API, code), so you see what touches the database.
> - Laid out like a neural-net diagram: solid blocks going down in layers, not a messy free-form graph.

Answer: 100.19, with the duplicate flag.

## cm-8, 30 Nov, chat: sort the ideas against the project

> had those ideas while going home i talked though with voice agent help me categorize them based of this project. pls and the todo and all but dont edit any file yet

Answer: in the chat, no file changed. About 70 % was already TODO 100; the new parts were the zoom from the screen to the file and line, the why from notes and git, the PR on the map, and the database view. Five decisions proposed.

## cm-9, 30 Nov, chat

> there;s more sorry

Answer: the files sent were the same as the first one (the full discussion and his own words). Nothing new.

## cm-10, 30 Nov, chat

> what aewre the main idas

Answer: three ideas: the map that teaches you your own app, the map on every PR, the database on the map.

## cm-11, 30 Nov, chat: write it down, and ten designs

> exactly thanks add those all stuff we talked about in todo md pls when you're done make me 10 ui for this map about own ccodebase just do extensive example codebase just for demo with look design componenets make 10 with ui variant explorer thanks

Answer: written as `docs/TODO.md` 100.16 to 100.22, with the five proposed decisions taken. Ten designs on a made-up codebase (Courtside, the padel club of 72.9) in `design/explorer/app/test/codebase-map/`, listed in 100.21.

## cm-12, 1 Dec 2026, chat: 20 more, classic, on Bastion and BlendAI

> do 20 more try to be somplier and more classic normal design not too extravagant keep the the me of the app but still while beng able to dive. the example van be of thei sprocject and of blendai which you have access pls both should be fully made for all 20 + design and old ones too thanks good work!

Answer: 20 more designs (v11 to v30), simple and classic, in Bastion's own look (VS Code's Dark Modern greys, the system font, one amber accent), each with its own way to dive. Two real maps, made by an agent that read each repo as the product would: Bastion (this repo) and BlendAI (`tryblendai/blendai`), each checked line by line against its repo. A project switch above the design picker; all 30 designs show any of the three projects. See `docs/TODO.md` 100.21.

## cm-13, 2 Dec 2026, chat: postponed

> yeah not for now. add the whole idea in the todo md wher we did and ddlete all the rest we're closing down ressources and this feature is postpone

Answer: the whole idea is in `docs/TODO.md` 100.16 to 100.24, with the shape of a map's data and what the prototypes taught (100.23), and the status (100.24). The 30 prototypes, the three maps, the checker, the screenshots, the build caches and the copy of the BlendAI repo were deleted. They were never committed.

