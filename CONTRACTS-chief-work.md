# Chief work

## 1. Compatibility and responsibility

A host has one Chief. A request has one responsible Chief thread. Owner messages in other Chief threads may clarify it without taking it over. One message may start several requests, contribute to several, or do neither. Answer a small question directly. Use an existing worker when appropriate. A link never creates a chat, a workspace, an execution dependency or a permission.

The engine runs plans. Chief handles informal actions using the existing draft, steering, Undo and confirmation rules. A worker cannot grant itself access, accept a result on behalf of the owner, or substitute for an independent reviewer. A stopped lane stays stopped after a late answer, report or reconnect. Existing plan publication and owner merge rules still apply.

Extend [part 30](CONTRACTS-30.md) §§2, 5–8, 10 and 11. Preserve the existing normal-turn rule for legacy work. Preserve transient routine wakes for all work. Preserve the original wire forms of StartPlan, ChiefItem, AnswerChiefItem and AnswerCurrentChiefItem and the exact checks in [the checked answer contract](CONTRACTS-current-chief.md).

## 2. Additive protocol 2

A missing capability is false. Exclude the capability and new commands from protocol 1. No private history in snapshots, broadcasts, replay logs, diagnostics or command-result storage. Existing plan snapshots may carry the compact worker state visible to plan readers. Keep the aggregate encoded plan within PLAN_BYTES_MAX. Never truncate an identity to fit.

| Parent | Field | Meaning |
| --- | --- | --- |
| HostSnapshot | 36 · supports_chief_work | This connection supports checked start, edits, resolution and request history. |
| Plan | 12 · requires_worker_reports | False by default. Set in the proposal before approval and retained on revision. |
| Plan | 13 · work_revision | Opaque host-issued bytes for this exact plan, including the current attempt, policy and route. Absent for legacy work. |
| PlanLane | 18 · route_reason | Why this route was proposed or explicitly selected. Existing agent, model and effort are the proposal. |
| PlanTask | 12 · attempt | Current WorkerAttempt. Keep older attempts in host history keyed by the original dispatch. |
| Command | 404 · start_reported_plan | App only, normal lane. Return the existing plan result. |
| Command | 405 · resolve_worker_attempt | App only, normal lane. Return the existing plan result. |
| Command | 406 · read_chief_work | App only, beside, no side effects. Return chief_work. |
| Command | 407 · change_chief_request | App only, normal lane, conditional. Return chief_work. |
| Command | 408 · change_reported_plan | App only, normal lane. Return the edited plan. |
| CommandResult | 251 · chief_work | The requested authorized view, including its exact target. |

Use the same authenticated app-only boundary as checked Chief answers on Mac and iPhone and no stored results for every new command. Recheck the host, pairing, connection generation, target and capability at enqueue and reply. No automatic mutation retries. A lost response means unconfirmed. Reconcile from a fresh read.

- **StartReportedPlan** carries plan_id and the revision shown to the owner. Use an engine-issued opaque revision over the complete proposal. Include the route and policy. A timestamp alone cannot distinguish simultaneous revisions. Recheck under the plan change lock, consume the displayed version once and publish the resulting plan. Old start paths reject such plans, including Chief's conversational start. Revised proposals require fresh approval. A running legacy plan cannot be silently upgraded.
- **ChangeReportedPlan** carries the original ChangePlan and the displayed work_revision. Apply a drop, step switch or owner answer only to that precise plan. A reused question number cannot authorize an answer. Reject an unversioned ChangePlan for this policy. The ordinary stop command remains available.
- **ResolveWorkerAttempt** carries the plan, lane, task, original attempt prompt, the revision shown and the owner's resolution text. Require a live, paused, resolvable assignment and a nonblank resolution. Preserve the old attempt and create a fresh dispatch identity under the same plan lock. A route change needs new approval. No resolution for a stopped task or an already superseded attempt.
- **ReadChiefWork** carries the selected Chief thread and optionally an exact source chat and prompt pair or a request ID. Validate that the selected host owns all referenced records. **ChiefWork** echoes that selection, observation time, truncation status, opaque selection_revision and only authorized records. Return a revision even for an empty complete selection so the first creation can be checked. Distinguish an empty response, missing reference, expired evidence, obsolete connection and incomplete read.
- **ChangeChiefRequest** carries that target, an explicit create, attach or detach operation, the expected revision and exact typed source. Creation requires an owner message and an intended outcome. Allocate the request ID on the host. A correction cannot rewrite the source or run, retry, stop, approve, reassign or bill the work. On an uncertain result, read the current links.

Compare work_revision under the plan lock against the currently published and persisted plan. Assign a fresh revision on each substantive change, including replacement with an earlier version. Preserve it for an identical publication. For a history edit compare selection_revision under the same transaction that writes the association. Check the request revision too when it exists. An incomplete page cannot authorize replacing the whole set. Requests for a different route go through a revised proposal. Neither client edits an approved route in place.

## 3. Attempt and report

Bind work to an existing action ID or a plan, lane and task tuple. Bind its attempt to the local host, Chief thread, workspace ID and creation time, chat, dispatched prompt and actual worker turn. Establish the turn from the matching TurnStarted event. A later turn in the same chat never inherits the assignment. Reject an unknown, ambiguous, stale or mismatched identity before accepting a report. A report-only follow-up retains the original work identity and has its own prompt and turn.

WorkerAttempt stores prompt_id, turn_id, report_only, optional report, has_resolution, outcome, and the original work prompt when collecting a missing report. Persist the owner's resolution text separately under the fresh prompt ID in the same transaction. The runner loads it at dispatch. A missing resolution prevents the send. Clear the private entry when the attempt ends, is replaced or is stopped. Neither the published plan nor its history carries that text. Store host timestamps and observed route independently of the worker's words. WorkerReport has a typed WorkerOutcome (completed, blocked, partial or failed), a nonblank summary, reported checks, remaining work, question and permitted evidence references. Unspecified is invalid. The engine can also display pending and unconfirmed states. Keep untrusted text bounded by the existing Chief limits. Apply CHIEF_WAKE_ANSWER_BYTES to the compact report and CHIEF_TEXT_MAX_BYTES to the complete dispatched prompt, including the brief. Reserve report and diagnostic space before approval. Reject a proposal that cannot accommodate the required reports. Never drop the report requirement.

Expose report_to_chief only in the assigned worker context. Validate both tool listing and execution against the actual caller and current assignment. The engine supplies all authoritative identity, timing, terminal facts and routing fields. Identical replays are harmless. A conflicting report fails. The owner-facing report_result stays separate.

| Observed state | Effect |
| --- | --- |
| Current report, work still active | Wait for the matching terminal event. |
| Completed report and matching normal end | Advance once, subject to the existing task, review and owner checks. |
| Blocked or partial and matching normal end | Leave the task unfinished. Show the reported reason and who can resolve it. Pause only the affected lane. |
| Failed report or failed, cut, stopped or replaced turn | Failure or invalidation takes precedence over any success claim. Apply existing stop rules. |
| Normal end, no report | Reconcile stored facts first. Ask once for the missing report only. The follow-up asks for a report without edits. It does not resubmit the assignment or grant extra permissions. If still missing, show unconfirmed. |
| Superseded attempt | Reject delayed submissions. Preserve historical observations. |

Keep the pure step deterministic. Store chosen identities before sending. Recheck cancellation and assignment immediately before each effect. A blocking report is separate from a plan question, a tool permission and the owner's test. For a direct assignment, preserve the existing action status as a delivery fact. Display the work outcome separately.

The host checks the rendered assignment on proposal, revision, owner edit and checked start. Include the selected owner words, any answer, the task template and reporting instructions. A failed size check leaves the previous version intact. Budget the encoded attempts and IDs for each outstanding task, then a failure reason on the attempt, task and lane, even when a report is already waiting for its terminal event. A report-only prompt starts at the host time that closes the original attempt, including a same-millisecond transition.

## 4. Recovery

An empty running record with no items, lanes or change timestamp stays open on restart. It cannot establish that work finished. A checked proposal has a change timestamp and retains the normal completion rule even with no worker lanes.

Keep generic progress in the existing transient queue. Record critical source identities atomically with the corresponding new or replaced open item, attempt or plan change. Use a separate namespaced record in the existing engine metadata table. No schema bump or historical backfill. Bind a replaceable item to its exact open body and a unique revision, even if its ID and creation time repeat. Do not copy raw answer notes or private prompts into tracking metadata.

The checked owner answer still makes its single conditional write, publishes the updated item and emits the existing event. Reconciliation reads the source independently. A plan question or owner test belongs to the runner. An informal decision belongs to its originating Chief thread. Never send both paths to resume one task. Durable and transient paths must agree on one delivery identity.

Use one immutable delivery per critical notice. A pending notice uses its original prompt ID for all reconciliation. An accepted or delivered prompt must never cause a new send. A cancelled, stopped, transferred, replaced or inaccessible source cannot be revived by recovery. A failed read is unknown. Recheck later without assuming absence. A review, publication, permission, stop or merge is never replayed to test whether it happened.

Use PLAN_RECHECK to reconcile alongside actual lifecycle events. Use CHIEF_QUESTION_WAIT for a diagnostic of unexplained inactivity while the host is awake. Suppress inactivity warnings while waiting for an owner, a tool, a queue, compaction, a known retry or an account reset. Describe setup delays, ended sessions and unconfirmed delivery separately. Reset elapsed observation after sleep. Deduplicate warnings per attempt and condition. Clear on progress. Silence never permits killing a worker, changing a route or replaying a task.

Use the live chat sequence and open tools when observing inactivity. A host snapshot can omit sequence-only progress. A busy or unavailable chat cannot establish silence.

## 5. Request history and evidence

Chief can use `overview` with `owner_messages` set to true to obtain the current conversation's recent delivered owner prompt IDs. Previews are transient. For a new proposal set `requires_worker_reports` to true. For a direct assignment pass an object with a `brief` and optional `requests` in the existing `text` field of `send` or `prompt` field of `start_chat` or `start_workspace`. Plain string messages and plans without the policy preserve legacy behavior. Use the optional `requests` array to record the intended outcomes atomically with that proposal or assignment. Each element supplies a title and an array of exact owner prompt IDs in `prompts`. On a plan it also supplies the corresponding task or owner-question numbers in `items`.

For example, if one message asks for a CSV export and a chart based on the same filter, both requests can point to the same filter task. A later message changing the date range can clarify both. The task executes once. If both depend on one decision, one answer unblocks both. An unrelated message needs no link.

An item or plan question has a source revision computed as SHA-256 over the binary protobuf of its open body. Clear choice_id, note and answered_ms on ChiefItem, or answer alone on PlanItem, before hashing. The app must supply this revision when attaching a decision. An answer preserves the link. A replacement invalidates the old link.

Use host-scoped identifiers. Each link has a unique pair of request ID and typed immutable reference. The reference identifies a delivered owner message, a work item, an exact Chief item revision or a versioned plan question. Link a shared work item to several requests. It has one execution and one set of attempts. Retain the single-placement rule for a plan TASK. Each saved request requires a delivered owner message. An existing assignment can be attached explicitly later. Removing a history link cannot cancel anything.

Return request ID, revision, owner thread, intended outcome, exact public source references, shared work and affected decision references. Use assignment IDs to deduplicate attempts and totals. Bind every result to its own revision and keep the worker claim separate from the observed terminal event, repository observations, reviewer verdict, owner test and explicit acceptance. Record observation time, source, scope, revision when known and effective freshness. Unattributed usage stays unknown. Never infer test counts, verified success or approval from a normal exit.

History is a bounded, explicit host read. Use CHIEF_READ_TURNS_MAX for the page and CHIEF_READ_MAX_BYTES for the encoded reply, with a cut flag for omitted records. Return stable IDs so a request can be opened individually. Do not expose raw prompts, notes, private paths, server settings or credentials. Verify the source is still visible on every read. Delete dependent private content with its source. Preserve only an unavailable reference when another live request still needs it. Never match a recreated workspace by name.

An unfiltered thread read can also return recent delivered assignments without a request in `work`, after linked entries and within the same page limits. These entries have an action reference, no request IDs and a matching attempt. Show a public label derived from the action ID, never the first prompt or chat title. A message or request selection still contains only its linked work. A message selection can correct an associated request from another conversation after both revisions and reverse membership are checked. The original conversation remains responsible. Store new direct assignments and their links together off the async runtime, keeping the creation lock through publication and hold scheduling.

A Mac Check remains an explicit owner action under [the Check contract](CONTRACTS-workspace-check.md). The latest successful local observation is useful only for the precise host, workspace instance, clean tree, head, base and scope verified at observation. Historical success stays historical after a change. Missing verification is unknown. Never trigger a command from Chief history. No saved command, output, or reusable authorization in a receipt.

For [owner test answers](CONTRACTS-17.md#74-test-items-from-contextreviewjson), a background refresh can display the previous review while a read is in progress. Before saving an answer, wait for that read and check the current review file. The wait and the check share one `FOLDER_ACCESS_WAIT` deadline. If the file cannot be verified in time, log the cause and leave the answer unsaved.

## 6. Routing and presentation

Filter by the actual registered host entries, installed capabilities, sign-in state when known, available models and efforts, account policy and applicable limits. Keep an explicit selection. Do not infer free capacity from an absent or expired sample. For ACP, distinguish the supported default from a model that can be verified only in a chat. Preserve the existing reviewer preference and any explicit reviewer.

Recommend an eligible route before approval. Explain the constraint or relevant observed history. With inconclusive evidence prefer the eligible existing default and describe uncertainty. Use at most PLANS_LIST_MAX recent plans. Compare matching task kind, size and risk using observed agent, model and effort. Require repeated clean completions for both routes in every relevant category. Require at least as many clean completions, no more unsuccessful attempts, lower mean duration, and no greater mean new-input plus output token count. Exclude retries and failed reviews from clean completions. Unknown measurements cannot justify switching. Count a shared attempt once. Persist the choice and explanation through restart. Revalidate at dispatch. If the route is no longer available, show the reason and wait. Never silently change an approved or live assignment.

Mac and iPhone show the same state and distinguish active work, waiting on Chief, waiting on an owner, failed, unconfirmed, stale and complete. Keep routine success details expandable and all direct answers visible. Preserve failures, unknowns, Undo, drafts, permission controls, decision delays, owner tests and existing accessibility behavior. Open a shared question once. Show which requests would be affected by stopping shared work. Retain the full transcript. A disconnected or older client cannot use a stale presentation to approve or resume.


Bind a provider’s first model in the proposal when it supplies the default. Otherwise empty model and effort values mean the agent defaults. A changed chat must return to the approved values before resolution or dispatch. A queued assignment that no longer matches stays queued. The owner can restore the settings and retry or cancel the prompt. Any review correction excludes a clean completion. A currently exhausted account window disqualifies a recommendation even when the weekly window has room. The host checks Codex effort for the proposed account and model. The apps can approve an ideas-only proposal with no lanes.

These rules apply to reported work on updated hosts and clients. The wire forms, legacy assignments and plain string messages stay unchanged. Update both clients with the host for unlinked history. An older client that validates only linked entries can reject the expanded thread read. A previously proposed provider default missing its concrete model needs a revised proposal before approval.

## 7. Verification

Run `BASTION_E32_LAUNCHD=1 RUST_TEST_THREADS=3 BASTION_MAC_TEST_BATCH_SIZE=100 scripts/gate.sh S4800 E4801 E4802 E4803 A4804 E4805 E4806 A911 A4121 I4801 I4804 E1712` before merge on a Mac with a login session. Keep protocol compatibility and generated binding checks alongside the worker, recovery, request graph, evidence, routing and Swift interaction tests.

- Exercise a queued assignment through a model change, restore and retry. Reopen blocked work before attempting resolution on another route. Check the rendered prompt and encoded failure budgets, missing-report times and live progress. Reopen an unlinked assignment, attach it, then correct a clarification from a second thread. Check that the clients accept unlinked rows only on a complete-thread selection and keep filtered reads scoped to their links.
- The [two-client test](engine/work/tests/i4804_chief_clients.rs) uses two app credentials over a local socket and a loopback WebSocket. Conflicting edits must have one winner. After reopening the store both clients must see the same work and reject a stale edit. Opposing answers must resolve once.
- The [worker test](engine/work/tests/i4801_codex_chief.rs) normally runs offline and verifies that a missing report stays unconfirmed. Its opt-in live path uses one synthetic Codex turn on the signed-in account. The test may grant a single approval for the exact arithmetic report on that assignment. A different request fails the check. Chief uses a recording in both cases.
- Run `tests/p7/done-chief.sh` on a disposable iPhone simulator. It replaces the test install on “Bastion p7”, pairs with a temporary loopback host, relaunches the app, and checks Chief’s activity controls and Requests through the Dashboard.

For a live release check use a disposable host with a paired Mac and physical iPhone. Check simultaneous edits of the same proposal, restart after a worker blocks, answer once, then inspect the same request on both devices.

## 8. Mac connection timing

The verified welcome selects the Mac in Talk. Until the first snapshot for that connection arrives, show that the panel is waiting and keep microphone controls unavailable. The first snapshot preserves the idle session. A later epoch change or lost connection invalidates it. Neither event starts audio.

The terminal list and the New Terminal reply can arrive in either order. Follow the stream immediately. Present the requested tab and its selection together once the reply identifies it. An older reply cannot override a later selection. An error, disconnect or change of destination releases any tabs waiting for the reply.
