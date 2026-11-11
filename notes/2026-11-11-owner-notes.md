# Owner notes, 11 Nov 2026

Two messages that the owner dictated after he read the plan. Kept in his words, with the answer that the plan now gives.

## Note 1: no terminal for agents

> Oui, but we're not going to use in the terminal. We're going to use like a similar UI to what conductor has, which is like you know, on the bottom, on the bottom I can change the model. As you can see like Opus 5.5, Able 5.2, etc. On the right side I have a terminal but then in the middle that's where all the conversation are. Right? Is that what, are we talking about the same thing? Because I don't want to use the terminal. I want to use the agent but not in the terminal. I hate the UX of the TUI. I prefer GUI

Answer: the chat screen moved from the last step to the second step (v0.5). Agents never need a terminal tab. "Open in a terminal" stays only as an emergency exit.

## Note 2: thought dump on the main challenges

> also I'm just dumping some thoughts here, but technically because, I've been working on a new project, and that's because I'm telling you now because I'm not at home, and the computer runs at home with it, but building a new IDE, a new software development program so I can write code, and use agents, so I've been using Conductor and Cursor, now I want to merge them, and the code needs to run on one computer and I guess like stream to another one, so I can like start. The thing is that I want to be able to start a new session on my computer, on my phone, and then come back at it, and then everything's synchronized between all my computers and all my stuff. I have organization, I can do some load balancing with my Claude tokens and stuff like that. And then the only thing I'm confused and I'm still a little bit annoyed by, and that's why I write it here with my transcription tool. I mean, I'm just talking and I'm sending it to you just to save it, and so you can remind me later, but it's that the CLI, it's either I have the CLI installed on the remote controller that has all the code and modify the code, either I have it on the remote controller, either I have it on the local computer. And that's as true for the CLI and the dev server. So whenever I dev something, how do I run it? How do I test it? That's the thing I'm a little bit confused about. Should I just like tell the agent to do all the modification and it has access to all the CLI and do all the change and fixes? But then when I started, do I need to run PNPM, run dev on my local computer? But then if there's also like a bug on my own computer, the agent should be able to fix it, which is a little bit annoying because, the agent runs on another computer. And so normally when I run Conductor on locally, it can just run on my own computer and fix stuff, Where here it would be a little bit different, a little bit more annoying. So I don't know if the solution is just making like a public endpoint with my for the remote computer, so that the remote computer is the one that actually runs the code and development server and everything, but then from development server localhost 3000, maybe we can make another endpoint that can be reached from anywhere, so I can also try it on the other computer, on the one I'm currently locally like typing on, so like instead of going on localhost, I go on the address of the Mac / localhost 3000, and maybe it will work. I don't know, I'm still thinking about that. That's what I'm telling you about it right now, because those are the main challenges of building the app, a new code IDE, and also, like I was telling you before, the main thing is that I just want to be able to start a new session, new workspace, new conversation on my computer at home or on my phone, and then continue on the other service, for example, like I'm working at work, I close my laptop, I go home, but like on the way home I can continue working on the same workspace on my phone, because everything runs on the computer at home, and so that's the main thing, and so that's why I have it like that. But so I have some little challenge like this that I would love to fix.

Answers, also in PLAN.md section 4, "How you run and test":

1. **Where the CLI and the dev server run:** on the home Mac, with the agent. Not on the laptop. The agent then sees every error and can fix it. His own idea in the note is the design.
2. **How he tests a web app:** the address of the home Mac on Tailscale plus the port, for example `http://home-mac:3000`, from the laptop or the phone. It is private. A public endpoint is not needed and is a risk.
3. **A bug "on my own computer":** it cannot happen in this design, because nothing runs on the laptop.
4. **Start on one device, continue on another:** the base of the design. The Mac app gives it between Macs. The phone needs the iPhone app (decision 7 in PLAN.md).
5. **Load balancing of Claude accounts:** he chooses the account, and one click moves a chat. No automatic switch (PLAN.md section 6).

Open points that these notes raise:

- **"Merge Conductor and Cursor":** the plan has a code view with small edits and "Open in Cursor", not a full editor. Decision 13 in PLAN.md. Ask him which Cursor features he uses most.
- **"I have organization":** meaning not clear. It can be Conductor's organizations (teams) or his own way to organize work. Ask him.
- **Phone priority:** he calls phone continuity "the main thing". Decision 7 asks if the iPhone app comes before the diff and PR work.

## Note 3: everything must be swappable, organizations, tools on his other Macs

> Yeah, also everything needs to be modulable. So for example like modal providers, like we can use OpenCode, we can use Claude, we can use Codex, we can use any thing existing. We can put like a endpoint for like OpenAI compatible endpoint. We can also I want to see if we can have control on the tools because I don't know if for example we have, for example on conductor, you know for the web search. I don't know how it does the web search. Probably with Claude Code directly. But for example like thing like you know sub-agents, you know I think like all the programs already have some sort of like way to do the sub-agent thing. But I want to be able also to like specify which sub-agent would I want to use if the model were to use it. I don't know if it's possible. I want the option to like if someone wants to use the whole thing on their computer without another computer at home, they can also do it. You know Do you know what I mean? Everything needs to be modulable and needs to be like have the option to be like exchange for something else I want point I don't know if that's clear Also the the weekly estimate bro we use coding agent here. So we're gonna make it very fast. It's gonna take a week And yeah also I agree like CLI PMPN run dev, everything runs there. And it just needs to make a public endpoint but that's fine. We'll figure out how do we do that. Yeah the tailscale address I like that Yeah the Tailscale address is private. We can do that. That's great Yeah because I said the fun thing is that is that it's the same for the computer. So if I start a workspace for example on I have listen, so I have two Macs. I have the Mac 16 and then the Mac 14 inch. The 14 inch is always at home. The 16 inch is always with me. Then I have a 15 inch MacBook Air for work. And so all those computers have different accounts. I mean they have but not different accounts but like some like they all like different computers. Some of them have different some of them there's multiple Claude accounts. And so I want to be able to just like for example like start a task on a given computer. You know I want to be able to have like some sort of like maybe organization so that all the code for example my work thing inside is inside the work organization with the Claude subscription for this organization. But then for my personal one I want my personal organization and my personal stuff. And so if for example I start some code on like some on anything on some I can start for example like coding on my on my computer at work and then leave work and then continue working on my phone because everything runs on the cloud or like run on the VM, you know. So yeah there is that. And then I wonder if also it's possible that the agent that we can give custom tools that we can make our own tool. That work again with any provider, any module, anything so that for example the because the code is everything is going to run on the 14 inch at home so that this computer, those agent could make calls to my computer to the 16 inch or like to whichever I'm currently on. Because there are some CLI for example at work on the computer for work. I have access to the cloud. I have access to like stuff like this. I'm authentication. But I need to be running those command directly on my computer for work. Maybe there would be a tool that allow the remote agent  on a home computer to actually edit those, to run commands on this work computer, you know what I mean?

Answers, in PLAN.md section 4 ("What you can swap") and ARCHITECTURE.md section 19:

1. **Swappable agents and model addresses:** yes. An agent is one entry (program, settings, address). Claude Code first, then Codex, then OpenCode and others through one shared adapter. An OpenAI-compatible address is a setting of an agent such as OpenCode.
2. **Control of tools:** yes for Claude Code (tools on or off, own tools through MCP). Web search in Claude Code is a built-in tool.
3. **Sub-agents:** Claude Code accepts a list of sub-agents with a model for each. A sub-agent from another vendor is later work.
4. **One computer only:** yes. "Local" is a full host.
5. **Organizations for work and personal:** yes, from v0.5, each with its own account and host.
6. **His Macs:** 14-inch at home (the host), 16-inch with him, 15-inch MacBook Air for work, plus the phone.
7. **A tool that runs commands on the Mac in front of him:** possible, after v1, with an approval on that Mac for each command.
8. **Time:** he expects one week in total. The plan keeps its estimate and measures after v0.

Open points:

- Does his employer allow work code and work logins on the home Mac? (decision 14)

## Note 4: tools list, MCP once, sub-agents everywhere, no versions decided for him, own VM provider

> Okay, and I just want to make sure so if something is that are we for, for the tools like because if I change from one for example from Claude to Codex, I the tools are different, right? Because they come from different providers. So will I be able to also see them in the list maybe like a nice little UI where I can see all the tools of the current? And then maybe add some. I don't know how I would add some but maybe add some also? And also we need to add MCPs and MCP would need also like compatible with every provider but I don't have to connect them to every provider. It's like I create an MCP and then it just works, you know? And then it works with any model Also when you say yes for Claude Code for sub-agents, we can't do it with the other ones? I assumeing we can't do it with OpenCode and Codex Why would it be later work? I don't like how you decide what's going in v1, v2, v0.5 and stuff like this. And also can I for example use Claude Code and put like a sub-agent that is actually on OpenCode? So for example using DeepSeek model with Claude Code? Is it possible? Exactly so if if we start the the work on the computer and we can continue on something else. That's great. Oh and and so like don't do it now of course. Like but I mean you can still write it inside the plan and all the knowledge that we can be talking about of course because I hope that every time we send another message in this conversation that you add it somewhere. But eventually we'll be able to swap the Mac 14 inch to have a VM so that people can plug their own VM to it. I think we'll just have a provider eventually. We'll just make a provider ourselves. And then with this provider we'll propose the user to just buy something, you know, like like a fixed month monthly fee. Yeah I'll verify for the work code but the future should still be built because for example I'm most of the time on my 16 inch that has a lot of like information. So like it would be nice for example even sometimes I use this just to talk about with my files on my computer and then it would be nice if Claude Code if like whatever agent I'm using can also call the remote computer. So for example I would be using I don't know any agent on my 16 inch. Of course it's on my 14 inch but the 14 inch can tool call and can run terminal command on my 16 inch remotely, you know.

Answers, in PLAN.md section 4 (parts 3, 4, 5 and 8) and ARCHITECTURE.md section 19:

1. **Tools differ for each agent:** yes. A tools panel in each chat lists the tools of the current agent, and he can turn one off or add his own.
2. **MCP added one time:** yes. The engine is the hub. It connects to the MCP server one time and offers its tools to every agent.
3. **Sub-agents on the other agents:** Claude Code and OpenCode both accept sub-agents with a model for each (checked in their help text). Codex has sub-agents. The setting for the model of each one is not checked.
4. **A Claude Code sub-agent that is OpenCode with DeepSeek:** yes, through the hub tool "run another agent".
5. **Versions:** he does not want the assistant to decide what goes in v0.5, v1 or later. The plan now has one build order by dependency, and he chooses the order of parts 4 to 8.
6. **Every message goes somewhere:** this file, word for word, plus the plan.
7. **Own VM provider with a monthly fee:** part 8, with the vendor conditions of section 6.
8. **Device tool:** part 4. His main use: he is on the 16-inch, the agent runs on the 14-inch, and it runs terminal commands on the 16-inch.
9. **Work code:** he will check his employer's rules.

## Note 5: MCP formats, and how the UI shows local or remote

> Okay, that's great. And we need to make sure that also everything work because technically from one MCP for Claude might not be the same format for OpenAI or OpenCode. So we need to also fix this, do this, you know. Also we need to find a way to like, how do we make the difference in the UI for like when we want the code to run locally versus we run the code to run on the other computer? It's also something I'm thinking about. I don't know.

Answers:

1. **MCP formats:** each agent has its own settings format. With the hub, each agent needs one entry only, and its adapter writes that entry. His MCP servers are stored one time. A test for each agent proves that it lists and calls the hub tools (ARCHITECTURE.md section 19).
2. **Local or remote in the UI:** three rendered options in `design/where-it-runs/`. Recommended: option A (ARCHITECTURE.md section 20, PLAN.md decision 15). He has not chosen yet.

## Note 6: his use of two accounts

> policy of 12 nov? what is htat

> So bemną  ingen  anything like this. I'm just using the subscription and when I don't have usage I'm using another account. That's it.加州  我  me  exactly I don't think I said something that would that would go against the rules.

(The dictation tool added some stray words. Meaning: he does nothing like a bypass. He pays for his subscriptions, and when one has no usage left he uses another account.)

Answer given: agreed. To use a second paid account by his own choice is allowed and is what the plan builds (one click, "Continue on account B"). The warning was only about two other things: an app that switches or picks the account by itself, and the part of `claude-lb` that reads the login token to show usage. Residual risk of the manual way: low, not zero, because Anthropic has not said how it reads the new text.

## Note 7: how the load balancer must work

> the lb should just be making request with one sub if no usage then switch until this one has no more usage that's simple

Decision recorded: sequential failover, automatic. One account is used until it has no usage left. Then the next one is used until it has no usage left. The assistant had warned twice that an automatic switch is medium to high risk under Anthropic's Usage Policy of 12 Nov 2026. The owner chose it. The plan builds it with the documented limit message as the signal, no token read, a visible line in the chat for each change, and a setting that makes it manual (PLAN.md section 5 and decision 5, ARCHITECTURE.md sections 8 and 15).

## Note 8: a fast model writes, the assistant reviews

> Okay, this is sick. Um, just to make sure I can, you can spin up open code agents because there's one agent that is really, really fast that I have ton of free credits for which is DeepSeek V 4.1 Flash. I want to know if you can make it, don't make it now of course, but I do some little bit of testing some minimal thing just to see if it works. Call it and then see if you can make some because I want it to write the code because it's going to be a shit ton of code to write. But I want you to review it, you know what I mean? Because you're mega smart but then the other one is mega. It's smart but it's not mega smart but it's mega, mega fast. And you are mega, mega smart but you are mega, like you're a little bit slow also compared to it because the other one can do like between 500 to 1,000 tokens per second which is insane. I think you can do like 30 to 70. So it's a little bit, you know, it's not the same vibes. But I will like you use both of you together so that we could put the potentially have you telling the model what to do right This agents you can even make, I don't know, maybe can you use also multiple sub-agents so that you could use sub-agents and then they implement the code. You review it. And then This week we can go much faster. What do you think?

Test done on 11 Nov 2026, on the laptop:

- `opencode run --pure -m opencode/deepseek-v4.1-flash-free "..."` answered a trivial prompt in 16 seconds (with start time).
- A small Rust task (a 16-byte frame header codec with 4 unit tests, no external crates) took 25 seconds with `--auto` in an empty temp folder. The assistant ran `cargo test` again (4 passed) and read the 145 lines: correct. One note for real work: `decode` copies the payload, and a hot path wants a borrowed slice.
- Models seen: `opencode/deepseek-v4.1-flash-free`, and `openrouter/deepseek/deepseek-v4.1-flash` through his OpenRouter key.

Method agreed in principle (PLAN.md section 7): small tasks with a test, several OpenCode agents in parallel in separate worktrees, build and tests as the gate, the assistant reviews each diff and keeps the hard parts. Not tested yet: 5 to 10 agents at the same time, and the rate limit of the free tier.

## Note 6: the window design

> i like the focus the best

Answer: design 15, "Focus", in `design/explorer/` (`/test/ide?v=v15`). Only the chat sits in the middle. Workspaces are a rail of state dots on the left that opens into the full list. Files, Changes, Checks and Terminal are icons on the right that slide one drawer over the chat. A file opens in a peek window over the chat (cmd-click follows names inside it, "Open full" fills the window). cmd-shift-F opens a Spotlight-style search sheet. The other 19 designs stay in the explorer for reference.
