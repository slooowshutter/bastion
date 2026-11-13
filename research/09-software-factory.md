# 09: Is Pitwall a software factory?

Written on 11 Nov 2026, after note 26 of the owner. Read-only research. VERIFIED means a page was read today. UNVERIFIED means only search summaries or second-hand reports.

## 1. Recommendation in 10 lines

1. Yes. With the main agent, the board and proof of work (note 25), Pitwall becomes the control room of a software factory for one person.
2. "Software factory" is the 2026 name for agents that carry work from intent to production, with humans at a few gates.
3. Dan Shapiro's ladder places it: level 4, "engineering team". You write specs and plans, and agents do the work. Level 5, the "dark factory", means nobody reads the code.
4. Build a "lit" factory (Addy Osmani's word): a human still reads what is risky before it ships. Do not aim for dark.
5. Every serious source says the bottleneck is verification, not code generation. So the core of Pitwall is the checks, not the chat.
6. Copy StrongDM's best idea: hidden scenarios. These are end-to-end stories that the builder agent cannot see or change, and the main agent runs them before "done".
7. Copy Augment's best idea: a risk lane for each change. Low risk passes with evidence, and high risk goes to you.
8. Measure the factory: yield (idea to merge), lead time, your touches per card, reverts, tokens per merged card.
9. This repository already runs as a lit factory: contracts and acceptance tests first, sandboxed builders that cannot change tests, a gate, a lead who reviews. Pitwall can make this method a product.
10. The throughput limit is your subscription limit, not money. StrongDM's "$1,000 of tokens per engineer per day" is API pricing and does not apply.

## 2. Findings with evidence

**The term.** VERIFIED that the 2026 meaning is agents across the whole cycle (sources 1 to 6). The idea is old. Hitachi called a unit a "software factory" in 1969, Michael Cusumano wrote "Japan's Software Factories" (1991), and Microsoft pushed "Software Factories" in 2004 (from memory, not checked today). The old lesson: factories work for repeatable work, not for new design.

**Shapiro's levels (source 2, VERIFIED through Simon Willison's summary).**

| Level | Name | The human |
|---|---|---|
| 0 | Spicy autocomplete | Pastes snippets |
| 1 | Coding intern | Reviews everything |
| 2 | Junior developer | Pairs, reviews every line |
| 3 | Developer | Full-time code reviewer |
| 4 | Engineering team | Writes specs and plans, agents do the work |
| 5 | Dark software factory | Nobody reads the code. "A black box that turns specs into software" |

**StrongDM (sources 3, 4, VERIFIED).** Three people since July 2025. Rules: "Code must not be written by humans" and "Code must not be reviewed by humans". Specs and scenarios drive agents that "converge without human review". A scenario is an end-to-end user story "often stored outside the codebase (similar to a 'holdout' set in model training)", because tests inside the repository get gamed. "Satisfaction" replaces pass or fail: the share of runs through all scenarios that likely satisfy the user. A "Digital Twin Universe" clones Okta, Jira, Slack and Google services so thousands of scenarios run each hour. Their bar: "$1,000 on tokens today per human engineer". Released: Attractor (three spec files, no code) and CXDB, a context store. Licenses not checked.

**Addy Osmani (source 5, VERIFIED).** Lit factory: "a human reads what comes out before it ships". Dark: "code ships that no human has read". The cost of dark is comprehension debt. "Verification, not generation, is the real constraint on a factory." Advice: give only as much autonomy as you can verify cheaply, and choose lit or dark for each loop. Dark only where checks are cheap and hard to fake. Lit for auth, billing, public APIs and long-lived decisions. "Notice that the person never left the factory. They moved."

**Augment (source 6, VERIFIED, their own numbers, not a controlled test).** Four states: requirements, ticket, PR, production. Agents on each step. A Risk Analyzer auto-approves low-risk PRs. A Verifier produces runtime evidence. The human approves designs, reads the report and the evidence, and decides the merge. Human touches went from 10 to 15 per change down to 3. From Nov 2025 to Jul 2026: 4.5 times output per developer, merge time from 11.2 to 3.1 hours, reverts from 1.9% to 0.4%.

**PostHog (source 7, VERIFIED).** A conditional yes. Against: models are trained to pass tests with "no penalty for eroding codebase maintainability". For: code review is already the bottleneck. Agents write about 70% of their PRs, and humans still skim at least 80% of those. Their main point: agents decide better with product context: usage, user complaints, logs and traces.

**Critics (source 8, UNVERIFIED summaries).** Armin Ronacher and Mario Zechner: half the human error rate at 10 times the volume still ships 5 times more bugs. A reported Faros study: PRs merged with no review up 31% (second-hand).

**Others.** Steve Yegge's Gas Town (Jan 2026) has a "Mayor", the main agent you talk to, over 20 to 30 Claude Code workers (UNVERIFIED). Cursor Projects (Sep 2026) has a coordinator that plans and delegates and writes no code (see note 25). Factory AI promotes the term most, and a blog says it raised 200 million dollars at a 5 billion valuation in Sep 2026 (UNVERIFIED).

## 3. Options compared

| | Dark factory (StrongDM) | Lit factory (Osmani, Augment) | Pitwall today (plan) |
|---|---|---|---|
| Who reads code | Nobody | You, for risky changes | You, every diff |
| Checks | Hidden scenarios, satisfaction score, service twins | Tests, risk lanes, evidence | Tests that the agent runs |
| Your job | Specs and scenarios | Specs, gates, merge choice | Chat, read diff, open PR |
| Cost | About $1,000 a day per engineer in tokens | Medium | Your subscriptions |
| Fit for you | No: one person, live users, comprehension debt | Yes | Starting point |

## 4. Risks and unknowns

- Comprehension debt: if you stop reading, you stop understanding FitFight. Keep risky areas lit.
- Limits: a night shift on subscriptions stops at the 5-hour and weekly windows. PLAN.md section 6 still applies to any account change.
- Gamed checks: an agent that can edit its own tests will pass them. Scenarios must live outside the workspace.
- "Factory" is a crowded word in 2026. If Pitwall is sold one day, the name of the category is taken.
- Not checked: the licenses of Attractor and CXDB, the Faros numbers, the Factory AI funding.

## 5. What to prototype first

The card with hidden scenarios, on one real FitFight task: the main agent writes the card and 3 scenarios, a workspace builds it without seeing them, and the main agent runs them and attaches proof. Measure your touches against a normal workspace.

## 6. Sources

1. https://getunblocked.com/blog/what-is-an-ai-software-factory-buyers-guide/ (search summary)
2. https://simonwillison.net/2026/Jan/28/the-five-levels/
3. https://factory.strongdm.ai/
4. https://simonwillison.net/2026/Feb/7/software-factory/
5. https://addyosmani.com/blog/software-factories/
6. https://augmentcode.com/blog/beyond-ai-coding-agents-how-we-built-augments-software-factory
7. https://posthog.com/newsletter/software-factories
8. https://cussid-huaz.github.io/agent-brain/concepts/ai/dark-factory-skepticism/
9. https://heise.de/-11178824 (Gas Town)
10. https://cursor.com/changelog/projects
