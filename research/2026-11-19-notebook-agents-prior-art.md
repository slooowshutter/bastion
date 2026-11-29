# Notebook agents: prior art (19 Nov 2026)

Question: what do the best products do today when an AI agent lives inside a notebook, and what should Bastion take, avoid, and own?

Tags: **[V]** = VERIFIED, I read the primary source today (docs, source code, issue tracker, changelog). **[U]** = UNVERIFIED, from a secondary source, an older source, or my inference. Every important claim has a URL in the text or in Sources.

## Recommendation in 10 lines

1. Put prompts inside the notebook as a layer on each cell (an "intent"), stored in cell metadata, so the `.ipynb` still runs in plain Jupyter. NBI Chatbook and Solveit prove the model works. [V]
2. Never let the agent write the `.ipynb` file. Route every agent change through a host-side live notebook model as a staged, per-cell change with Keep / Discard (marimo, VS Code, Hex). [V]
3. Run the official `claude` / `codex` unchanged, add a Bastion notebook MCP server with `--mcp-config`, and remove `NotebookEdit` with `--disallowedTools`. Claude Code's own notebook issues are mostly closed "not planned". [V]
4. Give the agent a scratchpad in the live kernel and transactional multi-cell commits with validation, like marimo pair code mode. [V]
5. Gate execution in three tiers (Always confirm, Confirm if risky, Auto-run) like NBI Chatbook, with a cost and dependency warning before destructive actions (marimo). [V]
6. `@` mentions must cover cells (stable names, not numbers), variables with schema, outputs, errors, files and tables in one menu; nobody covers all of these. [V]
7. Use a byte-stable nbformat writer: only touched cells change, no final-newline or `source` churn (the top Claude Code and Cursor complaint). [V]
8. Track provenance: hash of code and inputs per output, mark stale outputs; Deepnote does this with `contentHash`, plain Jupyter does not. [V]
9. Proactive help = one ghost cell after a run plus a Fix chip on errors, never auto-applied (Positron, Databricks, Hex). [V]
10. "Done" means restart-and-run-all passes in a clean kernel on the host. No product makes this the default acceptance check. [U]

---

## 1. The 10 best ideas to take (ranked)

### 1. Staged per-cell review on the live notebook, not on disk
- What: every agent edit becomes a pending change on the cell. Inserted, modified and deleted cells get distinct decorations. Each change has Keep / Discard; there is Keep all / Discard all and a Previous / Next navigator across pending cells.
- Who:
  - marimo: `StagedAICell.tsx` labels "Keep cell" / "Discard cell" for added cells, "Delete cell" / "Keep cell" for deletions; `pending-ai-cells.tsx` has "Review AI changes" with accept all, reject all, previous and next pending cell. [V] https://github.com/marimo-team/marimo/blob/main/frontend/src/components/editor/cell/StagedAICell.tsx
  - VS Code: `chatEditingNotebookEditorIntegration.ts` uses `NotebookInsertedCellDecorator`, `NotebookDeletedCellDecorator`, `NotebookModifiedCellDecorator`, and an overlay toolbar with keep / undo per change; cells are made read-only while the agent edits. [V] https://github.com/microsoft/vscode/tree/main/src/vs/workbench/contrib/chat/browser/chatEditing/notebook
  - Hex: "Every cell the agent touches creates a pending change", **Confirm** or **Undo** per cell, a **Pending changes** modal that jumps to each cell. [V] https://learn.hex.tech/docs/explore-data/notebook-view/notebook-agent
  - Snowflake Cortex Code (CoCo) Desktop: "Agent-authored cells appear inline with Keep / Undo controls". [V] https://docs.snowflake.com/en/user-guide/cortex-code/cortex-code-desktop/agentic-notebook
- Why first: the two most complained-about failures (edits not visible, edits not undoable) disappear when the agent edits a live model instead of the file.

### 2. Prompt cells that live in the file (intent layer per cell)
- What: a cell can be written in plain language; running it generates code and runs it. The generated code is hidden but viewable; the prompt, generated code and hashes live in cell metadata; the notebook exports to a plain code notebook.
- Who:
  - Notebook Intelligence (NBI) 6.x **Chatbook** (6.0.0 shipped 23 Sep 2026, 6.3.0 on 29 Oct 2026): cells badged **NL** or **Cd**, `Ctrl J` toggles one cell, `Ctrl Shift J` all; commands "Show generated code", "Refresh description", "Export as code notebook", "Convert notebook to Chatbook"; state stored under `nbi.chatbook` in cell metadata (prompt, generated code, hashes of prompt and context, generation time). A prompt sees cells above and below with up to 4,000 characters of each last output, `@` mentions, rules and `AGENTS.md`. GPL-3.0. [V] https://github.com/plmbr/notebook-intelligence/blob/main/docs/chatbook.md
  - Solveit (Answer.AI): dialogs are `.ipynb`; message types code, note, prompt, raw; the AI sees the whole dialog except hidden messages; `$`varname`` injects a variable, `&`tool`` exposes a function as a tool; **H** hides a message from context, **P** pins it. [V] https://www.fast.ai/posts/2025-11-07-solveit-features.html
  - ipyai (Answer.AI): prompt prefix `.` in an IPython session, `$`name`` for live variables, sessions saved as `.ipynb`, `claude_code/` backend prefix. [V] https://github.com/AnswerDotAI/ipyai
  - Jupyter AI `%%ai` magic: interpolates `{var}` from the kernel namespace; format `code` calls `set_next_input` to drop the result into a new cell. [V] https://github.com/jupyter-ai-contrib/jupyter-ai-magic-commands/blob/main/jupyter_ai_magic_commands/magics.py
- Bastion twist: allow an intent on any cell kind (code, markdown, SQL), not a separate NL cell type. The materialized cell stays normal nbformat.

### 3. Scratchpad plus transactional multi-cell commits with validation
- What: the agent explores in the live kernel without touching the notebook, then commits a batch of cell changes as one transaction. The batch is checked (syntax, a name defined in two cells, dependency cycles, a removed name still used); on failure the whole batch is rejected with the faulty cells named.
- Who: marimo pair "code mode" (`cm` module, `async with` batch); post dated 20 Jul 2026. [V] https://marimo.io/blog/notebooks-as-a-tool-for-agents
- Setup today: `claude plugin marketplace add marimo-team/marimo-pair` then `claude plugin install marimo-pair@marimo-pair`; "Pair an agent" in the notebook Actions menu copies a command. marimo-pair v0.0.20 (16 Sep 2026), Apache-2.0. [V] https://docs.marimo.io/guides/generate_with_ai/marimo_pair/
- Why: notebooks only keep the steps the agent chose to keep, so the file is not polluted by trial and error.

### 4. Execution gating in tiers, with a risk scan
- What: three modes. **Always confirm** (default) shows code and waits for **Run**; **Confirm if risky** auto-runs only when a static scan is clean (imports such as `os`, `subprocess`, `requests`, calls such as `to_csv`, `shutil.rmtree`, shell magics `%pip`, `!`); **Auto-run**. An admin cap limits the most permissive mode. Approved code is reused within the session only when regeneration produces the exact same code.
- Who: NBI Chatbook. [V] https://github.com/plmbr/notebook-intelligence/blob/main/docs/chatbook.md
- Related: Hex asks **Accept** / **Deny** before deletions with **Don't ask again in this thread** [V]; Databricks Genie Code **Allow** / **Skip**, **Auto-approve** via an AI classifier, and **Continue** / **Reject** checkpoints mid-task [V] https://learn.microsoft.com/en-us/azure/databricks/notebooks/ds-agent ; Claude Code's `mcp__ide__executeCode` inserts the code as a new cell at the end and shows a native Quick Pick **Execute** / **Cancel** every time [V] https://code.claude.com/docs/en/vs-code.md

### 5. `@` mentions of live objects, plus hide and pin
- What: one `@` menu for variables (with dataframe columns), tables, files, cells, outputs and errors; plus explicit control over what the model sees.
- Who:
  - marimo: `@df` passes a dataframe's columns; notebook access modes **Read only**, **Suggest edits**, **Full access**. [V] https://docs.marimo.io/guides/editor_features/ai_completion/
  - Hex: `@` cells, tables and dataframes; **Tab** adds the selected cell; other projects by mention or URL; the agent cites the cells it used. [V] https://learn.hex.tech/docs/explore-data/notebook-view/notebook-agent
  - Databricks Genie Code: `@table_name`, also notebooks, queries, files; **Add context** button; each reference persists in the chat. [V] https://learn.microsoft.com/en-us/azure/Databricks/notebooks/ds-agent
  - VS Code: `#` picks a kernel variable such as `df`; **Add Cell Output to Chat** on the output toolbar. [V] https://code.visualstudio.com/docs/copilot/guides/notebooks-with-ai
  - JetBrains: `#jupyter:df` in chat. [V] https://www.jetbrains.com/help/ai-assistant/2026.2/ai-in-jupyter-notebooks.html
  - Solveit: hide (H) and pin (P) messages to control context. [V]

### 6. A compact, agent-shaped view of the notebook
- What: one tool returns cell ids, cell types, execution order, success or failure, output MIME types and kernel variables; output reads return PNG/JPEG images to vision models; long outputs are truncated or externalized.
- Who:
  - VS Code Copilot tools `copilot_getNotebookSummary`, `copilot_editNotebook`, `copilot_runNotebookCell`, `copilot_readNotebookCellOutput`, `copilot_createNewJupyterNotebook`. The summary includes `NotebookVariables`, per-cell "Cell executed successfully / with errors", and output MIME types; run and read tools attach `image/png` or `image/jpeg` when the model supports vision; on failure the tool tells the model "The error should be fixed before running any more cells." [V] https://github.com/microsoft/vscode-copilot-chat/blob/main/src/extension/tools/node/runNotebookCellTool.tsx
  - nb-cli (jupyter-ai-contrib): "AI-Optimized Markdown" with `@@notebook`, `@@cell`, `@@output` sentinels, cell index plus id, large outputs externalized to content-hashed files. [V] https://github.com/jupyter-ai-contrib/nb-cli
  - Erdos: gives the model the notebook in Jupytext form because raw JSON edits "mess up the cell structure". [U, founder comment] https://news.ycombinator.com/item?id=45722635

### 7. Follow mode and a visible "agent is here" cursor
- What: the notebook scrolls to and highlights each cell as the agent edits or runs it; the user can pause following.
- Who: Positron `positron.assistant.notebook.autoFollow` (default on) with an **Auto-follow edits** toggle [V] https://positron.posit.co/positron-notebook-editor.llms.md ; VS Code `github.copilot.chat.notebook.followCellExecution.enabled` with a pin action in the toolbar [V]; Hex shows which cells are running (30 Apr 2026) [V] https://learn.hex.tech/changelog/2026-04-30 ; jupyter-ai-tools `collaborative_tool` sets the agent as a collaborator in awareness so others see it working [V] https://github.com/jupyter-ai-contrib/jupyter-ai-tools

### 8. Checkpoint per turn and safe deletion
- What: snapshot before each agent turn or thread; deleted cells leave an undo placeholder; deletion warns about downstream use and run cost.
- Who: Hex "Starting a thread saves a version of the project that you can restore later" [V]; VS Code checkpoints "restores affected workspace files and chat history" [V] https://code.visualstudio.com/docs/copilot/chat/chat-checkpoints ; Positron `positron.assistant.notebook.deletionSentinel.show` (default on) with a timeout [V]; marimo delete confirmation: "This cell took {time} to run and contains variables referenced by other cells." [V] https://github.com/marimo-team/marimo/blob/main/frontend/src/components/editor/cell/PendingDeleteConfirmation.tsx

### 9. Provenance and a clean file in git
- What: outputs linked to the exact code that produced them; outputs optionally split from source; no noisy fields.
- Who: Deepnote open-source `.deepnote` YAML plus `.snapshot.deepnote` for outputs, "`contentHash` provides code provenance, verifying which code produced each output", Apache-2.0 [V] https://github.com/deepnote/deepnote ; Positron saves outputs but not execution counts by default (`notebook.save.outputs`, `notebook.save.executionCounts`) [V]; NBI Chatbook hashes prompt and context per cell [V]; standard tools nbstripout 0.9.2 (17 Nov 2026), nb-clean 6.0.0 (2 Nov 2026), Jupytext 1.19.6 (4 Oct 2026), nbdime 4.0.4 (10 Feb 2026) [V via GitHub releases].

### 10. Quiet proactive help: one ghost cell, Fix on error
- What: after the user runs a cell, one suggested next cell appears below it, greyed, to accept, edit or dismiss; a failed cell gets **Fix** and **Explain**. Nothing changes the file until accepted.
- Who: Positron ghost cells (experimental) `positron.assistant.notebook.ghostCellSuggestions.enabled`, `.automatic`, `.delay` (ms), `.maxVariables`; on-demand trigger `Cmd+Shift+G` [V] https://positron.posit.co/positron-notebook-editor.llms.md and https://github.com/posit-dev/positron/issues/12024 ; Databricks **Quick Fix** with **Accept and run**, **Diagnose Error** [V] https://learn.microsoft.com/en-us/azure/databricks/genie-code/use-genie-code ; Hex **Quick fix** and **Fix with agent** [V]; JetBrains **AI Fix Cell** in the context menu after a failure [V].
- Noise lessons from Positron's tracker: users asked for an indicator when a suggestion is off-screen (#12028), for a way to re-enable after "don't suggest" (#12027), and for several suggestions at once (#13560). [V]

---

## 2. Per-product patterns

Legend for "Asks": how the user asks. "Refs": how cells and data are referenced, and what the agent sees. "Changes": how edits show. "Runs": whether the agent runs cells, retries, and how it asks. "Proactive": suggestions without being asked. "Git": file hygiene.

| Product (version, date) | Asks | Refs and context | Changes | Runs | Proactive | Git |
|---|---|---|---|---|---|---|
| **Jupyter AI v3** (3.0.0 on 1 Apr 2026; 3.2.0 on 3 Sep 2026; ACP client 0.3.4 on 27 Oct 2026) | Chat side panel; chats are `.chat` files in the workspace; persona picker; `%%ai` magic still exists as a separate package [V] | `@file:<path>`; drag cells into chat; paperclip [V]. Personas `@Claude`, `@Codex`, `@Copilot`, `@Goose`, `@OpenCode`, `@Kiro`, `@Kilo`, `@Mistral-Vibe` via ACP (`@agentclientprotocol/claude-agent-acp`) [V]. Notebook tools from `jupyter_server_mcp` [V] | `jupyterlab-ai-commands:set-cell-content` shows a diff by default (`showDiff`, `diffMode` unified or split); `jupyterlab-diff` package for cell diffs [V]. Whether chat flows always use it: [U] | Agents run cells via tools; "Tool calls can require approval before they run" [V]; a bug where "Always Allow" failed to commit was closed in Jul 2026 (#1623) [V] | None found [U] | Chats in `.chat` files; no AI metadata in `.ipynb` found [U] |
| **Notebook Intelligence (NBI)** 6.3.0 (29 Oct 2026), GPL-3.0 | Chat panel; inline chat `Cmd+G`; **Chatbook** prompt cells; Claude mode runs the Claude Code CLI in the panel [V] | Chatbook `@file:` mentions plus extension providers; prompt sees cells above and below with 4,000 chars of output, rules, `AGENTS.md` [V] | Claude mode: inline diff in each tool status card; permission modes Default, Accept Edits, Plan, Bypass [V] | Chatbook tiers Always confirm / Confirm if risky / Auto-run; tools `nbi-notebook-edit`, `nbi-notebook-execute` [V] | Output toolbar **Explain** / **Ask** / **Troubleshoot**; Chatbook auto-describes a code cell on first successful run (sends code to the model) [V] | `nbi.chatbook` metadata per cell; export to plain notebook writes unrun prompts as comments [V] |
| **VS Code Copilot** (docs current Nov 2026) | Chat view (Local harness deprecated, removal Feb 2027); inline chat `Cmd+I` in a cell; **Generate** between cells (`notebook.experimental.generate`); `/newNotebook` [V] | `#` kernel variables; **Add Cell Output to Chat**; hashed cell ids such as `#VSC-aad07f40` [V]. Summary tool gives order, status, MIME types, variables; images to vision models [V] | Inline notebook diff with inserted / deleted / modified cell decorators and Keep / Undo per change; inline chat **Accept and Run** [V] | Agent runs cells; each run shows a "Run Notebook Cell" confirmation with the agent's reason unless auto-approved [V]; told to fix errors before running more [V] | Inline completions [U] | No notebook-specific handling found [U] |
| **Cursor** (2.x to 3.0.12) | Agent chat; Tab and inline edit in cells [U] | `EditNotebook` tool with `target_notebook`, `cell_idx` (0-based index) [U] | Review tab shows raw JSON for notebooks, "a known limitation" (Apr 2026) [V]; earlier only **Keep All**, no per-change undo (Nov 2025) [V] | Agent did not run cells in 2025 reviews; no 2026 source says it changed [U] | None found [U] | `EditNotebook` strips every cell `id` and stream `name`, leaving invalid nbformat; acknowledged, no ETA (Feb 2026) [V] |
| **Claude Code** (2.1.x CLI, VS Code extension) | Terminal or extension chat [V] | `Read` on `.ipynb` returns all cells with outputs and visualizations; errors over 256 KB; refuses over 100 MB [V]. `NotebookEdit` targets `cell_id`; modes `replace`, `insert`, `delete` [V] | Writes the file directly, no preview; feature request for accept / reject (#69115) closed as duplicate [V] | `mcp__ide__executeCode` (VS Code only) appends a cell and asks **Execute** / **Cancel** in a Quick Pick each time [V] | None [V] | Replacing a cell clears its outputs and execution count [V]; open bug #100982 (10 Oct 2026): drops final newline, writes `source` as one string, re-serializes untouched cells [V] |
| **OpenAI Codex** | CLI or app; no native notebook tool found [U] | Curated `jupyter-notebook` skill with templates and `new_notebook.py` [V] https://github.com/openai/skills/tree/main/skills/.curated/jupyter-notebook | Generic file edits [U] | Through MCP servers or skills [U] | None [U] | Depends on skill script [U] |
| **Google Colab** (Gemini; Data Science Agent; Colab MCP) | Gemini spark box or side panel; DSA builds a plan and runs it [V] https://developers.googleblog.com/en/fully-reimagined-ai-first-google-colab/ | Enterprise: `@` searches BigQuery tables in the project, `+` uploads files [V] | "diff view" for edits and error fixes [V]; Enterprise **Accept**, **Accept and run**, **Cancel** [V]; green background for pending agent cells [U] | DSA runs plan steps; user may click **Accept & run** per step [U] | Error fixes proposed in diff [V]; Learn Mode (8 Apr 2026) [V] | Custom Instructions "stored directly within your notebook" [V]; format not documented [U]. `googlecolab/colab-mcp` (Apache-2.0) lets Claude Code drive a browser Colab session [V] |
| **Hex** (notebook agent, Threads) | **Agent** button opens sidebar; threads; prompt queuing (Mar 2026) [V] | `@` cells, tables, dataframes, projects; **Tab** adds selected cell; workspace rules file; semantic models [V] | Pending change per cell, **Confirm** / **Undo**, **Pending changes** modal; deletions **Accept** / **Deny** [V] | Running-cells UI (Apr 2026) [V]; **Fix with agent** may test queries [V]; autorun policy not documented [U] | **Quick fix** on errors [V] | Cloud project; version saved per thread [V] |
| **Deepnote** | Agent sidebar; modes **Edit** and **Ask**; prompt bar under notebook; **Open Deepnote AI** on a block [V] | Block outputs only if **Provide access to block outputs** is on [V] | Summary plus list of changes, before/after diff, **Done** to accept, bin to discard [V] | Edit mode runs blocks and adjusts to results [V] | None documented [U] | Open-source `.deepnote` YAML, snapshots split outputs, `contentHash` provenance [V] |
| **Databricks Genie Code** (renamed from Assistant; docs updated 9 to 12 Nov 2026) | Side panel; full page; slash commands; `/btw` side question; branch a chat [V] | `@table`, notebooks, queries, files; **Add context**; Unity Catalog metadata; with partner AI, data samples and cell outputs [V] | `/fix` and `/doc` show a diff with **Accept** / **Reject** [U, search snippet] | **Allow** / **Skip**; **Auto-approve** by classifier ("not a security boundary" per docs [U]); **Continue** / **Reject** checkpoints; stop button [V] | **Quick Fix** with **Accept and run**; **Diagnose Error** [V] | Workspace notebooks [U] |
| **marimo** 0.25.2 (19 Oct 2026) | Chat panel; `Cmd+Shift+E` on a cell; agent sidebar via ACP (experimental); **marimo pair** for Claude Code / Codex in the terminal [V] | `@variable`; Read only / Suggest edits / Full access [V]; pair reads variables, UI element values, scratchpad [V] | Staged cells with **Keep** / **Discard**, accept all / reject all, next / previous [V] | Full access and pair run cells; reactive graph re-runs dependents; batch validation [V] | None found [U] | Notebook is a `.py` file; accepted cells join it [V] |
| **Positron** (notebook editor default for `.ipynb`; GA in Jul 2026 per release notes [U]) | Assistant chat; Notebook Assistant panel with **Explain This Notebook**, **Fix Errors and Issues**, **Improve This Notebook** [V] | Cell states, execution history, outputs including images and tables [V] | `positron.assistant.notebook.showDiff` (default on): diff for approval [V] | "With your permission" edits and runs cells [V] | Ghost cells after a run; **Generate AI Suggestions**; **Fix** / **Explain** on failed cells [V] | Saves outputs, not execution counts, by default [V] |
| **JetBrains PyCharm Pro / DataSpell** (AI Assistant 2026.2) | `Ctrl+\` **AI Edit Cell**; AI button between cells; chat `/plot` [V] | `#jupyter:df`; dataframe metadata [V] | Generated code shown for review, **Accept** or **Accept and Run** [V] | Only via Accept and Run [V]; agents (Junie, Claude Agent, Codex) on notebooks not documented [U] | **AI Fix Cell**; **Suggestions** icon with data-based prompt ideas; **Explain DataFrame** [V] | Not documented [U] |
| **Zed** REPL | Runs selections or `# %%` blocks in normal files on Jupyter kernels; outputs inline [V] https://zed.dev/docs/repl | No `.ipynb` editor; request open (discussion #32343) [V] | n/a | n/a | n/a | Plain text files [V] |
| **Snowflake CoCo Desktop** agentic notebook | Chat panel on an open `.ipynb` [V] | Reads outputs (values, DataFrames, charts, errors), lists kernel variables, DataFrame schemas and sample rows [V] | Inline **Keep** / **Undo** per agent cell; edit before keeping [V] | Runs a cell, a range or all; interrupts stuck cells; asks before kernel restart [V] | None documented [U] | Plain `.ipynb` [V] |
| **Datalayer Jupyter MCP Server** v2.2.6 (17 Nov 2026), BSD-3 | Any MCP client [V] | Read, insert, delete, move, edit cells; run cells or code; multimodal outputs [V] | Live in JupyterLab via RTC [V] | Agent runs freely; one HN user lets Claude "run top to bottom, debug and fix errors and only ping me when everything is working" [U] | n/a | n/a |
| **Amazon SageMaker Data Agent** | Plan first, then generated cells; **Diagnose with agent** on errors [U] | Selected tables, query history [U] | Accept / reject / accept and run in query editor [U] | User runs generated cells [U] | Diagnose button [U] | n/a |

---

## 3. Top complaints and how to avoid them

| # | Complaint | Evidence | How Bastion avoids it |
|---|---|---|---|
| 1 | **Agent says it edited, editor shows nothing** (stale view, user runs old code) | Claude Code #15379 open since 25 Dec 2025, still reported Aug 2026 ("constantly battling with stale data") [V]; Cursor forum, May 2026 [V]; VS Code Jupyter #17373: edits stick "35% of the time" per one user, agent pastes code into chat instead of the cell [V] | The open notebook view and the agent share one host-side model. Agent tools mutate the model and return the new cell state; the UI updates from the same event stream. No path where the agent writes bytes the view must re-read. |
| 2 | **No undo / revert for notebook edits** | Cursor "CRITICAL DATA-LOSS BUG", Feb 2026, staff: "known issue", advice "make a Git commit" [V]; Cursor "Only Keep All" Nov 2025 [V]; Claude Code `/rewind` fails on notebooks (#40034, closed not planned) [V] | Pending changes are reversible until kept; a checkpoint per agent turn; Bastion's own undo stack on the notebook model, independent of the agent's checkpointing. |
| 3 | **File corruption and noisy diffs** | Cursor `EditNotebook` strips cell ids and stream names, invalid nbformat [V]; Claude Code `NotebookEdit` string `source`, missing final newline, re-serializes untouched cells (#100982 open; #49132 closed not planned) [V] | One nbformat writer that matches `nbformat.write` byte for byte (indent 1, sorted keys, `ensure_ascii=False`, list-of-lines `source`, trailing newline); only touched cells change. Golden-file tests against real Jupyter saves. |
| 4 | **Wrong cell edited, long cells replaced wholesale, mixed-language notebooks break** | vscode-jupyter #17373 [V] | Address cells by stable id plus a human name; offer surgical in-cell edits (string replace within one cell) as well as whole replace; tag cell language (Python, SQL, R) explicitly in the agent view. |
| 5 | **Review shows raw JSON** | Cursor 3.0.12, Apr 2026: "The notebook renderer isn't supported yet in the Review diff/files tabs" [V] | Changes panel renders notebook diffs per cell (source, outputs, metadata separately), like nbdime, never JSON. |
| 6 | **Hidden state and stale outputs mislead the agent** | "Cell outputs are snapshots from whenever the cell last ran, not reflections of current code." (TianPan, 2 Jul 2026) [V]; HN on Mljar Studio: out-of-order execution "llm generation makes that worse" [V] | Track per-cell code hash and upstream hashes; mark stale outputs visibly and in the agent view; "Verify" = restart and run all on the host; Chatbook's rule: bind results to named variables, never rely on `Out[n]` [V]. |
| 7 | **Large notebooks blow the context** | Claude Code Read errors over 256 KB [V]; NotebookRead tool request #60844 closed not planned [V]; Cursor forum "the context window just blows up" [U] | Summary first (ids, names, status, MIME types), read cells on demand, outputs truncated with a pointer, images downscaled (ipyai uses 768 px max [V]). |
| 8 | **Selection does not carry cell identity** | Claude Code #46013 (closed not planned): IDE selection lacks `cell_id`, so Claude reads the whole notebook to find it [V] | Every selection, `@` mention and error sent to the agent carries cell id, name, index and kernel execution count. |
| 9 | **Approval fatigue vs unsafe auto-run** | Claude Code's Quick Pick on every run [V]; Databricks auto-approve classifier [V]; HN users want a human in the loop for analysis [V] | Tiered gating with a static risk scan and per-thread "don't ask again"; never auto-run cells marked expensive or side-effecting. |
| 10 | **Data leaving the machine** | Databricks sends data samples and outputs when partner AI is on [V]; NBI Chatbook sends hand-written code for descriptions even in Always confirm [V]; HN Erdos and Mljar threads ask for local models [V] | Show exactly what goes to the model for each turn; outputs to model opt-in per notebook; the kernel and data stay on the host. |

---

## 4. Gaps nobody fills well (Bastion could own)

1. **Official CLI agents with a first-class notebook surface.** Claude Code's notebook support is thin and its tracker closes notebook requests as "not planned" (#49132, #46013, #60844, #40034, #21912) [V]. Codex relies on a skill [V]. Jupyter AI and NBI wrap Claude Code via ACP or the CLI, but inside JupyterLab only [V]. A native Mac IDE that runs `claude` unchanged, adds a Bastion notebook MCP server (`--mcp-config`) and removes `NotebookEdit` (`--disallowedTools NotebookEdit`) is open ground [V for flags: https://code.claude.com/docs/en/cli-reference].
2. **Reconciling out-of-band edits into a live notebook.** jupyter-live-content says reconciling an outside notebook edit "with live in-memory state ... is unsolved" and refuses to reload notebooks [V] https://github.com/jupyter-ai-contrib/jupyter-live-content . Agents will still sometimes write the file via Bash. Bastion's host watcher can turn such writes into a staged per-cell change instead of a silent overwrite.
3. **Agentic prompt cells in plain `.ipynb`.** Chatbook generates one cell per prompt with a dedicated kernel and GPL code [V]; Solveit is a hosted service [V]; marimo's prompt cells are only an idea mentioned by a maintainer on HN [U]. Nobody combines an intent on any cell kind, multi-cell agent plans, run gating and clean nbformat.
4. **Stable, human `@cell` references.** Numbers shift; VS Code uses hashed ids, NotebookEdit raw `cell_id`, Hex cell names [V]. Nobody offers `@load_data` (auto-named from the def, variable or heading, renameable) that survives reorder and resolves to the nbformat id.
5. **Provenance and staleness for plain Jupyter.** Deepnote has `contentHash` in its own format [V]; marimo has reactivity in its own format [V]. Nobody shows "this output came from an older version of this cell" in a standard `.ipynb`.
6. **Remote kernel that survives the client.** Bastion's host topology means runs continue when the laptop closes and the client catches up. Datalayer advertises "execution survives a disconnect" only for its hosted sandboxes [V]. Local-first tools tie the kernel to the open UI (Databricks: "requires the current tab to remain open to complete multi-step tasks" [V]).
7. **Parallel variants.** Several agents trying different analyses of the same notebook on separate worktrees, then comparing outputs side by side. Not found anywhere [U].
8. **"Done" means reproducible.** No product makes restart-and-run-all in a clean kernel the agent's default acceptance check [U]; the TianPan post recommends exactly this [V].

---

## 5. Risks and unknowns

- Permission bypass: Claude Code issues report deny rules and PreToolUse hooks on Edit / Write / NotebookEdit not enforced in some modes, and the model routing writes through Bash (#91574, #89251, #94657, all open) [V]. Bastion cannot rely only on deny rules; the host watcher (gap 2) is the safety net.
- ACP vs MCP: Jupyter AI, marimo and NBI connect Claude Code via ACP adapters (`@agentclientprotocol/claude-agent-acp`) [V]. Check the compliance research before choosing ACP, since the brief says run the official binary unchanged; the adapter wraps the Agent SDK, not the `claude` CLI [U].
- Cursor's 2026 notebook state may have improved after 3.0.12; no changelog found [U].
- Colab consumer UI details (green pending cells, per-step Accept and run) come from secondary sources [U].
- Kernel protocol on the host: Bastion needs a Jupyter kernel client (ZMQ messaging) on the host; not researched here.

## 6. What to prototype first

1. Host-side notebook model plus byte-stable nbformat writer; round-trip 50 real notebooks and diff against `nbformat.write` output.
2. Bastion notebook MCP server with five tools: `notebook_summary`, `read_cells`, `propose_cell_edits` (staged batch), `run_cells` (gated), `read_output` (text, truncated; images). Run `claude --mcp-config bastion-nb.json --disallowedTools NotebookEdit` against it.
3. Staged per-cell review UI in the Swift client: Keep / Discard per cell, Keep all, Previous / Next, follow mode.
4. Intent field on cells plus `@` menu (cells by name, variables with schema, last error).

---

## Sources

Primary docs and code (read today, 19 Nov 2026):
- Jupyter AI v3 getting started: https://jupyter-ai.readthedocs.io/en/v3/getting-started.html
- Jupyter AI v3 user guide: https://jupyter-ai.readthedocs.io/en/v3/users/index.html
- Jupyter AI releases (3.0.0, 3.1.0, 3.2.0): https://github.com/jupyterlab/jupyter-ai/releases
- jupyter-ai-acp-client 0.3.4: https://pypi.org/project/jupyter-ai-acp-client/
- Jupyter AI contrib repos: https://github.com/jupyter-ai-contrib (jupyter-ai-tools, jupyterlab-ai-commands, jupyterlab-diff, nb-cli, jupyter-live-content, jupyter-server-documents, jupyter-ai-magic-commands)
- NBI README and Chatbook: https://github.com/plmbr/notebook-intelligence and https://github.com/plmbr/notebook-intelligence/blob/main/docs/chatbook.md
- VS Code notebooks with AI: https://code.visualstudio.com/docs/copilot/guides/notebooks-with-ai
- VS Code checkpoints: https://code.visualstudio.com/docs/copilot/chat/chat-checkpoints
- Copilot Chat tool names and notebook tools: https://github.com/microsoft/vscode-copilot-chat/blob/main/src/extension/tools/common/toolNames.ts and https://github.com/microsoft/vscode-copilot-chat/tree/main/src/extension/tools/node
- VS Code notebook chat editing: https://github.com/microsoft/vscode/tree/main/src/vs/workbench/contrib/chat/browser/chatEditing/notebook
- Claude Code tools reference: https://code.claude.com/docs/en/tools-reference
- Claude Code VS Code (Jupyter section, `mcp__ide__executeCode`): https://code.claude.com/docs/en/vs-code.md
- Claude Code CLI reference: https://code.claude.com/docs/en/cli-reference
- Claude Code issues: https://github.com/anthropics/claude-code/issues/100982 , /15379 , /49132 , /69115 , /40034 , /46013 , /60844 , /21912
- OpenAI jupyter-notebook skill: https://github.com/openai/skills/tree/main/skills/.curated/jupyter-notebook
- Cursor 1.0 changelog: https://cursor.com/changelog/1-0
- Cursor forum: https://forum.cursor.com/t/critical-data-loss-bug-cursor-agent-changes-in-jupyter-notebooks-cannot-be-undone-or-reverted/151038 , https://forum.cursor.com/t/editnotebook-tool-silently-strips-required-fields-from-ipynb-files-producing-invalid-notebooks/151314 , https://forum.cursor.com/t/jupyter-notebook-changes-do-not-appear-in-the-notebook-editor-or-git-changes/156700 , https://forum.cursor.com/t/cursor-notebook-editor-does-not-refresh-after-agent-edits-ipynb-files/161032 , https://forum.cursor.com/t/there-is-no-undo-feature-for-jupyter-notebook-inside-the-chat-only-keep-all/143237
- VS Code Jupyter issue: https://github.com/microsoft/vscode-jupyter/issues/17373
- Colab AI-first: https://developers.googleblog.com/en/fully-reimagined-ai-first-google-colab/
- Colab Enterprise DSA: https://docs.cloud.google.com/colab/docs/use-data-science-agent
- Colab Learn Mode and Custom Instructions: https://blog.google/innovation-and-ai/technology/developers-tools/colab-updates/
- Colab MCP: https://github.com/googlecolab/colab-mcp
- Hex notebook agent: https://learn.hex.tech/docs/explore-data/notebook-view/notebook-agent
- Hex AI overview: https://learn.hex.tech/docs/getting-started/ai-overview
- Hex launch post: https://hex.tech/blog/introducing-notebook-agent/
- Hex changelog: https://learn.hex.tech/changelog/2026-03-24 and https://learn.hex.tech/changelog/2026-04-30
- Deepnote agent: https://deepnote.com/docs/deepnote-agent
- Deepnote open source: https://github.com/deepnote/deepnote
- Databricks Genie Code: https://docs.databricks.com/aws/en/genie-code/agent-mode , https://learn.microsoft.com/en-us/azure/Databricks/notebooks/ds-agent , https://learn.microsoft.com/en-us/azure/databricks/genie-code/use-genie-code
- marimo AI: https://docs.marimo.io/guides/editor_features/ai_completion/
- marimo pair: https://docs.marimo.io/guides/generate_with_ai/marimo_pair/
- marimo blog: https://marimo.io/blog/notebooks-as-a-tool-for-agents
- marimo staged cells: https://github.com/marimo-team/marimo/tree/main/frontend/src/components/editor
- Positron notebook editor: https://positron.posit.co/positron-notebook-editor.llms.md
- Positron announcement: https://opensource.posit.co/blog/2026-03-16_notebooks-march-announcement/
- Positron ghost cell issues: https://github.com/posit-dev/positron/issues/12024 , /12027 , /12028 , /13560
- JetBrains AI in Jupyter: https://www.jetbrains.com/help/ai-assistant/2026.2/ai-in-jupyter-notebooks.html
- Zed REPL: https://zed.dev/docs/repl
- Snowflake CoCo Desktop agentic notebook: https://docs.snowflake.com/en/user-guide/cortex-code/cortex-code-desktop/agentic-notebook
- Datalayer Jupyter MCP Server: https://github.com/datalayer/jupyter-mcp-server
- Solveit features: https://www.fast.ai/posts/2025-11-07-solveit-features.html
- ipyai: https://github.com/AnswerDotAI/ipyai
- nbstripout, nb-clean, Jupytext, nbdime releases: https://github.com/kynan/nbstripout , https://github.com/srstevenson/nb-clean , https://github.com/mwouts/jupytext , https://github.com/jupyter/nbdime

Discussion and secondary (read today, opinions):
- TianPan, "Notebooks Are Hostile Territory for Coding Agents", 2 Jul 2026: https://tianpan.co/blog/2026-07-02-notebooks-are-hostile-territory-for-coding-agents
- HN, marimo pair (7 Apr 2026): https://news.ycombinator.com/item?id=47678844
- HN, Mljar Studio (2 May 2026): https://news.ycombinator.com/item?id=47985077
- HN, Erdos (27 Oct 2025): https://news.ycombinator.com/item?id=45722635
- HN, Livedocs (10 Feb 2026): https://news.ycombinator.com/item?id=46964162
- SageMaker Data Agent (secondary): https://docs.aws.amazon.com/sagemaker-unified-studio/latest/userguide/data-agent-getting-started.html
