# Owner notes, the ideas saved on charlot become to-dos and part 15, from 23 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered id-1, so that they do not collide with the notes of other workspaces. The to-dos are `docs/TODO.md` sections 88 to 91, with dated lines in 63.7 and 74.3; the build is `CONTRACTS-15.md`.

## id-1, 23 Nov 2026: where are the ideas kept

> Hey can you tell me if you know the IDs that I created whenever I go on the ID tab of the iPhone app and I talk and I create an IDs? I create IDs, sorry. Are they stored only on the phone or are they stored also on the on the charlot host computer?

> wjere are they stored on the host

> can you list them directly? you should have access over ssh

Answer: on charlot, in the table `idea` of `/opt/bastion/state/bastion.db`. The phone keeps an idea in `ideas-pending.json` only until charlot answers it (CONTRACTS-10.md 5.2). Charlot held 14 ideas: 9 said to the voice agent, 5 typed.

## id-2, 23 Nov 2026: group them into features

> Yeah, okay, this is great. So can you group all the features into multiple features that we need to build?

Answer: seven groups, the "Test" idea left out: edit and enrich an idea, from an idea to a workspace with a badge, share into Bastion with a choice of places, X bookmarks, Chief by voice, secure profiles, the Mac's Dashboard on the iPhone.

## id-3, 23 Nov 2026: the to-dos, and what to build on the iPhone

> Yeah, exactly I think you should add all of this to the to-do.md please. But then for at least for the iPhone app add screenshots when it's detected to share the option. The option to have the share sheet also to share anything to this app. The editable body also so I can edit like a like an editor is already existing. Option to add also an photo inside the editable when I create one. Those I think would be already like a great things that we can add on the iPhone. And then the rest would be nice to add inside the to-do.md

Answer: the four iPhone items are part 15 (`CONTRACTS-15.md`): an editor for a new or an existing idea, photos in an idea, the share sheet, and a screenshot taken in Bastion offering New idea, Add to an idea or Share. The rest went to `docs/TODO.md`: 88 (an idea becomes work, links both ways, a badge), 89 (more places to share to), 90 (secure profiles), 91 (the Mac's Dashboard on the iPhone), 63.7 (each X bookmark is a thing to build) and 74.3 (the voice agent and Chief).

## The ideas on charlot on 23 Nov 2026, as stored

Typed into the Ideas tab, each title word for word (they have no body):

- 23 Nov 05:39: "Home dashboard from desktop on iPhone"
- 23 Nov 05:41: "Ideas should have option to add photo would be great if we can detect screenshot with text field below and dictation too that will directly send button to idea agent or anything"
- 23 Nov 05:42: "Can’t edit or add body to idea…"
- 23 Nov 05:43: "Not just idea any app screenshot should do that same for share share sheet I talked about it but when I share on ig I have multiple options story post reels no? We should have that too with send to chief to a workspace to a idea list anything"
- 23 Nov 05:44: "And screenshot inside the app be detected and proposed similar sharing options."

Said to the voice agent (the title it gave, then the owner's words from the transcript):

- 22 Nov 13:48, "Test": a check that saving works.
- 22 Nov 13:57, "Chief: main agent on top of all workspace agents": "this new ID is just to, uh, create the chief, which is kind of like a main agent that is sitting, uh, on top of, like, all the workspace agents."
- 22 Nov 13:57, "Connect the voice agent to the Chief": "we need to connect the voice agent to the chief"
- 22 Nov 14:22, "Twitter API: turn bookmarked tweets into things to implement": "add the Twitter API inside the app" … "it just uses the bookmark, uh, tweet for the thing to implement."
- 23 Nov 04:55, "Share sheet to send links into the Bastion app": "We need to have, uh, the option of share sheet. They will send you a link to the agent, and we'll put it in the app with the tweet, the bookmarks, and all that stuff."
- 23 Nov 05:11, "Send idea to a new workspace, with two-way links": "When we click inside them, we should have a button that is sent to a new workspace, and then we should have the link of the workspace, plus the workspace to be able to click on it. And in the metadata of the workspace, we should have the link of the ID."
- 23 Nov 05:12, "Stage badge on each idea in the ideas list": "We should have a badge that is currently the step of this ID. Is it just an ID? Did we build it? What, what is happening with this?"
- 23 Nov 05:30, "Secured profiles for models, logins and MCP access": in `docs/TODO.md` 90.
- 23 Nov 05:32, "Per-tool MCP permissions in secure model profile": in `docs/TODO.md` 90.
