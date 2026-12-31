//! Card E3005. Plans: Chief's tools, the commands and the check
//! (CONTRACTS-30.md 8.1 to 8.4).
//!
//! The lead wrote the signatures and the calls (card S3001):
//! `Engine::chief_tools` offers `tools()` to a thread, `Engine::chief_tool`
//! hands the five tools to `call`, and `Engine::run` calls `read_plan`,
//! `list_plans`, `change_plan`, `start_plan` and `stop_plan`.
//!
//! A plan comes in as JSON: `plan_schema` says its form once, and `conform`
//! reads a call against it. The pure `check` then gives the plan as the
//! engine keeps it. Every change of a stored plan takes
//! `Engine::plan_changes` from its read to its `publish_plan`, so two
//! changes of one plan come one after the other.
//!
//! What a stored plan holds, for the runner (card E3006). Each lane has an
//! ID, a git project of the owner, at least one task, and at most one step
//! of each kind, the review first. `after_lane_id` is empty or the ID of
//! another lane of the plan, with no circle. `waits_for_item` is 0 or the
//! number of a `QUESTION_FOR_OWNER` item. This file sets a plan `PROPOSED`,
//! `RUNNING` at its start and `STOPPED`; a lane `WAITING`, `DROPPED` (each
//! of its tasks is) and `STOPPED`; a task `WAITING` and `DROPPED`; a step
//! `WAITING` and `OFF`. Every other state is the runner's, and a lane that
//! the runner started changes here only to `STOPPED`.
//!
//! The owner's yes is for one version of a plan (8.1): a plan is approved
//! while `started_ms` is not older than `changed_ms` (`approved`). A change
//! by Chief sets `changed_ms` alone, a yes sets `started_ms`, and a change
//! by hand moves both when the plan was approved. The runner starts a lane
//! that waits only while the plan is approved.

use std::collections::{HashMap, HashSet};

use bastion_agent::hub::CallOutcome;
use bastion_agent::tools::{ChiefTool, HubTool};
use bastion_core::limits::{
    CHIEF_TEXT_MAX_BYTES, CHIEF_WAKE_ANSWER_BYTES, EVENT_NAME_MAX_BYTES, IDEA_TEXT_MAX_BYTES, IDEA_TITLE_MAX_BYTES, PLAN_BYTES_MAX,
    PLAN_LANES_AT_ONCE, PLAN_LANES_MAX, PLAN_QUEUE_TASKS_MAX, PLAN_TASKS_MAX, PLANS_LIST_MAX,
};
use bastion_core::{EngineError, text};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::change_plan::Change;
use prost::Message;
use serde_json::{Value, json};

use super::{ChiefEvent, answered, argument, hub_tool, optional_argument, refused, unknown_id};
use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, failed, now_ms};

/// 8.1: what `start_plan` answers Chief when the owner did not write in the
/// thread after the last change of the plan.
const NOT_SEEN: &str = "The owner has not seen this version. Show it and wait for his yes.";

/// `PlanTask.kind` (2.2).
const TASK_KINDS: [&str; 7] = ["copy", "style", "bug", "feature", "test", "docs", "research"];

/// 8.3 rule 6: the kinds of task whose result the owner can see.
const SEEN_KINDS: [&str; 4] = ["copy", "style", "bug", "feature"];

/// `PlanTask.size` (2.2).
const SIZES: [&str; 3] = ["S", "M", "L"];

/// `PlanItem.kind` as Chief writes it.
const ITEM_KINDS: [(&str, pb::PlanItemKind); 5] = [
    ("task", pb::PlanItemKind::Task),
    ("idea", pb::PlanItemKind::Idea),
    ("question_for_owner", pb::PlanItemKind::QuestionForOwner),
    ("question_to_chief", pb::PlanItemKind::QuestionToChief),
    ("not_placed", pb::PlanItemKind::NotPlaced),
];

/// `PlanStep.kind` as Chief writes it.
const STEP_KINDS: [(&str, pb::PlanStepKind); 2] = [("review", pb::PlanStepKind::Review), ("owner_test", pb::PlanStepKind::OwnerTest)];

/// What this card keeps in memory (`Inner::chief`): what makes the changes
/// of one plan come one after the other.
#[derive(Default)]
pub(crate) struct State {
    /// Held from the read of a stored plan to its `publish_plan`.
    changes: tokio::sync::Mutex<()>,
}

/// A project as `check` knows it (8.3 rule 3).
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct HostProject {
    pub(crate) project_id: String,
    /// For the sentences, and for the text of `read_plan`.
    pub(crate) name: String,
    pub(crate) kind: pb::ProjectKind,
    /// Chief's own project (section 1): no lane works there.
    pub(crate) chief: bool,
}

/// What `check` knows of the host (8.3 rule 3).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub(crate) struct Host {
    /// Every project of the host, Chief's and the plain folders included:
    /// the check says which of the three a lane named.
    pub(crate) projects: Vec<HostProject>,
    /// The IDs of the agents of the registry.
    pub(crate) agents: Vec<String>,
}

/// A plan that passed `check`.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Checked {
    /// The plan as the engine keeps it: with its IDs, its states, its steps
    /// and its `cost` line (8.3 rules 5 to 8).
    pub(crate) plan: pb::Plan,
    /// What the check changed, one sentence each, in the order of 8.3: the
    /// answer of the tool holds them.
    pub(crate) changes: Vec<String>,
}

// ------------------------------------------------------------- the schema

/// The arguments of `propose_plan` (8.1) as JSON Schema: the messages of
/// 2.2 with no state and no ID of a workspace or a chat. It is written here
/// once: the hub lists it, `conform` reads a call against it, and
/// `change_schema` adds `plan` to it.
fn plan_schema() -> Value {
    let item_kinds: Vec<&str> = ITEM_KINDS.iter().map(|(name, _)| *name).collect();
    let step_kinds: Vec<&str> = STEP_KINDS.iter().map(|(name, _)| *name).collect();
    let item = json!({
        "type": "object",
        "additionalProperties": false,
        "required": ["number", "said", "kind"],
        "properties": {
            "number": {"type": "integer", "minimum": 1, "description": "From 1, each number once."},
            "said": {"type": "string", "minLength": 1, "description": "The owner's own words."},
            "kind": {
                "type": "string",
                "enum": item_kinds,
                "description": "task: something to change in a project. idea: a thought with no ask yet; it is saved to Ideas when the plan starts. question_for_owner: you cannot decide alone. question_to_chief: you answered it yourself. not_placed: you could not place it.",
            },
            "note": {
                "type": "string",
                "description": "question_for_owner: the question. question_to_chief: your answer. not_placed: why. Needed for these three.",
            },
        },
    });
    let task = json!({
        "type": "object",
        "additionalProperties": false,
        "required": ["items", "title", "kind", "size", "high_risk", "prompt", "files"],
        "properties": {
            "task_id": {
                "type": "string",
                "description": "change_plan only: the task_id of a task that you keep, as read_plan prints it. Leave it out for a new task.",
            },
            "items": {
                "type": "array",
                "minItems": 1,
                "items": {"type": "integer", "minimum": 1},
                "description": "The numbers of the task items it comes from. Each task item is in exactly one task.",
            },
            "title": {"type": "string", "minLength": 1, "description": "A few words."},
            "kind": {"type": "string", "enum": TASK_KINDS},
            "size": {"type": "string", "enum": SIZES},
            "high_risk": {
                "type": "boolean",
                "description": "True for payments, auth, the database, a public API, tokens or deletion. Its lane gets a review by another agent.",
            },
            "prompt": {
                "type": "string",
                "minLength": 1,
                "description": "What the agent is told: what to do, and what done looks like. The engine adds the owner's own words.",
            },
            "files": {
                "type": "array",
                "items": {"type": "string"},
                "description": "The files it will likely touch, as paths from the root of the project. Two lanes of one project with a file in common are put one after the other.",
            },
            "waits_for_item": {
                "type": "integer",
                "minimum": 1,
                "description": "The number of a question_for_owner item whose answer this task needs. Only this task waits.",
            },
        },
    });
    let step = json!({
        "type": "object",
        "additionalProperties": false,
        "required": ["kind"],
        "properties": {
            "kind": {"type": "string", "enum": step_kinds},
            "agent": {
                "type": "string",
                "description": "review only: the ID of the agent that reviews. Left out: the engine picks one of another family.",
            },
        },
    });
    let lane = json!({
        "type": "object",
        "additionalProperties": false,
        "required": ["title", "project_id", "tasks"],
        "properties": {
            "lane_id": {
                "type": "string",
                "description": "A key of yours for after_lane_id, as \"A\": the engine gives the lane its own ID. In change_plan: the lane_id of a lane that you keep, as read_plan prints it.",
            },
            "title": {"type": "string", "minLength": 1, "description": "A few words: it is the title of the PR."},
            "project_id": {"type": "string", "minLength": 1, "description": "The ID of a git project, as overview prints it."},
            "queue": {
                "type": "boolean",
                "description": format!("True for a queue: at most {PLAN_QUEUE_TASKS_MAX} small tasks of low risk, each its own commit."),
            },
            "tasks": {"type": "array", "minItems": 1, "items": task, "description": "In the order they run, in one chat."},
            "steps": {
                "type": "array",
                "items": step,
                "description": "After the last task: a review by another agent, a test by the owner. The engine adds the review for a task of high risk and the owner's test for a task of kind copy, style, bug or feature: name a step only to add one, or to pick the reviewer.",
            },
            "after_lane_id": {"type": "string", "description": "The lane_id of the lane that must be merged before this one starts."},
            "why": {
                "type": "string",
                "description": "Why it is after that lane, or why its tasks share a lane: \"5 after 4: both change the screen of one idea\".",
            },
            "agent": {"type": "string", "description": "The ID of the agent of its chat. Left out: the default."},
            "model": {"type": "string", "description": "Left out: the default of the agent."},
            "effort": {"type": "string", "description": "Left out: the default of the agent."},
        },
    });
    json!({
        "type": "object",
        "additionalProperties": false,
        "required": ["title", "items", "lanes"],
        "properties": {
            "requires_worker_reports": {"type": "boolean", "description": "Set true for new work. The owner approves in the app and each worker must report its outcome."},
            "title": {"type": "string", "minLength": 1, "description": "A few words for the whole request."},
            "items": {
                "type": "array",
                "items": item,
                "description": "Every thing the owner said, in his order. Nothing is left out and nothing is made up.",
            },
            "lanes": {
                "type": "array",
                "items": lane,
                "description": format!(
                    "At most {PLAN_LANES_MAX}, with at most {PLAN_TASKS_MAX} tasks in all. A lane is one workspace and one PR; lanes run side by side."
                ),
            },
        },
    })
}

/// The arguments of `change_plan` (8.1): those of `propose_plan`, and
/// `plan`.
fn change_schema() -> Value {
    let mut schema = plan_schema();
    schema["properties"]["plan"] = json!({"type": "string", "minLength": 1, "description": "The ID of the plan."});
    if let Some(required) = schema["required"].as_array_mut() {
        required.insert(0, json!("plan"));
    }
    schema
}

/// The arguments of a tool that names a plan, and with `lane` one lane of
/// it that may be left out.
fn named_schema(lane: bool) -> Value {
    let mut schema = json!({
        "type": "object",
        "additionalProperties": false,
        "required": ["plan"],
        "properties": {"plan": {"type": "string", "minLength": 1, "description": "The ID of the plan."}},
    });
    if lane {
        schema["properties"]["lane"] = json!({"type": "string", "description": "The lane_id of one lane. Left out: the whole plan."});
    }
    schema
}

/// The schema of the arguments of one of the five tools.
fn schema_of(tool: ChiefTool) -> Value {
    match tool {
        ChiefTool::ProposePlan => {
            let mut schema = plan_schema();
            schema["properties"]["requests"] = json!({"type":"array","description":"Group task and question numbers by intended outcome. Use exact owner prompt IDs from overview with owner_messages true. Items and messages can support several requests.",
            "items":{"type":"object","additionalProperties":false,"required":["title","prompts","items"],"properties":{
                "title":{"type":"string","minLength":1},
                "prompts":{"type":"array","minItems":1,"items":{"type":"string","minLength":1}},
                "items":{"type":"array","minItems":1,"items":{"type":"integer","minimum":1}}
            }}});
            schema
        }
        ChiefTool::ChangePlan => change_schema(),
        ChiefTool::StopPlan => named_schema(true),
        _ => named_schema(false),
    }
}

/// The five tools of 8.1, in its order, each made with `chief::hub_tool`:
/// `propose_plan` (`title`, `items`, `lanes`: as the messages of 2.2, in
/// JSON, with no state and no ID of a workspace or chat; its schema is
/// strict), `change_plan` (`plan`, `title`, `items`, `lanes`), `read_plan`
/// (`plan`), `start_plan` (`plan`), `stop_plan` (`plan`, and `lane`,
/// optional). Only `read_plan` has the read-only hint.
pub(crate) fn tools() -> Vec<HubTool> {
    let described = [
        (
            ChiefTool::ProposePlan,
            "Proposes a plan for a request with more than one step: every thing the owner said as an item, and the tasks in lanes. The engine checks it, fixes what plain code can fix, keeps it and shows it to the owner. Nothing runs before his yes. The answer has the ID of the plan, what it costs and what the check changed.",
        ),
        (
            ChiefTool::ChangePlan,
            "Puts a new version in the place of a plan: send its title, every item and every lane again. Call read_plan first, and give each lane and each task that you keep its lane_id and its task_id, so that what the owner changed by hand stays. On a plan that runs, only a lane that waits can change, be added or be left out: every other lane comes back as read_plan prints it. The owner's yes was for the version before: no lane starts until he says yes to this one.",
        ),
        (
            ChiefTool::ReadPlan,
            "The plan as it is now: each item, each lane with its tasks, its steps, its state and what it waits for, with the IDs of the lanes and the tasks.",
        ),
        (
            ChiefTool::StartPlan,
            "Starts a legacy plan once the owner said yes to this version in this chat. Plans requiring worker reports must be started by the owner in the app. The engine then runs it with no help: you are woken when a lane fails, when a review says stop and when the plan ends. Also for a plan that runs, after you changed it: the owner's yes to the change.",
        ),
        (
            ChiefTool::StopPlan,
            "Stops one lane of a plan, or the whole plan when no lane is named. A turn that runs there is interrupted, and the workspaces stay.",
        ),
    ];
    described
        .into_iter()
        .map(|(tool, description)| hub_tool(tool, description, schema_of(tool), tool == ChiefTool::ReadPlan))
        .collect()
}

// ------------------------------------------------------- the reading code

/// "a", "a or b", "a, b or c", with `joint` for "or".
fn listed(words: &[String], joint: &str) -> String {
    match words {
        [] => String::new(),
        [one] => one.clone(),
        [first @ .., last] => format!("{} {joint} {last}", first.join(", ")),
    }
}

/// "a", "a or b", "a, b or c".
fn or_list(words: &[String]) -> String {
    listed(words, "or")
}

/// What a schema asks for, in words: its `enum` when it has one, else its
/// `type`.
fn expected(schema: &Value) -> String {
    if let Some(allowed) = schema["enum"].as_array() {
        let words: Vec<String> = allowed
            .iter()
            .map(|word| word.as_str().map_or_else(|| word.to_string(), str::to_string))
            .collect();
        return or_list(&words);
    }
    match schema["type"].as_str() {
        Some("object") => "an object",
        Some("array") => "a list",
        Some("string") => "a text",
        Some("boolean") => "true or false",
        Some("integer") => "a whole number",
        _ => "another value",
    }
    .to_string()
}

/// Reads `value` against `schema`, for the part of JSON Schema that the
/// schemas of this file use: `type`, `properties`, `required`,
/// `additionalProperties` false, `items`, `enum`, `minimum`, `minItems` and
/// `minLength`. Each thing that is not as the schema says adds one sentence
/// that names the path of its field: "lanes[1].tasks[0].size must be S, M
/// or L.".
fn conform(schema: &Value, value: &Value, path: &str, errors: &mut Vec<String>) {
    let right_type = match schema["type"].as_str() {
        Some("object") => value.is_object(),
        Some("array") => value.is_array(),
        Some("string") => value.is_string(),
        Some("boolean") => value.is_boolean(),
        // Every number of a plan is a `uint32` of 2.2.
        Some("integer") => value.as_u64().is_some_and(|number| u32::try_from(number).is_ok()),
        _ => true,
    };
    let allowed = schema["enum"].as_array().is_none_or(|allowed| allowed.contains(value));
    if !right_type || !allowed {
        errors.push(format!("{path} must be {}.", expected(schema)));
        return;
    }
    if let Some(minimum) = schema["minimum"].as_u64()
        && value.as_u64().is_some_and(|number| number < minimum)
    {
        errors.push(format!("{path} must be {minimum} or more."));
    }
    let too_short = |least: &Value, length: usize| least.as_u64().is_some_and(|least| (length as u64) < least);
    if value
        .as_str()
        .is_some_and(|text| too_short(&schema["minLength"], text.trim().len()))
    {
        errors.push(format!("{path} must not be empty."));
    }
    if let Some(entries) = value.as_array() {
        if too_short(&schema["minItems"], entries.len()) {
            errors.push(format!("{path} must not be empty."));
        }
        for (at, entry) in entries.iter().enumerate() {
            conform(&schema["items"], entry, &format!("{path}[{at}]"), errors);
        }
    }
    let Some(fields) = value.as_object() else { return };
    let below = |name: &str| match path.is_empty() {
        true => name.to_string(),
        false => format!("{path}.{name}"),
    };
    for name in schema["required"].as_array().into_iter().flatten().filter_map(Value::as_str) {
        if !fields.contains_key(name) {
            errors.push(format!("{} is needed: {}.", below(name), expected(&schema["properties"][name])));
        }
    }
    for (name, field) in fields {
        match schema["properties"].get(name) {
            Some(schema) => conform(schema, field, &below(name), errors),
            None => {
                let mut known: Vec<&str> = schema["properties"]
                    .as_object()
                    .into_iter()
                    .flatten()
                    .map(|(name, _)| name.as_str())
                    .collect();
                known.sort_unstable();
                errors.push(format!("{} is not a field here. The fields: {}.", below(name), known.join(", ")));
            }
        }
    }
}

/// The arguments of a call read against the schema of its tool. `Err`: the
/// text of the tool error, one sentence for each field that is wrong.
fn conforming(tool: ChiefTool, arguments: &Value) -> Result<(), String> {
    let mut errors = Vec::new();
    let mut schema = schema_of(tool);
    // A call using the original plan format keeps its original diagnostics.
    if arguments.get("requires_worker_reports").is_none()
        && arguments.get("requests").is_none()
        && let Some(fields) = schema["properties"].as_object_mut()
    {
        fields.remove("requires_worker_reports");
        fields.remove("requests");
    }
    conform(&schema, arguments, "", &mut errors);
    match errors.is_empty() {
        true => Ok(()),
        false => Err(errors.join("\n")),
    }
}

fn word(value: &Value, name: &str) -> String {
    value[name].as_str().unwrap_or_default().to_string()
}

fn number(value: &Value) -> u32 {
    value.as_u64().and_then(|number| u32::try_from(number).ok()).unwrap_or(0)
}

fn entries<'a>(value: &'a Value, name: &str) -> &'a [Value] {
    value[name].as_array().map_or(&[], Vec::as_slice)
}

fn item_kind(name: &str) -> pb::PlanItemKind {
    let found = ITEM_KINDS.iter().find(|(known, _)| *known == name);
    found.map_or(pb::PlanItemKind::Unspecified, |(_, kind)| *kind)
}

fn item_word(kind: pb::PlanItemKind) -> &'static str {
    ITEM_KINDS
        .iter()
        .find(|(_, known)| *known == kind)
        .map_or("unknown", |(name, _)| name)
}

fn step_kind(name: &str) -> pb::PlanStepKind {
    let found = STEP_KINDS.iter().find(|(known, _)| *known == name);
    found.map_or(pb::PlanStepKind::Unspecified, |(_, kind)| *kind)
}

fn step_word(kind: pb::PlanStepKind) -> &'static str {
    STEP_KINDS
        .iter()
        .find(|(_, known)| *known == kind)
        .map_or("unknown", |(name, _)| name)
}

/// The plan that the arguments of `propose_plan` or `change_plan` hold,
/// once `conform` found them as their schema says: the title, the items
/// and the lanes, each lane with the key that Chief gave it.
fn proposed(arguments: &Value) -> pb::Plan {
    let item = |item: &Value| pb::PlanItem {
        number: number(&item["number"]),
        said: word(item, "said"),
        kind: item_kind(&word(item, "kind")) as i32,
        note: word(item, "note"),
        ..Default::default()
    };
    let task = |task: &Value| pb::PlanTask {
        task_id: word(task, "task_id"),
        items: entries(task, "items").iter().map(number).collect(),
        title: word(task, "title"),
        kind: word(task, "kind"),
        size: word(task, "size"),
        high_risk: task["high_risk"].as_bool().unwrap_or(false),
        prompt: word(task, "prompt"),
        files: entries(task, "files")
            .iter()
            .filter_map(Value::as_str)
            .map(str::to_string)
            .collect(),
        waits_for_item: number(&task["waits_for_item"]),
        ..Default::default()
    };
    let step = |step: &Value| pb::PlanStep {
        kind: step_kind(&word(step, "kind")) as i32,
        agent: word(step, "agent"),
        ..Default::default()
    };
    let lane = |lane: &Value| pb::PlanLane {
        lane_id: word(lane, "lane_id"),
        title: word(lane, "title"),
        project_id: word(lane, "project_id"),
        queue: lane["queue"].as_bool().unwrap_or(false),
        tasks: entries(lane, "tasks").iter().map(task).collect(),
        steps: entries(lane, "steps").iter().map(step).collect(),
        after_lane_id: word(lane, "after_lane_id"),
        why: word(lane, "why"),
        agent: word(lane, "agent"),
        model: word(lane, "model"),
        effort: word(lane, "effort"),
        ..Default::default()
    };
    pb::Plan {
        requires_worker_reports: arguments["requires_worker_reports"].as_bool().unwrap_or(false),
        title: word(arguments, "title"),
        items: entries(arguments, "items").iter().map(item).collect(),
        lanes: entries(arguments, "lanes").iter().map(lane).collect(),
        ..Default::default()
    }
}

// -------------------------------------------------------------- the check

fn request_seeds(plan: &pb::Plan, arguments: &Value) -> Result<Vec<pb::ChiefRequest>, String> {
    let mut seeds = Vec::new();
    for request in entries(arguments, "requests") {
        let mut links: Vec<_> = entries(request, "prompts")
            .iter()
            .filter_map(Value::as_str)
            .map(|id| pb::ChiefWorkLink {
                kind: pb::ChiefLinkKind::Message as i32,
                chat_id: plan.thread_id.clone(),
                prompt_id: id.to_owned(),
                ..Default::default()
            })
            .collect();
        for n in entries(request, "items").iter().map(number) {
            let mut found = false;
            for lane in &plan.lanes {
                for task in lane.tasks.iter().filter(|t| t.items.contains(&n)) {
                    found = true;
                    links.push(pb::ChiefWorkLink {
                        kind: pb::ChiefLinkKind::Task as i32,
                        plan_id: plan.plan_id.clone(),
                        lane_id: lane.lane_id.clone(),
                        task_id: task.task_id.clone(),
                        ..Default::default()
                    });
                }
            }
            if plan
                .items
                .iter()
                .any(|i| i.number == n && i.kind() == pb::PlanItemKind::QuestionForOwner)
            {
                found = true;
                links.push(pb::ChiefWorkLink {
                    kind: pb::ChiefLinkKind::Question as i32,
                    plan_id: plan.plan_id.clone(),
                    number: n,
                    ..Default::default()
                });
            }
            if !found {
                return Err(format!("Request item {n} must identify a task or an owner question."));
            }
        }
        seeds.push(pb::ChiefRequest {
            title: super::history::label(word(request, "title").trim()),
            links,
            ..Default::default()
        });
    }
    Ok(seeds)
}

fn plan_word(state: pb::PlanState) -> &'static str {
    match state {
        pb::PlanState::Proposed => "proposed",
        pb::PlanState::Running => "running",
        pb::PlanState::Done => "done",
        pb::PlanState::Stopped => "stopped",
        pb::PlanState::Unspecified => "unknown",
    }
}

fn lane_word(state: pb::PlanLaneState) -> &'static str {
    match state {
        pb::PlanLaneState::Waiting => "waiting",
        pb::PlanLaneState::Starting => "starting",
        pb::PlanLaneState::Running => "running",
        pb::PlanLaneState::Review => "review",
        pb::PlanLaneState::NeedsYou => "needs_you",
        pb::PlanLaneState::InReview => "in_review",
        pb::PlanLaneState::Merged => "merged",
        pb::PlanLaneState::Failed => "failed",
        pb::PlanLaneState::Stopped => "stopped",
        pb::PlanLaneState::Dropped => "dropped",
        pb::PlanLaneState::Unspecified => "unknown",
    }
}

fn task_word(state: pb::PlanTaskState) -> &'static str {
    match state {
        pb::PlanTaskState::Waiting => "waiting",
        pb::PlanTaskState::Running => "running",
        pb::PlanTaskState::Done => "done",
        pb::PlanTaskState::Failed => "failed",
        pb::PlanTaskState::Dropped => "dropped",
        pb::PlanTaskState::Unspecified => "unknown",
    }
}

fn step_state_word(state: pb::PlanStepState) -> &'static str {
    match state {
        pb::PlanStepState::Waiting => "waiting",
        pb::PlanStepState::Running => "running",
        pb::PlanStepState::Done => "done",
        pb::PlanStepState::Failed => "failed",
        pb::PlanStepState::Off => "off",
        pb::PlanStepState::Unspecified => "unknown",
    }
}

/// A step in the words of a sentence.
fn step_name(kind: pb::PlanStepKind) -> &'static str {
    match kind {
        pb::PlanStepKind::Review => "the review",
        pb::PlanStepKind::OwnerTest => "the owner's test",
        pb::PlanStepKind::Unspecified => "a step",
    }
}

/// 8.1: the owner's yes is for one version of a plan. A plan is approved
/// while `started_ms` is not older than `changed_ms`: its start, or his yes
/// to its last change, came after that change. A plan that never started is
/// not approved.
pub(crate) fn approved(plan: &pb::Plan) -> bool {
    plan.started_ms >= plan.changed_ms
}

/// Why a plan cannot get the owner's yes now, in the words of an error.
/// `None`: it can, as a `PROPOSED` plan, or as a `RUNNING` one whose last
/// change he did not approve.
fn no_yes(plan: &pb::Plan) -> Option<String> {
    match plan.state() {
        pb::PlanState::Proposed => None,
        pb::PlanState::Running if !approved(plan) => None,
        pb::PlanState::Running => Some("this plan runs, and the owner said yes to this version".to_string()),
        state => Some(format!("this plan is {} and cannot start", plan_word(state))),
    }
}

/// The rule of the tool `start_plan` (8.1) for one stored prompt of the
/// thread: it is the owner's yes to a version changed at `changed_ms` when
/// he wrote it in an app (an empty author; `chief`, `bastion`, `cli` and
/// `agent` are never his word), after the change, and Chief got it: a
/// prompt that waits in the queue, or was cancelled there, is no yes.
fn owners_yes(row: &bastion_store::ChatPromptRow, changed_ms: u64) -> bool {
    row.author.is_empty() && row.state == pb::PromptState::Delivered && row.accepted_ms > changed_ms
}

/// The owner's yes (8.1, 8.2) on a plan that `no_yes` lets through: it is
/// `RUNNING`, and approved from `now_ms`. `started_ms` is never older than
/// `changed_ms`, whatever the clock says.
fn say_yes(plan: &mut pb::Plan, now_ms: u64) {
    plan.state = pb::PlanState::Running as i32;
    plan.started_ms = now_ms.max(plan.changed_ms);
}

/// True for a plan that can still change: `PROPOSED` or `RUNNING`.
fn open(plan: &pb::Plan) -> bool {
    matches!(plan.state(), pb::PlanState::Proposed | pb::PlanState::Running)
}

/// True for a lane that goes no further (8.5): merged, failed, stopped or
/// dropped.
fn ended(lane: &pb::PlanLane) -> bool {
    use pb::PlanLaneState::{Dropped, Failed, Merged, Stopped};
    matches!(lane.state(), Merged | Failed | Stopped | Dropped)
}

fn dropped(task: &pb::PlanTask) -> bool {
    task.state() == pb::PlanTaskState::Dropped
}

/// The lane that the lane `at` is after. `None`: no lane.
fn above(plan: &pb::Plan, at: usize) -> Option<usize> {
    let after = &plan.lanes[at].after_lane_id;
    match after.is_empty() {
        true => None,
        false => plan.lanes.iter().position(|lane| lane.lane_id == *after),
    }
}

/// True when the lane `lane` is the lane `other`, or is after it through
/// any number of lanes.
fn is_after(plan: &pb::Plan, lane: usize, other: usize) -> bool {
    let mut at = lane;
    // A walk longer than the plan would be a circle, which `links` refuses.
    for _ in 0..plan.lanes.len() {
        if at == other {
            return true;
        }
        match above(plan, at) {
            Some(up) => at = up,
            None => return false,
        }
    }
    false
}

/// The check of 8.3, in its order. A pure function: it reads no store and
/// no clock, and makes no ID. `plan` is what Chief proposed, with its
/// title, its items and its lanes, each lane with the key that Chief gave
/// it in `lane_id`. `before` is the stored plan when this is a change of it
/// (8.1 `change_plan`), `None` for a new plan. `ids` gives the IDs of rule
/// 7 in this order: the plan, then each new lane and after it its new
/// tasks. `now_ms` is `changed_ms`, and `created_ms` of a new plan.
///
/// A plan that comes out is not approved (`approved`): `started_ms` stays
/// as `before` has it, 0 for a new plan, and `changed_ms` is after it. So a
/// change by Chief takes the owner's yes away, on a plan that runs too.
///
/// A new plan is `PROPOSED`, with `thread_id` as it came. A change keeps
/// `plan_id`, `thread_id`, the state and the times of `before`, the ID of
/// each lane and each task that came with the ID it has there, a step that
/// the owner switched off, a task that he dropped (its item may go into a
/// new task, and need not), his answer to a question
/// that did not change, the saved idea of an item, and `STOPPED` on a lane
/// that was stopped before the start. When `before` is `RUNNING`, each of
/// its lanes that is no longer `WAITING` must come as it is, and stays as it
/// is stored.
///
/// `Err`: the plan is refused, `INVALID_ARGUMENT` with the sentence that
/// says why ("item 4 is in no task."). A `before` that is `DONE` or
/// `STOPPED` is `FAILED_PRECONDITION`.
pub(crate) fn check(
    plan: pb::Plan,
    before: Option<&pb::Plan>,
    host: &Host,
    ids: &mut dyn Iterator<Item = String>,
    now_ms: u64,
) -> Result<Checked, EngineError> {
    let mut plan = plan;
    let mut changes = Vec::new();
    if let Some(before) = before {
        plan.requires_worker_reports = before.requires_worker_reports;
    }
    let held = hold(&mut plan, before)?;
    keep_tasks(&mut plan, before, &held);
    limits(&plan)?;
    items_rule(&plan)?;
    host_rule(&plan, host, &held)?;
    links(&mut plan, before, &held, ids)?;
    let mut not_kept = settle(&mut plan, before, &held, now_ms);
    clashes(&mut plan, &held, &mut changes);
    steps(&mut plan, before, &held, &mut changes);
    owner_tests_fit(&plan)?;
    not_kept.extend(by_hand_not_kept(&plan, before));
    changes.append(&mut not_kept);
    plan.cost = cost(&plan);
    fits(&plan)?;
    Ok(Checked { plan, changes })
}

/// 8.1 `change_plan` on a plan that runs: each stored lane that is no
/// longer `WAITING` must come back as it is, and takes the place of what
/// came, whole. The answer says for each lane of `plan` whether it is such
/// a lane: nothing of the check changes one.
fn hold(plan: &mut pb::Plan, before: Option<&pb::Plan>) -> Result<Vec<bool>, EngineError> {
    let mut held = vec![false; plan.lanes.len()];
    if let Some(ended) = before.filter(|before| !open(before)) {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            format!("this plan is {}: it cannot change", plan_word(ended.state())),
        ));
    }
    let Some(before) = before.filter(|before| before.state() == pb::PlanState::Running) else {
        return Ok(held);
    };
    for stored in before.lanes.iter().filter(|lane| lane.state() != pb::PlanLaneState::Waiting) {
        let rule = format!(
            "\"{}\" is {} and must come back as it is. Only a lane that waits can change or be left out. {} prints the plan.",
            stored.title,
            lane_word(stored.state()),
            ChiefTool::ReadPlan.name()
        );
        let Some(at) = plan.lanes.iter().position(|lane| lane.lane_id == stored.lane_id) else {
            return Err(EngineError::invalid(format!("No lane has the lane_id {}: {rule}", stored.lane_id)));
        };
        if let Some(field) = differs(&plan.lanes[at], stored) {
            return Err(EngineError::invalid(format!(
                "lanes[{at}].{field} is not as the plan has it: {rule}"
            )));
        }
        plan.lanes[at] = stored.clone();
        held[at] = true;
        // The words that a started lane sends on (8.5 rule 3: the owner's
        // words of its items, a question and its answer; the review and the
        // PR quote them too) are those of the version that the owner said
        // yes to.
        let numbers = stored
            .tasks
            .iter()
            .filter(|task| !dropped(task))
            .flat_map(|task| task.items.iter().copied().chain([task.waits_for_item]));
        for number in numbers.filter(|number| *number != 0) {
            if item_words(plan, number) != item_words(before, number) {
                return Err(EngineError::invalid(format!(
                    "Item {number} is not as the plan has it: {rule} Its kind, said and note are part of it."
                )));
            }
        }
    }
    Ok(held)
}

/// What Chief writes of the item `number` of `plan`. `None`: no such item.
fn item_words(plan: &pb::Plan, number: u32) -> Option<(i32, &str, &str)> {
    let item = plan.items.iter().find(|item| item.number == number)?;
    Some((item.kind, item.said.as_str(), item.note.as_str()))
}

/// What each task of a lane that did not start is, before the rules look
/// at it. It keeps the `task_id` with which it came when the stored lane
/// has that task (the first that names it), and with it `DROPPED` when the
/// owner dropped it. Every other task has no ID yet, and each one that is
/// not dropped is `WAITING`.
fn keep_tasks(plan: &mut pb::Plan, before: Option<&pb::Plan>, held: &[bool]) {
    let mut kept = HashSet::new();
    for (_, lane) in plan.lanes.iter_mut().enumerate().filter(|(at, _)| !held[*at]) {
        let stored = before.and_then(|before| before.lanes.iter().find(|stored| stored.lane_id == lane.lane_id));
        for task in &mut lane.tasks {
            let old = stored
                .and_then(|stored| stored.tasks.iter().find(|old| old.task_id == task.task_id))
                .filter(|old| kept.insert(old.task_id.clone()));
            task.state = match old.is_some_and(dropped) {
                true => pb::PlanTaskState::Dropped as i32,
                false => pb::PlanTaskState::Waiting as i32,
            };
            if old.is_none() {
                task.task_id.clear();
            }
            task.problem.clear();
        }
    }
}

/// The first field that Chief writes in which `came` is not `stored`. A
/// task may come with no `task_id`.
fn differs(came: &pb::PlanLane, stored: &pb::PlanLane) -> Option<String> {
    let first = |fields: &[(&str, bool)]| fields.iter().find(|(_, same)| !same).map(|(field, _)| field.to_string());
    let lane = [
        ("title", came.title == stored.title),
        ("project_id", came.project_id == stored.project_id),
        ("queue", came.queue == stored.queue),
        ("after_lane_id", came.after_lane_id == stored.after_lane_id),
        ("why", came.why == stored.why),
        ("agent", came.agent == stored.agent),
        ("model", came.model == stored.model),
        ("effort", came.effort == stored.effort),
        ("tasks", came.tasks.len() == stored.tasks.len()),
        ("steps", came.steps.len() == stored.steps.len()),
    ];
    if let Some(field) = first(&lane) {
        return Some(field);
    }
    for (at, (came, stored)) in came.tasks.iter().zip(&stored.tasks).enumerate() {
        let task = [
            ("task_id", came.task_id.is_empty() || came.task_id == stored.task_id),
            ("items", came.items == stored.items),
            ("title", came.title == stored.title),
            ("kind", came.kind == stored.kind),
            ("size", came.size == stored.size),
            ("high_risk", came.high_risk == stored.high_risk),
            ("prompt", came.prompt == stored.prompt),
            ("files", came.files == stored.files),
            ("waits_for_item", came.waits_for_item == stored.waits_for_item),
        ];
        if let Some(field) = first(&task) {
            return Some(format!("tasks[{at}].{field}"));
        }
    }
    for (at, (came, stored)) in came.steps.iter().zip(&stored.steps).enumerate() {
        if let Some(field) = first(&[("kind", came.kind == stored.kind), ("agent", came.agent == stored.agent)]) {
            return Some(format!("steps[{at}].{field}"));
        }
    }
    None
}

/// The limit of `PLAN_BYTES_MAX` of rule 1: of the plan as it came, and of
/// the plan as it is kept.
pub(super) fn fits(plan: &pb::Plan) -> Result<(), EngineError> {
    match plan.encoded_len() {
        bytes if bytes > PLAN_BYTES_MAX => Err(EngineError::invalid(format!(
            "A plan is at most {PLAN_BYTES_MAX} bytes: this one has {bytes}."
        ))),
        _ => Ok(()),
    }
}

/// The runner persists a report before it observes the terminal event.
/// Budget both states, including all three copies of a failure reason.
fn report_room(plan: &pb::Plan) -> Result<(), EngineError> {
    if !plan.requires_worker_reports {
        return Ok(());
    }
    let mut reserved = plan.clone();
    let id = new_id();
    reserved.work_revision = id.as_bytes().to_vec();
    reserved.started_ms = u64::MAX;
    reserved.ended_ms = u64::MAX;
    for (lane, budget) in plan.lanes.iter().zip(&mut reserved.lanes) {
        let mut last = None;
        for (task, slot) in lane.tasks.iter().zip(&mut budget.tasks) {
            if !matches!(task.state(), pb::PlanTaskState::Waiting | pb::PlanTaskState::Running)
                || task.attempt.as_ref().is_some_and(|a| a.ended_ms != 0)
            {
                continue;
            }
            if super::run_step::task_text(plan, lane, task).len() > CHIEF_TEXT_MAX_BYTES {
                return Err(EngineError::invalid(
                    "Shorten the task or answer to leave room for the assignment and reporting instructions.",
                ));
            }
            let attempt = slot.attempt.get_or_insert_with(|| pb::WorkerAttempt {
                prompt_id: id.clone(),
                ..Default::default()
            });
            if attempt.agent.is_empty() {
                attempt.agent = super::run_step::lane_agent(lane).to_owned();
                attempt.model.clone_from(&lane.model);
                attempt.effort.clone_from(&lane.effort);
                attempt.route_reason.clone_from(&lane.route_reason);
            }
            attempt.turn_id.clone_from(&id);
            attempt.original_prompt_id.clone_from(&id);
            attempt.report_only = true;
            attempt.workspace_created_ms = u64::MAX;
            attempt.started_ms = u64::MAX;
            attempt.ended_ms = u64::MAX;
            attempt.outcome = pb::WorkerOutcome::Completed as i32;
            attempt.report.get_or_insert_with(|| pb::WorkerReport {
                summary: " ".repeat(CHIEF_WAKE_ANSWER_BYTES),
                ..Default::default()
            });
            last = Some(slot);
        }
        // Tasks in a lane are serial. Only one can fail, after all preceding reports.
        if let Some(task) = last {
            budget.chat_id.clone_from(&id);
            budget.workspace_id.clone_from(&id);
            budget.problem = " ".repeat(CHIEF_WAKE_ANSWER_BYTES);
            task.problem.clone_from(&budget.problem);
            if let Some(attempt) = &mut task.attempt {
                attempt.diagnostic.clone_from(&budget.problem);
            }
        }
    }
    if reserved.encoded_len() > PLAN_BYTES_MAX {
        return Err(EngineError::invalid(
            "Leave room for worker reports by splitting this plan into smaller proposals.",
        ));
    }
    Ok(())
}

fn limits(plan: &pb::Plan) -> Result<(), EngineError> {
    if plan.lanes.len() > PLAN_LANES_MAX {
        return Err(EngineError::invalid(format!(
            "A plan has at most {PLAN_LANES_MAX} lanes: this one has {}.",
            plan.lanes.len()
        )));
    }
    let tasks: usize = plan.lanes.iter().map(|lane| lane.tasks.len()).sum();
    if tasks > PLAN_TASKS_MAX {
        return Err(EngineError::invalid(format!(
            "A plan has at most {PLAN_TASKS_MAX} tasks: this one has {tasks}."
        )));
    }
    for (at, lane) in plan.lanes.iter().enumerate() {
        if lane.queue && lane.tasks.len() > PLAN_QUEUE_TASKS_MAX {
            return Err(EngineError::invalid(format!(
                "lanes[{at}].tasks: a queue has at most {PLAN_QUEUE_TASKS_MAX} tasks, and this one has {}.",
                lane.tasks.len()
            )));
        }
    }
    fits(plan)
}

/// Rule 2 of 8.3. A task item is in exactly one task that was not dropped,
/// or only in tasks that the owner dropped.
fn items_rule(plan: &pb::Plan) -> Result<(), EngineError> {
    for (at, item) in plan.items.iter().enumerate() {
        if item.number == 0 {
            return Err(EngineError::invalid(format!("items[{at}].number must be 1 or more.")));
        }
        if let Some(first) = plan.items[..at].iter().position(|other| other.number == item.number) {
            return Err(EngineError::invalid(format!(
                "items[{at}].number is {}, as items[{first}]: each item has its own number.",
                item.number
            )));
        }
        if item.said.trim().is_empty() {
            return Err(EngineError::invalid(format!("items[{at}].said is needed: the owner's own words.")));
        }
        let note = match item.kind() {
            pb::PlanItemKind::Task | pb::PlanItemKind::Idea => None,
            pb::PlanItemKind::QuestionForOwner => Some("the question for the owner"),
            pb::PlanItemKind::QuestionToChief => Some("your answer"),
            pb::PlanItemKind::NotPlaced => Some("why it is not placed"),
            pb::PlanItemKind::Unspecified => {
                let kinds: Vec<String> = ITEM_KINDS.iter().map(|(name, _)| name.to_string()).collect();
                return Err(EngineError::invalid(format!("items[{at}].kind must be {}.", or_list(&kinds))));
            }
        };
        if let Some(what) = note.filter(|_| item.note.trim().is_empty()) {
            return Err(EngineError::invalid(format!("items[{at}].note is needed: {what}.")));
        }
    }
    // Where each item is: the tasks that name it and were not dropped. A
    // task that the owner dropped holds its item no more, so the item can
    // go into a new task (as a version that he approves, 8.1) and need not.
    let mut places: HashMap<u32, Vec<String>> = HashMap::new();
    let mut was_dropped = HashSet::new();
    for (lane_at, lane) in plan.lanes.iter().enumerate() {
        if lane.tasks.is_empty() {
            return Err(EngineError::invalid(format!(
                "lanes[{lane_at}].tasks must not be empty: a lane has at least one task."
            )));
        }
        for (task_at, task) in lane.tasks.iter().enumerate() {
            let at = format!("lanes[{lane_at}].tasks[{task_at}]");
            if task.items.is_empty() {
                return Err(EngineError::invalid(format!(
                    "{at}.items must not be empty: a task comes from what the owner said."
                )));
            }
            for number in &task.items {
                let what = match plan.items.iter().find(|item| item.number == *number).map(pb::PlanItem::kind) {
                    Some(pb::PlanItemKind::Task) => {
                        if dropped(task) {
                            was_dropped.insert(*number);
                        } else {
                            places.entry(*number).or_default().push(at.clone());
                        }
                        continue;
                    }
                    None => "the plan has no such item",
                    Some(pb::PlanItemKind::Idea) => "it is an idea, and only a task item is in a task",
                    Some(pb::PlanItemKind::QuestionForOwner) => "it is a question for the owner, and only a task item is in a task",
                    Some(pb::PlanItemKind::QuestionToChief) => "it is a question to you, and only a task item is in a task",
                    Some(pb::PlanItemKind::NotPlaced | pb::PlanItemKind::Unspecified) => {
                        "it is not placed, and only a task item is in a task"
                    }
                };
                return Err(EngineError::invalid(format!("{at}.items names item {number}: {what}.")));
            }
        }
    }
    for item in plan.items.iter().filter(|item| item.kind() == pb::PlanItemKind::Task) {
        match places.get(&item.number).map_or(&[][..], Vec::as_slice) {
            [] if was_dropped.contains(&item.number) => {}
            [] => return Err(EngineError::invalid(format!("item {} is in no task.", item.number))),
            [_] => {}
            [first, second] => {
                return Err(EngineError::invalid(format!(
                    "item {} is in two tasks: {first} and {second}. A task item is in exactly one.",
                    item.number
                )));
            }
            many => {
                return Err(EngineError::invalid(format!(
                    "item {} is in {} tasks: {}. A task item is in exactly one.",
                    item.number,
                    many.len(),
                    many.join(", ")
                )));
            }
        }
    }
    Ok(())
}

/// Rule 3 of 8.3, for every lane that did not start.
fn host_rule(plan: &pb::Plan, host: &Host, held: &[bool]) -> Result<(), EngineError> {
    let agent_rule = |agent: &str, at: String| match agent.is_empty() || host.agents.iter().any(|known| known == agent) {
        true => Ok(()),
        false => Err(EngineError::invalid(format!(
            "{at}: no agent {agent}. The agents: {}.",
            host.agents.join(", ")
        ))),
    };
    for (at, lane) in plan.lanes.iter().enumerate().filter(|(at, _)| !held[*at]) {
        if lane.title.trim().is_empty() {
            return Err(EngineError::invalid(format!("lanes[{at}].title is needed: a text.")));
        }
        match host.projects.iter().find(|project| project.project_id == lane.project_id) {
            None => {
                return Err(EngineError::invalid(format!(
                    "lanes[{at}].project_id: {}",
                    unknown_id("project", &lane.project_id)
                )));
            }
            Some(project) if project.chief => {
                return Err(EngineError::invalid(format!(
                    "lanes[{at}].project_id is your own project: a lane works in a project of the owner."
                )));
            }
            Some(project) if project.kind != pb::ProjectKind::Git => {
                return Err(EngineError::invalid(format!(
                    "lanes[{at}].project_id: {} is a plain folder. A lane needs a git project: it gets a workspace and a PR.",
                    project.name
                )));
            }
            Some(_) => {}
        }
        agent_rule(&lane.agent, format!("lanes[{at}].agent"))?;
        for (step_at, step) in lane.steps.iter().enumerate() {
            let at = format!("lanes[{at}].steps[{step_at}]");
            if lane.steps[..step_at].iter().any(|other| other.kind == step.kind) {
                return Err(EngineError::invalid(format!(
                    "{at}.kind: a lane has one step of each kind, and this is its second {}.",
                    step_word(step.kind())
                )));
            }
            match step.kind() {
                pb::PlanStepKind::Review => agent_rule(&step.agent, format!("{at}.agent"))?,
                pb::PlanStepKind::OwnerTest if step.agent.is_empty() => {}
                pb::PlanStepKind::OwnerTest => {
                    return Err(EngineError::invalid(format!("{at}.agent: only a review step has an agent.")));
                }
                pb::PlanStepKind::Unspecified => {
                    let kinds: Vec<String> = STEP_KINDS.iter().map(|(name, _)| name.to_string()).collect();
                    return Err(EngineError::invalid(format!("{at}.kind must be {}.", or_list(&kinds))));
                }
            }
        }
    }
    Ok(())
}

/// Rule 4 of 8.3, and the IDs of rule 7. A lane keeps the ID with which it
/// came when `before` has it, and a task the ID that `keep_tasks` left it;
/// every other one gets the next of `ids`, and each `after_lane_id` then
/// names the ID of its lane in the place of its key.
fn links(plan: &mut pb::Plan, before: Option<&pb::Plan>, held: &[bool], ids: &mut dyn Iterator<Item = String>) -> Result<(), EngineError> {
    let mut next = || ids.next().ok_or_else(|| EngineError::internal("a plan", "no ID is left for it"));
    let keys: Vec<String> = plan.lanes.iter().map(|lane| lane.lane_id.clone()).collect();
    for (at, key) in keys.iter().enumerate().filter(|(_, key)| !key.is_empty()) {
        if let Some(first) = keys[..at].iter().position(|other| other == key) {
            return Err(EngineError::invalid(format!(
                "lanes[{at}].lane_id is the lane_id of lanes[{first}] too: each lane has its own."
            )));
        }
    }
    plan.plan_id = match before {
        Some(before) => before.plan_id.clone(),
        None => next()?,
    };
    for lane in &mut plan.lanes {
        if !before.is_some_and(|before| before.lanes.iter().any(|stored| stored.lane_id == lane.lane_id)) {
            lane.lane_id = next()?;
        }
        // `keep_tasks` left its ID to each task that keeps one.
        for task in lane.tasks.iter_mut().filter(|task| task.task_id.is_empty()) {
            task.task_id = next()?;
        }
    }
    for at in (0..plan.lanes.len()).filter(|at| !held[*at]) {
        let after = plan.lanes[at].after_lane_id.clone();
        if after.is_empty() {
            continue;
        }
        let Some(target) = keys.iter().position(|key| *key == after) else {
            return Err(EngineError::invalid(format!(
                "lanes[{at}].after_lane_id names no lane of the plan: {after}. Give that lane this lane_id."
            )));
        };
        if target == at {
            return Err(EngineError::invalid(format!("lanes[{at}].after_lane_id names its own lane.")));
        }
        plan.lanes[at].after_lane_id = plan.lanes[target].lane_id.clone();
    }
    for start in 0..plan.lanes.len() {
        let mut circle = vec![start];
        while let Some(up) = above(plan, circle[circle.len() - 1]) {
            if up == start {
                let title = |at: usize| plan.lanes[at].title.as_str();
                let steps: Vec<String> = (0..circle.len())
                    .map(|at| format!("\"{}\" is after \"{}\"", title(circle[at]), title(circle[(at + 1) % circle.len()])))
                    .collect();
                return Err(EngineError::invalid(format!(
                    "The lanes wait for each other in a circle: {}. One of them must start first.",
                    steps.join(", ")
                )));
            }
            if circle.contains(&up) {
                break;
            }
            circle.push(up);
        }
    }
    // Check `waits_for_item` for every lane including held lanes: `change_plan`
    // can rewrite `plan.items` on a RUNNING plan, and dropping/re-typing a
    // referenced question would permanently wedge an active lane in NEEDS_YOU.
    for (lane_at, lane) in plan.lanes.iter().enumerate() {
        for (task_at, task) in lane.tasks.iter().enumerate().filter(|(_, task)| task.waits_for_item != 0) {
            let asked = plan.items.iter().find(|item| item.number == task.waits_for_item);
            if asked.is_none_or(|item| item.kind() != pb::PlanItemKind::QuestionForOwner) {
                return Err(EngineError::invalid(format!(
                    "lanes[{lane_at}].tasks[{task_at}].waits_for_item names item {}, which is no question for the owner.",
                    task.waits_for_item
                )));
            }
        }
    }
    Ok(())
}

/// The states of rule 7, and what a change keeps of the stored plan (see
/// `check`). The tasks got their states in `keep_tasks`, and the steps get
/// theirs in `steps`, once rule 6 added its own. The answer: a sentence for
/// each answer of the owner that is not kept.
fn settle(plan: &mut pb::Plan, before: Option<&pb::Plan>, held: &[bool], now_ms: u64) -> Vec<String> {
    let mut not_kept = Vec::new();
    plan.state = before.map_or(pb::PlanState::Proposed as i32, |before| before.state);
    plan.created_ms = before.map_or(now_ms, |before| before.created_ms);
    plan.started_ms = before.map_or(0, |before| before.started_ms);
    plan.ended_ms = before.map_or(0, |before| before.ended_ms);
    // 8.1: this version has no yes of the owner, even when it is made in
    // the millisecond of the start.
    plan.changed_ms = now_ms.max(plan.started_ms.saturating_add(1));
    if let Some(before) = before {
        plan.thread_id = before.thread_id.clone();
    }
    for item in &mut plan.items {
        item.answer.clear();
        item.idea_id.clear();
        let stored = before.and_then(|before| before.items.iter().find(|stored| stored.number == item.number));
        match (item.kind(), stored) {
            (pb::PlanItemKind::QuestionForOwner, Some(stored)) if stored.note == item.note => item.answer = stored.answer.clone(),
            (pb::PlanItemKind::Idea, Some(stored)) if stored.kind() == pb::PlanItemKind::Idea => item.idea_id = stored.idea_id.clone(),
            _ => {}
        }
    }
    for stored in before
        .into_iter()
        .flat_map(|before| &before.items)
        .filter(|stored| !stored.answer.is_empty())
    {
        if !plan
            .items
            .iter()
            .any(|item| item.number == stored.number && item.answer == stored.answer)
        {
            not_kept.push(format!(
                "The owner's answer to {} is not kept: its question changed or is gone.",
                stored.number
            ));
        }
    }
    for (_, lane) in plan.lanes.iter_mut().enumerate().filter(|(at, _)| !held[*at]) {
        let stored = before.and_then(|before| before.lanes.iter().find(|stored| stored.lane_id == lane.lane_id));
        // A lane that was stopped before the start comes back stopped: as a
        // new lane, with no `lane_id`, it would run.
        let was_stopped = stored.is_some_and(|stored| stored.state() == pb::PlanLaneState::Stopped);
        lane.state = match (lane.tasks.iter().all(dropped), was_stopped) {
            (true, _) => pb::PlanLaneState::Dropped as i32,
            (false, true) => pb::PlanLaneState::Stopped as i32,
            (false, false) => pb::PlanLaneState::Waiting as i32,
        };
        for runtime in [
            &mut lane.workspace_id,
            &mut lane.chat_id,
            &mut lane.pull_request_url,
            &mut lane.problem,
            &mut lane.waits,
        ] {
            runtime.clear();
        }
    }
    pass_dropped(plan);
    not_kept
}

/// A lane that is after a dropped lane would never start (8.5): it comes
/// after what the dropped lane was after. Only a lane that waits changes.
fn pass_dropped(plan: &mut pb::Plan) {
    for at in 0..plan.lanes.len() {
        if plan.lanes[at].state() != pb::PlanLaneState::Waiting {
            continue;
        }
        let mut passed = false;
        for _ in 0..plan.lanes.len() {
            match above(plan, at) {
                Some(up) if plan.lanes[up].state() == pb::PlanLaneState::Dropped => {
                    plan.lanes[at].after_lane_id = plan.lanes[up].after_lane_id.clone();
                    passed = true;
                }
                _ => break,
            }
        }
        if passed {
            plan.lanes[at].why = match above(plan, at) {
                Some(up) => format!(
                    "{} after {}: the lane between them was dropped",
                    plan.lanes[at].title, plan.lanes[up].title
                ),
                None => String::new(),
            };
        }
    }
}

/// A file of a task as a path from the root of its project.
fn path_of(file: &str) -> &str {
    let file = file.trim();
    file.strip_prefix("./").unwrap_or(file)
}

/// The files of the tasks of a lane that are not dropped.
fn files(lane: &pb::PlanLane) -> impl Iterator<Item = &str> {
    let live = lane.tasks.iter().filter(|task| !dropped(task));
    live.flat_map(|task| &task.files).map(|file| path_of(file))
}

/// Makes the lane `then` start after the lane `first` with the one link
/// that a lane has: the link goes on the highest lane above `then` that
/// `first` is not after, so every order that was there stays. The answer is
/// the lane that got the link. `None`, and nothing changes: that lane
/// started.
fn wait_for(plan: &mut pb::Plan, held: &[bool], then: usize, first: usize) -> Option<usize> {
    let mut top = then;
    for _ in 0..plan.lanes.len() {
        match above(plan, top) {
            Some(up) if !is_after(plan, first, up) => top = up,
            _ => break,
        }
    }
    if held[top] {
        return None;
    }
    plan.lanes[top].after_lane_id = plan.lanes[first].lane_id.clone();
    Some(top)
}

/// Rule 5 of 8.3. Of two lanes that clash, the later one waits for the
/// earlier one; when the later one started, the earlier one waits for it.
fn clashes(plan: &mut pb::Plan, held: &[bool], changes: &mut Vec<String>) {
    for later in 1..plan.lanes.len() {
        for earlier in 0..later {
            let (one, other) = (&plan.lanes[earlier], &plan.lanes[later]);
            if one.project_id != other.project_id || ended(one) || ended(other) {
                continue;
            }
            if is_after(plan, later, earlier) || is_after(plan, earlier, later) {
                continue;
            }
            let Some(file) = files(one).find(|file| !file.is_empty() && files(other).any(|theirs| theirs == *file)) else {
                continue;
            };
            let file = file.to_string();
            let waits = [(later, earlier), (earlier, later)]
                .into_iter()
                .find_map(|(then, first)| wait_for(plan, held, then, first).map(|top| (then, first, top)));
            let Some((then, first, top)) = waits else { continue };
            let title = |at: usize| plan.lanes[at].title.clone();
            let why = format!("{} after {}: both change {file}", title(then), title(first));
            changes.push(match top == then {
                true => format!("{why}."),
                false => format!(
                    "{why}. \"{}\", which \"{}\" is after, now waits for \"{}\".",
                    title(top),
                    title(then),
                    title(first)
                ),
            });
            plan.lanes[top].why = why;
        }
    }
}

/// Rule 6 of 8.3 for every lane that did not start, and the state of each
/// step (rule 7): `WAITING`, or `OFF` for a step that the owner switched
/// off in the stored lane. A step that the stored lane had is no change:
/// it gets no sentence when it is added again.
fn steps(plan: &mut pb::Plan, before: Option<&pb::Plan>, held: &[bool], changes: &mut Vec<String>) {
    for (_, lane) in plan.lanes.iter_mut().enumerate().filter(|(at, _)| !held[*at]) {
        let stored = before.and_then(|before| before.lanes.iter().find(|stored| stored.lane_id == lane.lane_id));
        let was = |kind: pb::PlanStepKind| stored.and_then(|stored| stored.steps.iter().find(|old| old.kind() == kind));
        let live = |task: &&pb::PlanTask| !ended(lane) && !dropped(task);
        let wanted = [
            (
                pb::PlanStepKind::Review,
                lane.tasks.iter().filter(live).any(|task| task.high_risk),
                "a review step: it has a task of high risk",
            ),
            (
                pb::PlanStepKind::OwnerTest,
                lane.tasks.iter().filter(live).any(|task| SEEN_KINDS.contains(&task.kind.as_str())),
                "a step where the owner tests: it has a task that he can see",
            ),
        ];
        let in_order = lane.steps.is_sorted_by_key(|step| step.kind);
        for (kind, wanted, what) in wanted {
            if wanted && !lane.steps.iter().any(|step| step.kind() == kind) {
                lane.steps.push(pb::PlanStep {
                    kind: kind as i32,
                    ..Default::default()
                });
                if was(kind).is_none() {
                    changes.push(format!("\"{}\" got {what}.", lane.title));
                }
            }
        }
        lane.steps.sort_by_key(|step| step.kind);
        if !in_order {
            changes.push(format!(
                "The steps of \"{}\" are in their order now: the review, then the owner's test.",
                lane.title
            ));
        }
        let states: Vec<pb::PlanStepState> = lane
            .steps
            .iter()
            .map(|step| match was(step.kind()).map(pb::PlanStep::state) {
                Some(pb::PlanStepState::Off) => pb::PlanStepState::Off,
                _ => pb::PlanStepState::Waiting,
            })
            .collect();
        for (step, state) in lane.steps.iter_mut().zip(states) {
            *step = pb::PlanStep {
                kind: step.kind,
                agent: std::mem::take(&mut step.agent),
                state: state as i32,
                ..Default::default()
            };
        }
    }
}

fn owner_test_fits(at: usize, lane: &pb::PlanLane) -> Result<(), EngineError> {
    let (title, body) = super::run_step::owner_test_fields(lane);
    for (field, bytes) in [("title", title.len()), ("body", body.len())] {
        if bytes > CHIEF_TEXT_MAX_BYTES {
            return Err(EngineError::invalid(format!(
                "lanes[{at}] generates an owner test {field} of {bytes} bytes. The limit is {CHIEF_TEXT_MAX_BYTES} bytes."
            )));
        }
    }
    Ok(())
}

/// Lanes that already started belong to the version the owner previously approved.
fn owner_tests_fit(plan: &pb::Plan) -> Result<(), EngineError> {
    for (at, lane) in plan.lanes.iter().enumerate() {
        if lane.state() == pb::PlanLaneState::Waiting
            && lane
                .steps
                .iter()
                .any(|step| step.kind() == pb::PlanStepKind::OwnerTest && step.state() != pb::PlanStepState::Off)
        {
            owner_test_fits(at, lane)?;
        }
    }
    Ok(())
}

/// A sentence for each lane of the stored plan where the owner switched a
/// step off or dropped a task, and this version does not keep it: the lane
/// did not come with its `lane_id`, or an item of the dropped task is in a
/// task again.
fn by_hand_not_kept(plan: &pb::Plan, before: Option<&pb::Plan>) -> Vec<String> {
    let mut sentences = Vec::new();
    // In a lane that the runner started the owner changed nothing by hand.
    let lanes = before.into_iter().flat_map(|before| &before.lanes);
    for stored in lanes.filter(|stored| matches!(stored.state(), pb::PlanLaneState::Waiting | pb::PlanLaneState::Dropped)) {
        let mut lost = Vec::new();
        if !plan.lanes.iter().any(|lane| lane.lane_id == stored.lane_id) {
            let off = stored.steps.iter().filter(|step| step.state() == pb::PlanStepState::Off);
            lost.extend(off.map(|step| format!("he switched off {}, and no lane came with its lane_id", step_name(step.kind()))));
        }
        for task in stored.tasks.iter().filter(|task| dropped(task)) {
            let live = plan.lanes.iter().flat_map(|lane| &lane.tasks).filter(|now| !dropped(now));
            let back: Vec<String> = task
                .items
                .iter()
                .filter(|number| live.clone().any(|now| now.items.contains(number)))
                .map(u32::to_string)
                .collect();
            if !back.is_empty() {
                lost.push(format!(
                    "he dropped the task \"{}\", and item {} is in a task again",
                    task.title,
                    listed(&back, "and")
                ));
            }
        }
        if !lost.is_empty() {
            sentences.push(format!(
                "What the owner did by hand in \"{}\" is not kept: {}.",
                stored.title,
                lost.join("; ")
            ));
        }
    }
    sentences
}

/// Rule 8 of 8.3: "<n> workspaces, <n> at once, <n> PRs. <n> tasks. <n>
/// wait for your answer.", each part left out when its count is 0. A
/// dropped lane and a dropped task do not count. "At once" is the most
/// lanes that can run side by side: those that no other lane is after, and
/// never more than `PLAN_LANES_AT_ONCE`.
fn cost(plan: &pb::Plan) -> String {
    let lanes: Vec<&pb::PlanLane> = plan
        .lanes
        .iter()
        .filter(|lane| lane.state() != pb::PlanLaneState::Dropped)
        .collect();
    let last = |lane: &&&pb::PlanLane| !lanes.iter().any(|other| other.after_lane_id == lane.lane_id);
    let at_once = lanes.iter().filter(last).count().min(PLAN_LANES_AT_ONCE);
    let tasks: Vec<&pb::PlanTask> = lanes.iter().flat_map(|lane| &lane.tasks).filter(|task| !dropped(task)).collect();
    let asked = |task: &&&pb::PlanTask| {
        task.waits_for_item != 0
            && plan
                .items
                .iter()
                .any(|item| item.number == task.waits_for_item && item.answer.is_empty())
    };
    let waiting = tasks.iter().filter(asked).count();
    let counted = |count: usize, one: &str, more: &str| match count {
        0 => None,
        1 => Some(format!("1 {one}")),
        _ => Some(format!("{count} {more}")),
    };
    let first: Vec<String> = [
        counted(lanes.len(), "workspace", "workspaces"),
        counted(at_once, "at once", "at once"),
        counted(lanes.len(), "PR", "PRs"),
    ]
    .into_iter()
    .flatten()
    .collect();
    let sentences = [
        Some(first.join(", ")).filter(|first| !first.is_empty()),
        counted(tasks.len(), "task", "tasks"),
        counted(waiting, "waits for your answer", "wait for your answer"),
    ];
    let sentences: Vec<String> = sentences.into_iter().flatten().map(|sentence| format!("{sentence}.")).collect();
    sentences.join(" ")
}

// ------------------------------------------------------ the plan as text

/// A text of the owner or of Chief as it stands in JSON, on one line: what
/// `change_plan` takes back as it is.
fn quoted(text: &str) -> String {
    Value::from(text).to_string()
}

/// `read_plan` of 8.1: the plan as text. Every field that `change_plan`
/// takes is under its own name, so that a lane can come back as it is.
fn plan_text(plan: &pb::Plan, host: &Host) -> String {
    let mut lines = vec![
        format!("Plan: {}", plan.title),
        format!("  plan: {} · state: {}", plan.plan_id, plan_word(plan.state())),
    ];
    if plan.state() == pb::PlanState::Running && !approved(plan) {
        lines.push("  The owner has not said yes to this version: the lanes that did not start wait for it.".to_string());
    }
    if !plan.cost.is_empty() {
        lines.push(format!("  cost: {}", plan.cost));
    }
    lines.push(String::new());
    lines.push("Items:".to_string());
    for item in &plan.items {
        lines.push(format!("  {} · {} · {}", item.number, item_word(item.kind()), quoted(&item.said)));
        if !item.note.is_empty() {
            lines.push(format!("      note: {}", quoted(&item.note)));
        }
        match item.kind() {
            pb::PlanItemKind::QuestionForOwner if item.answer.is_empty() => lines.push("      answer: none yet".to_string()),
            pb::PlanItemKind::QuestionForOwner => lines.push(format!("      answer: {}", quoted(&item.answer))),
            pb::PlanItemKind::Idea if !item.idea_id.is_empty() => lines.push(format!("      saved to Ideas: {}", item.idea_id)),
            _ => {}
        }
    }
    for lane in &plan.lanes {
        lines.push(String::new());
        lines.push(format!("Lane: {}", lane.title));
        lines.push(format!("  lane_id: {} · state: {}", lane.lane_id, lane_word(lane.state())));
        let project = host.projects.iter().find(|project| project.project_id == lane.project_id);
        lines.push(match project {
            Some(project) => format!("  project_id: {} ({})", lane.project_id, project.name),
            None => format!("  project_id: {}", lane.project_id),
        });
        if lane.queue {
            lines.push("  queue: true".to_string());
        }
        if !lane.after_lane_id.is_empty() {
            let after = plan.lanes.iter().find(|other| other.lane_id == lane.after_lane_id);
            lines.push(match after {
                Some(after) => format!("  after_lane_id: {} ({})", lane.after_lane_id, after.title),
                None => format!("  after_lane_id: {}", lane.after_lane_id),
            });
        }
        let fields = [
            ("why", &lane.why),
            ("agent", &lane.agent),
            ("model", &lane.model),
            ("effort", &lane.effort),
            ("waits", &lane.waits),
            ("problem", &lane.problem),
            ("workspace_id", &lane.workspace_id),
            ("chat_id", &lane.chat_id),
            ("pull_request_url", &lane.pull_request_url),
        ];
        for (name, value) in fields.into_iter().filter(|(_, value)| !value.is_empty()) {
            lines.push(format!("  {name}: {value}"));
        }
        lines.push("  tasks:".to_string());
        for task in &lane.tasks {
            lines.push(format!("  - title: {}", task.title));
            lines.push(format!("    task_id: {} · state: {}", task.task_id, task_word(task.state())));
            let items: Vec<String> = task.items.iter().map(u32::to_string).collect();
            lines.push(format!(
                "    items: {} · kind: {} · size: {} · high_risk: {}",
                items.join(", "),
                task.kind,
                task.size,
                task.high_risk
            ));
            if task.waits_for_item != 0 {
                lines.push(format!("    waits_for_item: {}", task.waits_for_item));
            }
            lines.push(match task.files.is_empty() {
                true => "    files: none".to_string(),
                false => format!("    files: {}", task.files.join(", ")),
            });
            if !task.problem.is_empty() {
                lines.push(format!("    problem: {}", task.problem));
            }
            lines.push(format!("    prompt: {}", quoted(&task.prompt)));
        }
        let steps: Vec<String> = lane
            .steps
            .iter()
            .map(|step| {
                let by = match step.agent.is_empty() {
                    true => String::new(),
                    false => format!(" by {}", step.agent),
                };
                let rounds = match step.rounds {
                    0 => String::new(),
                    rounds => format!(", round {rounds}"),
                };
                format!("{}{by} ({}{rounds})", step_word(step.kind()), step_state_word(step.state()))
            })
            .collect();
        lines.push(match steps.is_empty() {
            true => "  steps: none".to_string(),
            false => format!("  steps: {}", steps.join(", ")),
        });
        for step in lane.steps.iter().filter(|step| !step.note.is_empty()) {
            lines.push(format!("  note of {}: {}", step_word(step.kind()), step.note));
        }
    }
    lines.join("\n")
}

/// The answer of `propose_plan` and of `change_plan` (8.1): `head` with
/// the ID of the plan, its `cost` line, what the check changed, the
/// questions that the owner has not answered, and last `next`: what Chief
/// does now.
fn checked_text(head: &str, checked: &Checked, next: &str) -> String {
    let plan = &checked.plan;
    let mut lines = vec![format!("{head}: plan {}, \"{}\".", plan.plan_id, plan.title)];
    if !plan.cost.is_empty() {
        lines.push(format!("cost: {}", plan.cost));
    }
    lines.push(String::new());
    match checked.changes.is_empty() {
        true => lines.push("The check changed nothing.".to_string()),
        false => {
            lines.push("The check changed:".to_string());
            lines.extend(checked.changes.iter().map(|change| format!("- {change}")));
        }
    }
    lines.push(String::new());
    let asked = plan.items.iter().filter(|item| item.kind() == pb::PlanItemKind::QuestionForOwner);
    let open: Vec<String> = asked
        .filter(|item| item.answer.is_empty())
        .map(|item| item.number.to_string())
        .collect();
    if !open.is_empty() {
        lines.push(format!(
            "The owner has not answered {}: he answers on the plan, in the app.",
            listed(&open, "and")
        ));
    }
    lines.push(next.to_string());
    lines.join("\n")
}

/// The answer of `propose_plan`.
fn proposed_text(checked: &Checked) -> String {
    if checked.plan.requires_worker_reports {
        return checked_text(
            "Proposed",
            checked,
            "Each worker must report its outcome. Show the plan and wait for the owner to start it in the app.",
        );
    }
    let next = format!(
        "Nothing runs before the owner's yes. Tell him what the plan holds and wait: he starts it in the app, or he says yes here and you call {}. {} prints the plan with the IDs of its lanes and its tasks.",
        ChiefTool::StartPlan.name(),
        ChiefTool::ReadPlan.name()
    );
    checked_text("Proposed", checked, &next)
}

/// The answer of `change_plan`. On a plan that runs, the change took the
/// owner's yes away (8.1).
fn changed_text(checked: &Checked) -> String {
    let next = match checked.plan.state() {
        pb::PlanState::Running => "The lanes that did not start wait for the owner's yes to this version. Show him the change and wait.",
        _ => "The owner has not seen this version. Tell him what changed and wait for his yes.",
    };
    checked_text("Changed", checked, next)
}

/// A change by hand (8.2) on the plan, at `now_ms`: a task is dropped, a
/// step is switched or a question is answered, with the `cost` line and
/// `changed_ms` of after. It is the owner's own change (8.1): a plan that
/// was approved stays approved, and one that waits for his yes to a change
/// of Chief still waits. The answer is the change in words for the thread.
/// `None`: it was made before, and nothing changes.
fn change_by_hand(plan: &mut pb::Plan, change: Option<&Change>, now_ms: u64) -> Result<Option<String>, EngineError> {
    if !open(plan) {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            format!("this plan is {}: it cannot change", plan_word(plan.state())),
        ));
    }
    let was_approved = approved(plan);
    let changed = match change {
        Some(Change::DropTaskId(task_id)) => drop_task(plan, task_id)?,
        Some(Change::Step(switch)) => switch_step(plan, switch)?,
        Some(Change::Answer(answer)) => answer_item(plan, answer)?,
        None => return Err(EngineError::invalid("change is needed: drop_task_id, step or answer")),
    };
    if changed.is_none() {
        return Ok(None);
    }
    plan.cost = cost(plan);
    // `changed_ms` never goes back, so a clock that did cannot turn a plan
    // that waits for his yes into an approved one.
    plan.changed_ms = now_ms.max(plan.changed_ms);
    if was_approved {
        plan.started_ms = plan.changed_ms;
    }
    fits(plan)?;
    Ok(changed)
}

// --------------------------------------------------- the changes by hand

/// `ChangePlan.drop_task_id` (8.2): a task that did not start is dropped,
/// and its lane with its last task. The answer is the change in words for
/// the thread; `None`: the task was dropped before, and nothing changes.
fn drop_task(plan: &mut pb::Plan, task_id: &str) -> Result<Option<String>, EngineError> {
    let place = plan
        .lanes
        .iter()
        .enumerate()
        .find_map(|(lane_at, lane)| Some((lane_at, lane.tasks.iter().position(|task| task.task_id == task_id)?)));
    let Some((lane_at, task_at)) = place else {
        return Err(EngineError::not_found(format!("no task {task_id} in this plan")));
    };
    let lane = &mut plan.lanes[lane_at];
    match lane.tasks[task_at].state() {
        pb::PlanTaskState::Dropped => return Ok(None),
        pb::PlanTaskState::Waiting if lane.state() == pb::PlanLaneState::Waiting => {}
        _ => {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "this task or its lane has started: only a task of a lane that waits can be dropped",
            ));
        }
    }
    lane.tasks[task_at].state = pb::PlanTaskState::Dropped as i32;
    let mut change = format!("dropped the task \"{}\" of \"{}\"", lane.tasks[task_at].title, lane.title);
    if lane.tasks.iter().all(dropped) {
        lane.state = pb::PlanLaneState::Dropped as i32;
        change.push_str(", its last one: the lane is dropped");
        pass_dropped(plan);
    }
    Ok(Some(change))
}

/// `ChangePlan.step` (8.2): a step of a lane that waits is switched off or
/// on. `None`: it was so before.
fn switch_step(plan: &mut pb::Plan, switch: &pb::PlanStepSwitch) -> Result<Option<String>, EngineError> {
    let Some((at, lane)) = plan.lanes.iter_mut().enumerate().find(|(_, lane)| lane.lane_id == switch.lane_id) else {
        return Err(EngineError::not_found(format!("no lane {} in this plan", switch.lane_id)));
    };
    if switch.kind() == pb::PlanStepKind::Unspecified {
        return Err(EngineError::invalid("kind must be REVIEW or OWNER_TEST"));
    }
    if lane.state() != pb::PlanLaneState::Waiting {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            "this lane has started: only a step of a lane that waits can be switched",
        ));
    }
    let Some(index) = lane.steps.iter().position(|step| step.kind == switch.kind) else {
        return Err(EngineError::not_found(format!(
            "this lane has no {} step",
            step_word(switch.kind())
        )));
    };
    let (from, to, word) = match switch.on {
        true => (pb::PlanStepState::Off, pb::PlanStepState::Waiting, "on"),
        false => (pb::PlanStepState::Waiting, pb::PlanStepState::Off, "off"),
    };
    let state = lane.steps[index].state();
    if state == to {
        return Ok(None);
    }
    if state != from {
        return Err(failed(ErrorCode::FailedPrecondition, "this step has started"));
    }
    if switch.on && switch.kind() == pb::PlanStepKind::OwnerTest {
        owner_test_fits(at, lane)?;
    }
    lane.steps[index].state = to as i32;
    Ok(Some(format!("switched {word} {} of \"{}\"", step_name(switch.kind()), lane.title)))
}

/// `ChangePlan.answer` (8.2): the owner answers a `QUESTION_FOR_OWNER`
/// item. He can answer again until a task took the answer.
fn answer_item(plan: &mut pb::Plan, answer: &pb::PlanAnswer) -> Result<Option<String>, EngineError> {
    let words = answer.answer.trim();
    if words.is_empty() {
        return Err(EngineError::invalid("answer is needed"));
    }
    let taken = plan.lanes.iter().flat_map(|lane| &lane.tasks).any(|task| {
        task.waits_for_item == answer.number && !matches!(task.state(), pb::PlanTaskState::Waiting | pb::PlanTaskState::Dropped)
    });
    let Some(item) = plan.items.iter_mut().find(|item| item.number == answer.number) else {
        return Err(EngineError::not_found(format!("no item {} in this plan", answer.number)));
    };
    if item.kind() != pb::PlanItemKind::QuestionForOwner {
        return Err(EngineError::invalid(format!("item {} is no question for the owner", answer.number)));
    }
    if item.answer == words {
        return Ok(None);
    }
    if !item.answer.is_empty() && taken {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            "this question has its answer, and a task took it",
        ));
    }
    item.answer = words.to_string();
    Ok(Some(format!("answered {} (\"{}\"): {words}", item.number, item.note)))
}

/// `stop_plan` (8.2) on the plan: the lane `lane_id`, or with an empty one
/// every lane that has not ended, is `STOPPED`; with every lane ended, the
/// plan is `STOPPED` with `ended_ms`. The answer: the titles of the lanes
/// that it stopped.
fn stop_lanes(plan: &mut pb::Plan, lane_id: &str, now_ms: u64) -> Result<Vec<String>, EngineError> {
    if !open(plan) {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            format!("this plan is {} already", plan_word(plan.state())),
        ));
    }
    let mut stopped = Vec::new();
    let mut stop = |lane: &mut pb::PlanLane| {
        lane.state = pb::PlanLaneState::Stopped as i32;
        lane.waits.clear();
        for attempt in lane
            .tasks
            .iter_mut()
            .filter_map(|task| task.attempt.as_mut())
            .filter(|a| a.ended_ms == 0)
        {
            attempt.outcome = pb::WorkerOutcome::Interrupted as i32;
            attempt.ended_ms = now_ms;
            attempt.has_resolution = false;
            attempt.diagnostic = "Stopped by the owner.".into();
        }
        stopped.push(lane.title.clone());
    };
    if lane_id.is_empty() {
        plan.lanes.iter_mut().filter(|lane| !ended(lane)).for_each(&mut stop);
    } else {
        let Some(lane) = plan.lanes.iter_mut().find(|lane| lane.lane_id == lane_id) else {
            return Err(EngineError::not_found(format!("no lane {lane_id} in this plan")));
        };
        if ended(lane) {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                format!("this lane is {} already", lane_word(lane.state())),
            ));
        }
        stop(lane);
    }
    if plan.lanes.iter().all(ended) {
        plan.state = pb::PlanState::Stopped as i32;
        plan.ended_ms = now_ms;
    }
    Ok(stopped)
}

/// 8.4: the idea of an `IDEA` item, as the voice agent's `save_idea` makes
/// one: its title is the first line of the owner's words, its body the
/// words when they hold more.
fn idea_of(item: &pb::PlanItem, now_ms: u64) -> pb::Idea {
    let said = item.said.trim();
    let title = text::head(said.lines().next().unwrap_or_default().trim(), IDEA_TITLE_MAX_BYTES);
    pb::Idea {
        idea_id: new_id(),
        title: title.to_string(),
        body: match title == said {
            true => String::new(),
            false => text::head(said, IDEA_TEXT_MAX_BYTES).to_string(),
        },
        source: "typed".to_string(),
        created_ms: i64::try_from(now_ms).unwrap_or(i64::MAX),
        ..Default::default()
    }
}

// ---------------------------------------------------------------- the tools

/// The text of a tool error for an error of the engine. One of the engine
/// itself goes to the log with its cause.
fn said(error: EngineError) -> String {
    if error.code == ErrorCode::Internal {
        tracing::error!(%error, "a tool of a plan failed");
    }
    error.message
}

/// Runs one call of `tool` (one of `ProposePlan`, `ChangePlan`, `ReadPlan`,
/// `StartPlan`, `StopPlan`) of the thread `chat`, as the table of 8.1 says.
/// An unknown field, a missing one or a wrong type is an error text that
/// names the field. `change_plan` and `start_plan` are for the thread of
/// the plan. `start_plan` is refused unless the owner wrote in this thread
/// after `changed_ms` of the plan: "The owner has not seen this version.
/// Show it and wait for his yes.". A change takes his yes away, on a plan
/// that runs too (`approved`). A plan that changed is published with
/// `publish_plan`, with `ChiefEvent::PlanChanged`.
///
/// `None`: the call ended (`guard`), and the agent no longer waits. No
/// call here waits, so each one answers.
pub(crate) async fn call(engine: &Engine, tool: ChiefTool, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
    let _ = guard;
    let done = match conforming(tool, &arguments) {
        Err(wrong) => Err(wrong),
        Ok(()) => match tool {
            ChiefTool::ProposePlan => engine.propose_plan(chat, &arguments).await,
            ChiefTool::ChangePlan => engine.change_plan_by_chief(chat, &arguments).await,
            ChiefTool::ReadPlan => engine.plan_as_text(&arguments),
            ChiefTool::StartPlan => engine.start_plan_by_chief(chat, &arguments).await,
            ChiefTool::StopPlan => engine.stop_plan_by_chief(&arguments).await,
            other => Err(format!("{} is no tool of a plan.", other.name())),
        },
    };
    match done {
        Ok(text) => answered(text),
        Err(text) => refused(text),
    }
}

impl Engine {
    /// The lock that orders the changes of the stored plans: held from the
    /// read of a plan to its `publish_plan`. The runner (card E3006) takes
    /// it too around each step that it stores, or a change by hand and a
    /// step of one moment lose one of the two.
    pub(crate) async fn plan_changes(&self) -> tokio::sync::MutexGuard<'_, ()> {
        self.inner.chief.plan.changes.lock().await
    }

    /// What `check` knows of this host.
    fn plan_host(&self) -> Result<Host, EngineError> {
        let (projects, agents) = self.store(|s| Ok((s.projects()?, s.agents()?)))?;
        Ok(Host {
            projects: projects
                .into_iter()
                .map(|row| HostProject {
                    project_id: row.project_id,
                    name: row.name,
                    kind: row.kind,
                    chief: row.chief,
                })
                .collect(),
            agents: agents.into_iter().map(|agent| agent.agent_id).collect(),
        })
    }

    /// The stored plan `plan_id`. `NOT_FOUND` for none.
    fn stored_plan(&self, plan_id: &str) -> Result<pb::Plan, EngineError> {
        self.store(|s| s.plan(plan_id))?
            .ok_or_else(|| EngineError::not_found(format!("no plan {plan_id}")))
    }

    /// The plan that the argument `plan` of a call names. `Err`: the text
    /// of the tool error, which for an unknown ID names `overview`.
    fn named_plan(&self, arguments: &Value) -> Result<pb::Plan, String> {
        let plan_id = argument(arguments, "plan")?;
        self.store(|s| s.plan(plan_id))
            .map_err(said)?
            .ok_or_else(|| unknown_id("plan", plan_id))
    }

    /// `named_plan`, for a call that changes or starts the plan: only the
    /// thread that proposed it does, since the owner's yes is in that
    /// thread.
    fn own_plan(&self, thread: &pb::Chat, arguments: &Value) -> Result<pb::Plan, String> {
        let plan = self.named_plan(arguments)?;
        match plan.thread_id == thread.chat_id {
            true => Ok(plan),
            false => Err("This plan is of another thread: only the thread that proposed a plan changes or starts it.".to_string()),
        }
    }

    /// Stores and publishes a plan that changed, and tells the cards.
    fn plan_changed(&self, plan: &pb::Plan) -> Result<(), EngineError> {
        self.publish_plan(plan)?;
        self.chief_event(ChiefEvent::PlanChanged {
            plan_id: plan.plan_id.clone(),
        });
        Ok(())
    }

    /// 8.4: saves each `IDEA` item that has no `idea_id` yet to Ideas, and
    /// gives it one. The answer: how many.
    fn save_ideas(&self, plan: &mut pb::Plan, now_ms: u64) -> Result<usize, EngineError> {
        let mut saved = 0;
        let ideas = plan.items.iter_mut().filter(|item| item.kind() == pb::PlanItemKind::Idea);
        for item in ideas.filter(|item| item.idea_id.is_empty()) {
            let idea = idea_of(item, now_ms);
            self.store(|s| s.save_idea(&idea, now_ms))?;
            item.idea_id = idea.idea_id;
            saved += 1;
        }
        Ok(saved)
    }

    /// The owner's yes (8.1, 8.2 and 8.4), under `plan_changes`: a
    /// `PROPOSED` plan starts, and a `RUNNING` plan whose last change he did
    /// not approve is approved. Both get `started_ms`, and each `IDEA` item
    /// with no `idea_id` is saved to Ideas. `FAILED_PRECONDITION` for a
    /// running plan that is approved and for a plan that ended. The answer:
    /// the plan, and how many ideas it saved.
    fn started(&self, mut plan: pb::Plan) -> Result<(pb::Plan, usize), EngineError> {
        if let Some(why) = no_yes(&plan) {
            return Err(failed(ErrorCode::FailedPrecondition, why));
        }
        owner_tests_fit(&plan)?;
        let now = now_ms();
        say_yes(&mut plan, now);
        let ideas = self.save_ideas(&mut plan, now)?;
        self.plan_changed(&plan)?;
        Ok((plan, ideas))
    }

    /// The stop of 8.2, under `plan_changes`. The runner (card E3006)
    /// interrupts the turn of each lane that is `STOPPED`, from
    /// `ChiefEvent::PlanChanged`. The answer: the plan, and the titles of
    /// the lanes that it stopped.
    async fn stopped(&self, stop: &pb::StopPlan) -> Result<(pb::Plan, Vec<String>), EngineError> {
        let _one = self.plan_changes().await;
        let mut plan = self.stored_plan(&stop.plan_id)?;
        let lanes = stop_lanes(&mut plan, &stop.lane_id, now_ms())?;
        self.plan_changed(&plan)?;
        Ok((self.stored_plan(&plan.plan_id)?, lanes))
    }

    /// 8.1, the rule of `start_plan`: true when the owner wrote in the
    /// thread, from an app, after `changed_ms`, and Chief got it. The
    /// stored events of the thread name its prompts, newest first; the row
    /// of a prompt in the store says who wrote it and when. A prompt that
    /// still waits in the queue does not count: Chief did not read it.
    async fn owner_wrote_after(&self, thread: &pb::Chat, changed_ms: u64) -> Result<bool, EngineError> {
        let mut before_seq = thread.last_seq + 1;
        while before_seq >= 2 {
            let read = pb::ReadEvents {
                chat_id: thread.chat_id.clone(),
                before_seq,
            };
            let page = self.read_events(read).await?;
            for event in page.events.iter().rev() {
                // Nothing older was written after the change.
                if event.ts_ms != 0 && event.ts_ms < changed_ms {
                    return Ok(false);
                }
                let Some(EventBody::Prompt(prompt)) = &event.body else { continue };
                if !prompt.author.is_empty() {
                    continue;
                }
                let row = self.store(|s| s.chat_prompt(&thread.chat_id, &prompt.prompt_id))?;
                if row.is_some_and(|row| owners_yes(&row, changed_ms)) {
                    return Ok(true);
                }
            }
            if page.first_seq >= before_seq {
                break;
            }
            before_seq = page.first_seq;
        }
        Ok(false)
    }

    /// The tool `propose_plan` (8.1).
    async fn propose_plan(&self, thread: &pb::Chat, arguments: &Value) -> Result<String, String> {
        let mut plan = proposed(arguments);
        plan.thread_id = thread.chat_id.clone();
        let host = self.plan_host().map_err(said)?;
        let mut checked = check(plan, None, &host, &mut std::iter::repeat_with(new_id), now_ms()).map_err(said)?;
        super::routing::recommend(self, &mut checked.plan).await.map_err(said)?;
        report_room(&checked.plan).map_err(said)?;
        let requests = request_seeds(&checked.plan, arguments)?;
        let plan = checked.plan.clone();
        self.store_blocking(move |engine| engine.publish_plan_with_requests(&plan, &requests, None))
            .await
            .map_err(said)?;
        self.chief_event(ChiefEvent::PlanChanged {
            plan_id: checked.plan.plan_id.clone(),
        });
        Ok(proposed_text(&checked))
    }

    /// The tool `change_plan` (8.1).
    async fn change_plan_by_chief(&self, thread: &pb::Chat, arguments: &Value) -> Result<String, String> {
        let before = self.own_plan(thread, arguments)?;
        if !open(&before) {
            return Err(format!(
                "This plan is {}: it cannot change. Propose a new one.",
                plan_word(before.state())
            ));
        }
        let host = self.plan_host().map_err(said)?;
        // On a plan that runs this takes the owner's yes away (8.1), and an
        // idea that joins it is saved at his next yes (8.4).
        let mut checked = check(
            proposed(arguments),
            Some(&before),
            &host,
            &mut std::iter::repeat_with(new_id),
            now_ms(),
        )
        .map_err(said)?;
        super::routing::recommend(self, &mut checked.plan).await.map_err(said)?;
        let _one = self.plan_changes().await;
        if self.own_plan(thread, arguments)? != before {
            return Err("The plan changed. Read the current plan and try again.".into());
        }
        report_room(&checked.plan).map_err(said)?;
        self.plan_changed(&checked.plan).map_err(said)?;
        Ok(changed_text(&checked))
    }

    /// The tool `read_plan` (8.1).
    fn plan_as_text(&self, arguments: &Value) -> Result<String, String> {
        let plan = self.named_plan(arguments)?;
        Ok(plan_text(&plan, &self.plan_host().map_err(said)?))
    }

    /// The tool `start_plan` (8.1): the owner's yes, to a proposed plan or to
    /// the last change of one that runs, once he wrote it in this thread.
    async fn start_plan_by_chief(&self, thread: &pb::Chat, arguments: &Value) -> Result<String, String> {
        let _one = self.plan_changes().await;
        let plan = self.own_plan(thread, arguments)?;
        if plan.requires_worker_reports {
            return Err("The owner must review and start this version in the app.".into());
        }
        if let Some(why) = no_yes(&plan) {
            return Err(format!("Nothing starts: {why}."));
        }
        if !self.owner_wrote_after(thread, plan.changed_ms).await.map_err(said)? {
            return Err(NOT_SEEN.to_string());
        }
        let first = plan.state() == pb::PlanState::Proposed;
        let (plan, ideas) = self.started(plan).map_err(said)?;
        let saved = match ideas {
            0 => String::new(),
            1 => " 1 idea is saved to Ideas.".to_string(),
            ideas => format!(" {ideas} ideas are saved to Ideas."),
        };
        Ok(match first {
            true => format!(
                "Started: plan {}, \"{}\".{saved} The engine runs it with no help. You are woken when a lane fails, when a review says stop and when the plan ends.",
                plan.plan_id, plan.title
            ),
            false => format!(
                "Approved: plan {}, \"{}\".{saved} The owner said yes to this version: its lanes that waited for it start.",
                plan.plan_id, plan.title
            ),
        })
    }

    /// The tool `stop_plan` (8.1): as the command.
    async fn stop_plan_by_chief(&self, arguments: &Value) -> Result<String, String> {
        let plan = self.named_plan(arguments)?;
        let stop = pb::StopPlan {
            plan_id: plan.plan_id,
            lane_id: optional_argument(arguments, "lane")?.unwrap_or_default().to_string(),
        };
        let (plan, lanes) = self.stopped(&stop).await.map_err(|error| match error.code {
            ErrorCode::NotFound => format!(
                "No lane {} in this plan. {} prints its lanes.",
                text::head(&stop.lane_id, EVENT_NAME_MAX_BYTES),
                ChiefTool::ReadPlan.name()
            ),
            ErrorCode::FailedPrecondition => format!("Nothing is stopped: {}.", error.message),
            _ => said(error),
        })?;
        let titles: Vec<String> = lanes.iter().map(|title| format!("\"{title}\"")).collect();
        let interrupted = "A turn that ran there is interrupted, and the workspaces stay.";
        Ok(match (stop.lane_id.is_empty(), titles.is_empty()) {
            (false, _) => format!("Stopped: the lane {} of plan {}. {interrupted}", titles.join(", "), plan.plan_id),
            (true, true) => format!("Stopped: plan {}, \"{}\". Every lane of it had ended.", plan.plan_id, plan.title),
            (true, false) => format!(
                "Stopped: plan {}, \"{}\", with its lanes that had not ended: {}. {interrupted}",
                plan.plan_id,
                plan.title,
                listed(&titles, "and")
            ),
        })
    }

    /// `read_plan` (8.2): the plan of this ID, of any state. `NOT_FOUND`
    /// for none.
    pub(crate) async fn read_plan(&self, read: pb::ReadPlan) -> Result<pb::Plan, EngineError> {
        self.stored_plan(&read.plan_id)
    }

    /// `list_plans` (8.2): every plan, newest first, at most
    /// `PLANS_LIST_MAX` (`Store::plans`). The read can be megabytes, so it
    /// holds no async thread.
    pub(crate) async fn list_plans(&self) -> Result<pb::Plans, EngineError> {
        let plans = self.store_blocking(|engine| engine.store(|s| s.plans(PLANS_LIST_MAX))).await?;
        Ok(pb::Plans { plans })
    }

    /// `change_plan` (8.2), a change by hand: a task that did not start is
    /// dropped (and its lane with its last task), a step is switched, or
    /// the owner answers a `QUESTION_FOR_OWNER` item. Only a lane that
    /// waits changes. It sets `changed_ms`, and `started_ms` with it when
    /// the plan was approved (8.1); it publishes the plan, and wakes its
    /// thread. It answers the plan as it is after. A change that was made
    /// before changes nothing, and wakes nobody.
    pub(crate) async fn change_plan(&self, change: pb::ChangePlan) -> Result<pb::Plan, EngineError> {
        let _one = self.plan_changes().await;
        let plan = self.stored_plan(&change.plan_id)?;
        if plan.requires_worker_reports {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "Open this plan in an updated app to make changes.",
            ));
        }
        self.apply_plan_edit(plan, change)
    }

    pub(crate) async fn change_reported_plan(&self, edit: pb::ChangeReportedPlan) -> Result<pb::Plan, EngineError> {
        let change = edit.change.ok_or_else(|| EngineError::invalid("Choose a plan change."))?;
        let _one = self.plan_changes().await;
        let plan = self.current_reported_plan(&change.plan_id, &edit.work_revision)?;
        self.apply_plan_edit(plan, change)
    }

    fn apply_plan_edit(&self, mut plan: pb::Plan, change: pb::ChangePlan) -> Result<pb::Plan, EngineError> {
        let Some(changed) = change_by_hand(&mut plan, change.change.as_ref(), now_ms())? else {
            return Ok(plan);
        };
        report_room(&plan)?;
        self.plan_changed(&plan)?;
        // An answer ends as the owner ended it.
        let end = match changed.ends_with(['.', '!', '?']) {
            true => "",
            false => ".",
        };
        self.chief_wake(
            &plan.thread_id,
            &format!("Plan \"{}\" ({}): the owner {changed}{end}", plan.title, plan.plan_id),
        );
        self.stored_plan(&plan.plan_id)
    }

    /// `start_plan` (8.2), the owner's yes: a `PROPOSED` plan is `RUNNING`,
    /// and a `RUNNING` plan whose last change he did not approve is approved
    /// (8.1). Both get `started_ms`, and each `IDEA` item that has no
    /// `idea_id` is saved to Ideas and gets one (8.4). A running plan that
    /// is approved, and a plan that ended, are `FAILED_PRECONDITION`. It
    /// answers the plan as it is after; the runner (card E3006) goes on from
    /// `ChiefEvent::PlanChanged`.
    pub(crate) async fn start_plan(&self, start: pb::StartPlan) -> Result<pb::Plan, EngineError> {
        let _one = self.plan_changes().await;
        let plan = self.stored_plan(&start.plan_id)?;
        if plan.requires_worker_reports {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "Review this plan in an updated app before starting it.",
            ));
        }
        Ok(self.started(plan)?.0)
    }

    fn current_reported_plan(&self, id: &str, revision: &[u8]) -> Result<pb::Plan, EngineError> {
        let plan = self.stored_plan(id)?;
        let snapshot = self.registry().host_snapshot();
        if !plan.requires_worker_reports
            || revision.is_empty()
            || plan.work_revision != revision
            || snapshot.plans.iter().filter(|row| row.plan_id == id).ne([&plan])
            || !snapshot
                .chats
                .iter()
                .any(|chat| chat.chat_id == plan.thread_id && self.is_thread(chat))
        {
            return Err(failed(ErrorCode::FailedPrecondition, "The plan changed. Review it again."));
        }
        Ok(plan)
    }

    pub(crate) async fn start_reported_plan(&self, start: pb::StartReportedPlan) -> Result<pb::Plan, EngineError> {
        let proposal = self.current_reported_plan(&start.plan_id, &start.work_revision)?;
        if let Some(reason) = no_yes(&proposal) {
            return Err(failed(ErrorCode::FailedPrecondition, reason));
        }
        report_room(&proposal)?;
        for lane in proposal.lanes.iter().filter(|lane| lane.state() == pb::PlanLaneState::Waiting) {
            if let Some(reason) = super::routing::unavailable(self, lane).await {
                return Err(failed(ErrorCode::FailedPrecondition, reason));
            }
        }
        // Checking a provider may have allowed a revision or a stop to arrive.
        let _one = self.plan_changes().await;
        let plan = self.current_reported_plan(&start.plan_id, &start.work_revision)?;
        self.started(plan)?;
        self.stored_plan(&start.plan_id)
    }

    pub(crate) async fn resolve_worker_attempt(&self, resolve: pb::ResolveWorkerAttempt) -> Result<pb::Plan, EngineError> {
        let resolution = resolve.resolution.trim();
        if resolution.is_empty() || resolve.resolution.len() > CHIEF_TEXT_MAX_BYTES || resolve.prompt_id.is_empty() {
            return Err(EngineError::invalid("Supply a resolution for the current attempt."));
        }
        let _one = self.plan_changes().await;
        let mut plan = self.current_reported_plan(&resolve.plan_id, &resolve.work_revision)?;
        let stale = || {
            failed(
                ErrorCode::FailedPrecondition,
                "This assignment is no longer waiting for that resolution.",
            )
        };
        if plan.state() != pb::PlanState::Running || !approved(&plan) {
            return Err(stale());
        }
        let lane = plan.lanes.iter().find(|row| row.lane_id == resolve.lane_id).ok_or_else(stale)?;
        let task = lane.tasks.iter().find(|row| row.task_id == resolve.task_id).ok_or_else(stale)?;
        let attempt = task.attempt.as_ref().ok_or_else(stale)?;
        let original = if attempt.original_prompt_id.is_empty() {
            &attempt.prompt_id
        } else {
            &attempt.original_prompt_id
        };
        let workspace = self.workspace(&lane.workspace_id)?;
        if lane.state != pb::PlanLaneState::NeedsYou as i32
            || task.state() != pb::PlanTaskState::Running
            || *original != resolve.prompt_id
            || !matches!(
                attempt.outcome(),
                pb::WorkerOutcome::Blocked | pb::WorkerOutcome::Partial | pb::WorkerOutcome::Unconfirmed
            )
            || !super::worker_report::still_owned(&workspace, &plan, attempt)
            || super::run::chat_now(self, &lane.chat_id).is_none_or(|chat| {
                chat.workspace_id != lane.workspace_id
                    || !super::routing::matches_lane(lane, &chat)
                    || !super::worker_report::matches_route(attempt, &chat)
            })
        {
            return Err(stale());
        }
        let lane = plan.lanes.iter_mut().find(|row| row.lane_id == resolve.lane_id).ok_or_else(stale)?;
        let task = lane.tasks.iter_mut().find(|row| row.task_id == resolve.task_id).ok_or_else(stale)?;
        task.state = pb::PlanTaskState::Waiting as i32;
        task.problem.clear();
        let prompt_id = new_id();
        task.attempt = Some(pb::WorkerAttempt {
            prompt_id: prompt_id.clone(),
            has_resolution: true,
            workspace_created_ms: workspace.created_ms,
            ..Default::default()
        });
        lane.state = pb::PlanLaneState::Running as i32;
        lane.problem.clear();
        lane.waits.clear();
        let lane = plan.lanes.iter().find(|l| l.lane_id == resolve.lane_id).ok_or_else(stale)?;
        let task = lane.tasks.iter().find(|t| t.task_id == resolve.task_id).ok_or_else(stale)?;
        if !super::run_step::resolution_fits(&plan, lane, task, resolution) {
            return Err(EngineError::invalid("The assignment and resolution together are too long."));
        }
        report_room(&plan)?;
        self.publish_plan_with_requests(&plan, &[], Some((&prompt_id, resolution)))?;
        self.chief_event(ChiefEvent::PlanChanged {
            plan_id: plan.plan_id.clone(),
        });
        self.stored_plan(&plan.plan_id)
    }

    /// `stop_plan` (8.2): stops one lane, or with an empty `lane_id` every
    /// lane that has not ended: the lane is `STOPPED`, and the runner (card
    /// E3006) interrupts its running turn; with every lane ended, the plan
    /// is `STOPPED`. It answers the plan as it is after.
    pub(crate) async fn stop_plan(&self, stop: pb::StopPlan) -> Result<pb::Plan, EngineError> {
        Ok(self.stopped(&stop).await?.0)
    }
}

// The tests with a thread need a whole engine and the stand-in `claude`, as
// the acceptance tests do: they load their helpers too, as a private module.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../../tests/common/mod.rs"]
mod world;

#[cfg(test)]
mod tests {
    use bastion_core::limits::HUB_DESCRIPTION_MAX_BYTES;
    use bastion_net::devices::CLI_DEVICE_ID;
    use bastion_protocol::pb::prompt_block::Block;
    use bastion_store::ProjectRow;
    use bastion_term::registry::Caller;

    use super::super::{AUTHOR_BASTION, AUTHOR_CHIEF};
    use super::world::claude_world::ClaudeWorld;
    use super::world::engine_world::EngineWorld;
    use super::*;

    /// The plan of `docs/TODO.md` 93.8, as the arguments of `propose_plan`.
    const TEN_THINGS: &str = include_str!("../../tests/data/e3005_ten_things.json");

    /// The project of the ten things.
    const BASTION: &str = "5a1f2c3d-4b5e-4f60-8a7b-9c0d1e2f3a4b";

    /// A second git project.
    const SITE: &str = "site";

    fn host() -> Host {
        let project = |project_id: &str, name: &str, kind: pb::ProjectKind, chief: bool| HostProject {
            project_id: project_id.to_string(),
            name: name.to_string(),
            kind,
            chief,
        };
        Host {
            projects: vec![
                project(BASTION, "Bastion", pb::ProjectKind::Git, false),
                project(SITE, "Site", pb::ProjectKind::Git, false),
                project("notes", "Notes", pb::ProjectKind::Folder, false),
                project("chief", "Chief", pb::ProjectKind::Folder, true),
            ],
            agents: ["claude", "codex", "opencode"].map(String::from).to_vec(),
        }
    }

    /// "id-1", "id-2", …: the IDs that a test gives `check`.
    fn ids() -> impl Iterator<Item = String> {
        (1..).map(|n| format!("id-{n}"))
    }

    fn item(number: u32, kind: pb::PlanItemKind, note: &str) -> pb::PlanItem {
        pb::PlanItem {
            number,
            said: format!("Said {number}"),
            kind: kind as i32,
            note: note.to_string(),
            ..Default::default()
        }
    }

    /// "Task <item>", of size S and low risk.
    fn task(item: u32, kind: &str, files: &[&str]) -> pb::PlanTask {
        pb::PlanTask {
            items: vec![item],
            title: format!("Task {item}"),
            kind: kind.to_string(),
            size: "S".to_string(),
            prompt: format!("Do {item}."),
            files: files.iter().map(|file| file.to_string()).collect(),
            ..Default::default()
        }
    }

    /// "Lane <key>" of the project Bastion.
    fn lane(key: &str, tasks: Vec<pb::PlanTask>) -> pb::PlanLane {
        pb::PlanLane {
            lane_id: key.to_string(),
            title: format!("Lane {key}"),
            project_id: BASTION.to_string(),
            tasks,
            ..Default::default()
        }
    }

    fn after(mut lane: pb::PlanLane, key: &str) -> pb::PlanLane {
        lane.after_lane_id = key.to_string();
        lane
    }

    fn step(kind: pb::PlanStepKind, agent: &str) -> pb::PlanStep {
        pb::PlanStep {
            kind: kind as i32,
            agent: agent.to_string(),
            ..Default::default()
        }
    }

    /// A plan of these lanes, with a task item for each number that a task
    /// names.
    fn plan(lanes: Vec<pb::PlanLane>) -> pb::Plan {
        let mut numbers: Vec<u32> = lanes
            .iter()
            .flat_map(|lane| &lane.tasks)
            .flat_map(|task| task.items.clone())
            .collect();
        numbers.sort_unstable();
        numbers.dedup();
        pb::Plan {
            thread_id: "thread".to_string(),
            title: "A plan".to_string(),
            items: numbers.into_iter().map(|number| item(number, pb::PlanItemKind::Task, "")).collect(),
            lanes,
            ..Default::default()
        }
    }

    fn checked(plan: pb::Plan) -> Checked {
        check(plan, None, &host(), &mut ids(), 1_000).expect("the check passes")
    }

    #[test]
    fn e4801_preflight_includes_the_rendered_brief_and_the_owners_answer() -> Result<(), EngineError> {
        let mut p = checked(plan(vec![lane("a", vec![task(1, "test", &[])])])).plan;
        p.requires_worker_reports = true;
        let render = |p: &pb::Plan| super::super::run_step::task_text(p, &p.lanes[0], &p.lanes[0].tasks[0]);
        assert!(render(&p).contains("report_to_chief"));
        let extra = CHIEF_TEXT_MAX_BYTES - render(&p).len();
        p.lanes[0].tasks[0].prompt.push_str(&"x".repeat(extra));
        report_room(&p)?;
        p.lanes[0].tasks[0].prompt.push('x');
        assert!(report_room(&p).is_err());
        p.lanes[0].tasks[0].prompt.pop();
        p.lanes[0].tasks[0].waits_for_item = 2;
        let mut question = item(2, pb::PlanItemKind::QuestionForOwner, "Which?");
        question.answer = "A".into();
        p.items.push(question);
        assert!(report_room(&p).is_err());
        p.requires_worker_reports = false;
        report_room(&p)
    }

    #[test]
    fn e4801_budget_includes_three_failure_diagnostics_even_after_a_report_arrives() -> Result<(), EngineError> {
        let mut p = checked(plan(vec![lane("a", vec![task(1, "test", &[])])])).plan;
        p.requires_worker_reports = true;
        let padding = PLAN_BYTES_MAX - p.encoded_len() - 3 * CHIEF_WAKE_ANSWER_BYTES - 2 * EVENT_NAME_MAX_BYTES;
        p.lanes[0].tasks[0].files.push("a".repeat(padding));
        fits(&p)?;
        assert!(report_room(&p).is_err());
        let task = &mut p.lanes[0].tasks[0];
        task.state = pb::PlanTaskState::Running as i32;
        task.attempt = Some(pb::WorkerAttempt {
            prompt_id: new_id(),
            report: Some(pb::WorkerReport {
                outcome: pb::WorkerOutcome::Failed as i32,
                summary: "x".repeat(CHIEF_WAKE_ANSWER_BYTES - EVENT_NAME_MAX_BYTES),
                ..Default::default()
            }),
            ..Default::default()
        });
        fits(&p)?;
        assert!(report_room(&p).is_err());
        p.lanes[0].tasks[0].files.clear();
        report_room(&p)
    }

    fn refused(plan: pb::Plan) -> String {
        let error = check(plan, None, &host(), &mut ids(), 1_000).expect_err("the check refuses");
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{error}");
        error.message
    }

    /// `check` of a change of `before`, with new IDs "new-1", "new-2", ….
    fn changed(plan: pb::Plan, before: &pb::Plan) -> Result<Checked, String> {
        let mut new = (1..).map(|n| format!("new-{n}"));
        check(plan, Some(before), &host(), &mut new, 2_000).map_err(|error| {
            assert_eq!(error.code, ErrorCode::InvalidArgument, "{error}");
            error.message
        })
    }

    /// The plan as Chief sends it back: what `read_plan` prints, with the
    /// IDs of its lanes and tasks and no state.
    fn sent(plan: &pb::Plan) -> pb::Plan {
        let mut sent = plan.clone();
        (sent.plan_id, sent.thread_id, sent.cost) = Default::default();
        (sent.state, sent.created_ms, sent.started_ms, sent.changed_ms) = Default::default();
        for item in &mut sent.items {
            (item.answer, item.idea_id) = Default::default();
        }
        for lane in &mut sent.lanes {
            lane.state = 0;
            (lane.workspace_id, lane.chat_id, lane.pull_request_url) = Default::default();
            (lane.problem, lane.waits) = Default::default();
            lane.tasks.iter_mut().for_each(|task| task.state = 0);
            lane.steps.iter_mut().for_each(|step| step.state = 0);
        }
        sent
    }

    fn lane_states(plan: &pb::Plan) -> Vec<pb::PlanLaneState> {
        plan.lanes.iter().map(pb::PlanLane::state).collect()
    }

    fn step_kinds(lane: &pb::PlanLane) -> Vec<pb::PlanStepKind> {
        lane.steps.iter().map(pb::PlanStep::kind).collect()
    }

    fn ten_things() -> pb::Plan {
        let arguments: Value = serde_json::from_str(TEN_THINGS).expect("JSON");
        assert_eq!(conforming(ChiefTool::ProposePlan, &arguments), Ok(()));
        pb::Plan {
            thread_id: "thread".to_string(),
            ..proposed(&arguments)
        }
    }

    #[test]
    fn e4675_automatic_test_counts_the_rendered_fields_separately_in_bytes() {
        let mut draft = plan(vec![lane("A", vec![task(1, "bug", &[]), task(2, "docs", &[])])]);
        let lane_words = "a".repeat(CHIEF_TEXT_MAX_BYTES - "Test  雪".len());
        let task_words = "b".repeat(CHIEF_TEXT_MAX_BYTES - "-  é\n- 🪴".len());
        draft.lanes[0].title = format!("  {lane_words}\t\n 雪 ");
        draft.lanes[0].tasks[0].title = format!("{task_words} \r\n  é");
        draft.lanes[0].tasks[1].title = "🪴".into();
        let result = checked(draft.clone()).plan;
        let (title, body) = super::super::run_step::owner_test_fields(&result.lanes[0]);
        assert_eq!(title, format!("Test {lane_words} 雪"));
        assert_eq!(body, format!("- {task_words} é\n- 🪴"));
        assert_eq!((title.len(), body.len()), (CHIEF_TEXT_MAX_BYTES, CHIEF_TEXT_MAX_BYTES));

        let mut too_long = draft.clone();
        too_long.lanes[0].title = format!("{lane_words}! 雪");
        let error = refused(too_long);
        assert!(error.contains("lanes[0]") && error.contains("test title") && !error.contains(&lane_words));
        assert!(error.contains(&(CHIEF_TEXT_MAX_BYTES + 1).to_string()));
        draft.lanes[0].tasks[1].title.push('!');
        let error = refused(draft);
        assert!(error.contains("test body") && error.contains(&(CHIEF_TEXT_MAX_BYTES + 1).to_string()));
    }

    #[test]
    fn e4675_skipped_steps_and_dropped_tasks_do_not_block_edits() -> Result<(), EngineError> {
        let mut draft = plan(vec![lane("A", vec![task(1, "docs", &[]), task(2, "docs", &[])])]);
        draft.lanes[0].tasks[0].title = "x".repeat(CHIEF_TEXT_MAX_BYTES);
        assert!(checked(draft.clone()).plan.lanes[0].steps.is_empty());
        draft.lanes[0].steps.push(step(pb::PlanStepKind::OwnerTest, ""));
        assert!(refused(draft.clone()).contains("test body"));

        draft.lanes[0].tasks[0].title = "Short".into();
        let mut before = checked(draft).plan;
        let mut switch = pb::PlanStepSwitch {
            lane_id: before.lanes[0].lane_id.clone(),
            kind: pb::PlanStepKind::OwnerTest as i32,
            on: false,
        };
        assert!(switch_step(&mut before, &switch)?.is_some());
        let mut edit = sent(&before);
        edit.lanes[0].tasks[0].title = "x".repeat(CHIEF_TEXT_MAX_BYTES);
        let mut after = changed(edit, &before).expect("test is off").plan;
        switch.on = true;
        let rejected = switch_step(&mut after, &switch).expect_err("cannot enable oversized test");
        assert!(rejected.message.contains("test body"));
        assert_eq!(after.lanes[0].steps[0].state(), pb::PlanStepState::Off);

        assert!(drop_task(&mut after, &before.lanes[0].tasks[0].task_id)?.is_some());
        assert!(switch_step(&mut after, &switch)?.is_some());
        let kept = changed(sent(&after), &after).expect("only the second task remains").plan;
        assert_eq!(super::super::run_step::owner_test_fields(&kept.lanes[0]).1, "- Task 2");
        after.lanes[0].title = "x".repeat(CHIEF_TEXT_MAX_BYTES);
        assert!(drop_task(&mut after, &before.lanes[0].tasks[1].task_id)?.is_some());
        let dropped = changed(sent(&after), &after).expect("nothing will run").plan;
        assert_eq!(dropped.lanes[0].state(), pb::PlanLaneState::Dropped);
        Ok(())
    }

    #[test]
    fn e4675_only_waiting_lanes_are_rechecked_on_a_running_plan() {
        let mut running = checked(plan(vec![
            lane("A", vec![task(1, "bug", &[])]),
            lane("B", vec![task(2, "feature", &[])]),
        ]))
        .plan;
        say_yes(&mut running, 1_500);
        running.lanes[0].state = pb::PlanLaneState::Running as i32;
        running.lanes[0].title = "x".repeat(CHIEF_TEXT_MAX_BYTES);
        let mut edit = sent(&running);
        edit.lanes[1].tasks[0].prompt = "y".repeat(CHIEF_TEXT_MAX_BYTES);
        let valid = changed(edit.clone(), &running).expect("held lane and task prompts are preserved");
        assert_eq!(valid.plan.lanes[0], running.lanes[0]);
        edit.lanes[1].title = "z".repeat(CHIEF_TEXT_MAX_BYTES);
        let error = changed(edit, &running).expect_err("edited waiting lane");
        assert!(error.contains("lanes[1]") && error.contains("test title"));
    }

    #[tokio::test(flavor = "current_thread")]
    async fn e4675_stored_plan_is_rechecked_before_approval_or_saving_ideas() -> Result<(), EngineError> {
        let world = EngineWorld::new("exit 1").await;
        let engine = &world.engine;
        let mut stored = checked(ten_things()).plan;
        stored.lanes[0].tasks[0].title = "x".repeat(CHIEF_TEXT_MAX_BYTES);
        engine.publish_plan(&stored)?;
        let mut events = engine.chief_events();
        let error = engine
            .start_plan(pb::StartPlan {
                plan_id: stored.plan_id.clone(),
            })
            .await
            .expect_err("oversized owner test");
        assert_eq!(error.code, ErrorCode::InvalidArgument);
        assert!(error.message.contains("test body"));
        assert!(engine.store(|store| store.list_ideas())?.is_empty());
        assert_eq!(engine.stored_plan(&stored.plan_id)?, stored);
        assert!(chief_events(&mut events).is_empty());
        Ok(())
    }

    // ------------------------------------------------------------ the schema

    #[test]
    fn e3005_the_five_tools_in_the_order_of_the_contract() {
        let tools = tools();
        let names: Vec<&str> = tools.iter().map(|tool| tool.hub_name.as_str()).collect();
        assert_eq!(names, ["propose_plan", "change_plan", "read_plan", "start_plan", "stop_plan"]);
        for tool in &tools {
            assert!(tool.offered && !tool.asks, "{}", tool.hub_name);
            assert_eq!(tool.read_only, tool.hub_name == "read_plan", "{}", tool.hub_name);
            assert!(tool.description.len() <= HUB_DESCRIPTION_MAX_BYTES, "{}", tool.hub_name);
            assert_eq!(tool.input_schema["additionalProperties"], json!(false), "{}", tool.hub_name);
        }
        // The schema of `propose_plan` is written once: `change_plan` is it, and `plan`.
        let (propose, mut change) = (plan_schema(), change_schema());
        assert_eq!(propose["required"], json!(["title", "items", "lanes"]));
        assert_eq!(change["required"], json!(["plan", "title", "items", "lanes"]));
        let removed = change["properties"].as_object_mut().expect("properties").remove("plan");
        assert!(removed.is_some());
        assert_eq!(change["properties"], propose["properties"]);
        // No state and no ID of a workspace or a chat (8.1).
        let text = propose.to_string();
        for absent in [
            "state",
            "workspace_id",
            "chat_id",
            "pull_request_url",
            "answer\"",
            "idea_id",
            "problem",
            "waits\"",
        ] {
            assert!(!text.contains(&format!("\"{absent}")), "{absent}");
        }
        assert_eq!(tools[4].input_schema["required"], json!(["plan"]));
        assert!(tools[4].input_schema["properties"]["lane"].is_object());
        assert!(tools[3].input_schema["properties"]["lane"].is_null());
    }

    #[test]
    fn e3005_an_argument_that_is_wrong_is_named_by_its_path() {
        let good: Value = serde_json::from_str(TEN_THINGS).expect("JSON");
        assert_eq!(conforming(ChiefTool::ProposePlan, &good), Ok(()));
        let wrong = |change: &dyn Fn(&mut Value)| {
            let mut arguments = good.clone();
            change(&mut arguments);
            conforming(ChiefTool::ProposePlan, &arguments).expect_err("it does not conform")
        };
        let without = |value: &mut Value, name: &str| {
            value.as_object_mut().expect("an object").remove(name).expect("the field");
        };
        // A value that the schema does not name.
        assert_eq!(
            wrong(&|plan| plan["lanes"][1]["tasks"][0]["size"] = json!("XL")),
            "lanes[1].tasks[0].size must be S, M or L."
        );
        assert_eq!(
            wrong(&|plan| plan["items"][0]["kind"] = json!("Task")),
            "items[0].kind must be task, idea, question_for_owner, question_to_chief or not_placed."
        );
        assert_eq!(
            wrong(&|plan| plan["lanes"][2]["steps"][0]["kind"] = json!("tests")),
            "lanes[2].steps[0].kind must be review or owner_test."
        );
        assert_eq!(
            wrong(&|plan| plan["lanes"][0]["tasks"][3]["kind"] = json!("typo")),
            "lanes[0].tasks[3].kind must be copy, style, bug, feature, test, docs or research."
        );
        // A missing field.
        assert_eq!(wrong(&|plan| without(plan, "title")), "title is needed: a text.");
        assert_eq!(wrong(&|plan| without(plan, "lanes")), "lanes is needed: a list.");
        assert_eq!(
            wrong(&|plan| without(&mut plan["lanes"][1]["tasks"][0], "size")),
            "lanes[1].tasks[0].size is needed: S, M or L."
        );
        assert_eq!(
            wrong(&|plan| without(&mut plan["lanes"][0]["tasks"][2], "high_risk")),
            "lanes[0].tasks[2].high_risk is needed: true or false."
        );
        assert_eq!(
            wrong(&|plan| without(&mut plan["items"][4], "number")),
            "items[4].number is needed: a whole number."
        );
        // An unknown field: a state, an ID of a workspace.
        assert_eq!(
            wrong(&|plan| plan["lanes"][0]["state"] = json!("running")),
            "lanes[0].state is not a field here. The fields: after_lane_id, agent, effort, lane_id, model, project_id, queue, steps, tasks, title, why."
        );
        assert_eq!(
            wrong(&|plan| plan["lanes"][0]["tasks"][0]["workspace_id"] = json!("w")),
            "lanes[0].tasks[0].workspace_id is not a field here. The fields: files, high_risk, items, kind, prompt, size, task_id, title, waits_for_item."
        );
        assert_eq!(
            wrong(&|plan| plan["plan"] = json!("p")),
            "plan is not a field here. The fields: items, lanes, title."
        );
        // A wrong type.
        assert_eq!(wrong(&|plan| plan["title"] = json!(7)), "title must be a text.");
        assert_eq!(wrong(&|plan| plan["items"] = json!({})), "items must be a list.");
        assert_eq!(wrong(&|plan| plan["lanes"][1] = json!("B")), "lanes[1] must be an object.");
        assert_eq!(
            wrong(&|plan| plan["lanes"][0]["queue"] = json!("yes")),
            "lanes[0].queue must be true or false."
        );
        for number in [json!("7"), json!(7.5), json!(-7), json!(u64::MAX)] {
            assert_eq!(
                wrong(&|plan| plan["items"][6]["number"] = number.clone()),
                "items[6].number must be a whole number.",
                "{number}"
            );
        }
        assert_eq!(
            wrong(&|plan| plan["lanes"][0]["tasks"][1]["files"][0] = json!(3)),
            "lanes[0].tasks[1].files[0] must be a text."
        );
        assert_eq!(wrong(&|plan| plan["lanes"][0]["why"] = Value::Null), "lanes[0].why must be a text.");
        // Too small, or empty.
        assert_eq!(
            wrong(&|plan| plan["items"][6]["number"] = json!(0)),
            "items[6].number must be 1 or more."
        );
        assert_eq!(
            wrong(&|plan| plan["lanes"][0]["title"] = json!("  ")),
            "lanes[0].title must not be empty."
        );
        assert_eq!(
            wrong(&|plan| plan["lanes"][2]["tasks"] = json!([])),
            "lanes[2].tasks must not be empty."
        );
        assert_eq!(
            wrong(&|plan| plan["lanes"][0]["tasks"][0]["items"] = json!([])),
            "lanes[0].tasks[0].items must not be empty."
        );
        // Each wrong thing has its sentence, on its own line.
        let several = wrong(&|plan| {
            without(plan, "title");
            plan["lanes"][1]["tasks"][0]["size"] = json!("XL");
            plan["lanes"][1]["tasks"][1]["extra"] = json!(1);
        });
        assert_eq!(several.lines().count(), 3, "{several}");
        assert!(several.starts_with("title is needed: a text.\nlanes[1].tasks[0].size must be S, M or L.\n"));

        // `change_plan` reads the same, with `plan`.
        assert_eq!(conforming(ChiefTool::ChangePlan, &good), Err("plan is needed: a text.".to_string()));
        let mut change = good.clone();
        change["plan"] = json!("p1");
        assert_eq!(conforming(ChiefTool::ChangePlan, &change), Ok(()));
        change["lanes"][1]["tasks"][0]["size"] = json!("XL");
        assert_eq!(
            conforming(ChiefTool::ChangePlan, &change),
            Err("lanes[1].tasks[0].size must be S, M or L.".to_string())
        );
        // The three tools that name a plan.
        for tool in [ChiefTool::ReadPlan, ChiefTool::StartPlan, ChiefTool::StopPlan] {
            assert_eq!(conforming(tool, &json!({})), Err("plan is needed: a text.".to_string()));
            assert_eq!(conforming(tool, &json!({"plan": ""})), Err("plan must not be empty.".to_string()));
            assert_eq!(conforming(tool, &json!({"plan": "p1"})), Ok(()));
        }
        assert_eq!(conforming(ChiefTool::StopPlan, &json!({"plan": "p1", "lane": "l1"})), Ok(()));
        assert_eq!(
            conforming(ChiefTool::StartPlan, &json!({"plan": "p1", "lane": "l1"})),
            Err("lane is not a field here. The fields: plan.".to_string())
        );
    }

    // -------------------------------------------------------------- the check

    #[test]
    fn e3005_rule_1_each_limit() {
        let tasks = |count: usize| (1..=count as u32).map(|number| task(number, "docs", &[])).collect::<Vec<_>>();
        let lanes = |count: usize| {
            let lanes = tasks(count).into_iter().enumerate();
            plan(lanes.map(|(at, task)| lane(&format!("L{at}"), vec![task])).collect())
        };
        assert_eq!(checked(lanes(PLAN_LANES_MAX)).plan.lanes.len(), PLAN_LANES_MAX);
        assert_eq!(
            refused(lanes(PLAN_LANES_MAX + 1)),
            format!("A plan has at most {PLAN_LANES_MAX} lanes: this one has {}.", PLAN_LANES_MAX + 1)
        );

        // The tasks of the whole plan, in lanes that are no queue.
        let spread = |count: usize| {
            let tasks = tasks(count);
            let lanes = tasks.chunks(PLAN_TASKS_MAX / 4).enumerate();
            plan(lanes.map(|(at, tasks)| lane(&format!("L{at}"), tasks.to_vec())).collect())
        };
        let most = checked(spread(PLAN_TASKS_MAX)).plan;
        assert_eq!(most.lanes.iter().map(|lane| lane.tasks.len()).sum::<usize>(), PLAN_TASKS_MAX);
        assert_eq!(
            refused(spread(PLAN_TASKS_MAX + 1)),
            format!("A plan has at most {PLAN_TASKS_MAX} tasks: this one has {}.", PLAN_TASKS_MAX + 1)
        );

        // A queue; a lane that is none may hold more.
        let one = |count: usize, queue: bool| {
            let mut one = lane("Q", tasks(count));
            one.queue = queue;
            plan(vec![one])
        };
        assert_eq!(
            checked(one(PLAN_QUEUE_TASKS_MAX, true)).plan.lanes[0].tasks.len(),
            PLAN_QUEUE_TASKS_MAX
        );
        assert_eq!(
            refused(one(PLAN_QUEUE_TASKS_MAX + 1, true)),
            format!(
                "lanes[0].tasks: a queue has at most {PLAN_QUEUE_TASKS_MAX} tasks, and this one has {}.",
                PLAN_QUEUE_TASKS_MAX + 1
            )
        );
        checked(one(PLAN_QUEUE_TASKS_MAX + 1, false));

        // The encoded plan.
        let sized = |bytes: usize| {
            let mut sized = one(1, false);
            sized.lanes[0].tasks[0].prompt = "x".repeat(bytes);
            sized
        };
        let fits = checked(sized(PLAN_BYTES_MAX - 1_000)).plan;
        assert!(fits.encoded_len() <= PLAN_BYTES_MAX);
        let message = refused(sized(PLAN_BYTES_MAX));
        assert!(
            message.starts_with(&format!("A plan is at most {PLAN_BYTES_MAX} bytes: this one has ")),
            "{message}"
        );
        // What the check adds counts too: the plan as it is kept.
        let mut edge = sized(PLAN_BYTES_MAX);
        let over = edge.encoded_len() - PLAN_BYTES_MAX;
        edge.lanes[0].tasks[0].prompt.truncate(PLAN_BYTES_MAX - over);
        assert_eq!(edge.encoded_len(), PLAN_BYTES_MAX, "as it comes it fits");
        assert!(refused(edge).starts_with("A plan is at most"));
    }

    #[test]
    fn e3005_rule_2_each_item_has_its_number_and_each_task_item_one_task() {
        let two = || plan(vec![lane("A", vec![task(1, "docs", &[])]), lane("B", vec![task(4, "docs", &[])])]);
        let with = |change: &dyn Fn(&mut pb::Plan)| {
            let mut plan = two();
            change(&mut plan);
            refused(plan)
        };
        // A number, unique, from 1, and its words.
        assert_eq!(with(&|plan| plan.items[0].number = 0), "items[0].number must be 1 or more.");
        assert_eq!(
            with(&|plan| plan.items[1].number = 1),
            "items[1].number is 1, as items[0]: each item has its own number."
        );
        assert_eq!(
            with(&|plan| plan.items[1].said = " ".into()),
            "items[1].said is needed: the owner's own words."
        );
        assert_eq!(
            with(&|plan| plan.items[1].kind = 0),
            "items[1].kind must be task, idea, question_for_owner, question_to_chief or not_placed."
        );
        // The note of the three kinds that need one.
        for (kind, what) in [
            (pb::PlanItemKind::QuestionForOwner, "the question for the owner"),
            (pb::PlanItemKind::QuestionToChief, "your answer"),
            (pb::PlanItemKind::NotPlaced, "why it is not placed"),
        ] {
            assert_eq!(
                with(&|plan| plan.items.push(item(7, kind, ""))),
                format!("items[2].note is needed: {what}.")
            );
            let mut noted = two();
            noted.items.push(item(7, kind, "A note."));
            assert_eq!(checked(noted).plan.items[2].note, "A note.");
        }
        let mut idea = two();
        idea.items.push(item(7, pb::PlanItemKind::Idea, ""));
        checked(idea);

        // A task item in no task, and in two.
        assert_eq!(
            with(&|plan| plan.items.push(item(5, pb::PlanItemKind::Task, ""))),
            "item 5 is in no task."
        );
        assert_eq!(with(&|plan| drop(plan.lanes.pop())), "item 4 is in no task.");
        assert_eq!(
            with(&|plan| plan.lanes[1].tasks[0].items = vec![4, 1]),
            "item 1 is in two tasks: lanes[0].tasks[0] and lanes[1].tasks[0]. A task item is in exactly one."
        );
        assert_eq!(
            with(&|plan| {
                plan.lanes[1].tasks[0].items = vec![4, 1];
                plan.lanes[1].tasks.push(task(1, "docs", &[]));
            }),
            "item 1 is in 3 tasks: lanes[0].tasks[0], lanes[1].tasks[0], lanes[1].tasks[1]. A task item is in exactly one."
        );
        // A task of two items is fine.
        let mut joined = two();
        joined.lanes.pop();
        joined.lanes[0].tasks[0].items = vec![1, 4];
        assert_eq!(checked(joined).plan.lanes[0].tasks[0].items, [1, 4]);

        // An item of another kind is in no task; nor is one that the plan does not have.
        for (kind, what) in [
            (pb::PlanItemKind::Idea, "it is an idea"),
            (pb::PlanItemKind::QuestionForOwner, "it is a question for the owner"),
            (pb::PlanItemKind::QuestionToChief, "it is a question to you"),
            (pb::PlanItemKind::NotPlaced, "it is not placed"),
        ] {
            assert_eq!(
                with(&|plan| {
                    plan.items.push(item(7, kind, "A note."));
                    plan.lanes[1].tasks[0].items.push(7);
                }),
                format!("lanes[1].tasks[0].items names item 7: {what}, and only a task item is in a task.")
            );
        }
        assert_eq!(
            with(&|plan| plan.lanes[0].tasks[0].items.push(12)),
            "lanes[0].tasks[0].items names item 12: the plan has no such item."
        );
        // A task comes from an item, and a lane has a task.
        assert_eq!(
            with(&|plan| plan.lanes[0].tasks.push(pb::PlanTask {
                items: Vec::new(),
                ..task(9, "docs", &[])
            })),
            "lanes[0].tasks[1].items must not be empty: a task comes from what the owner said."
        );
        assert_eq!(
            with(&|plan| plan.lanes.push(lane("C", Vec::new()))),
            "lanes[2].tasks must not be empty: a lane has at least one task."
        );
    }

    #[test]
    fn e3005_rule_3_a_git_project_of_the_owner_and_agents_that_exist() {
        let one = || plan(vec![lane("A", vec![task(1, "docs", &[])])]);
        let with = |change: &dyn Fn(&mut pb::PlanLane)| {
            let mut plan = one();
            change(&mut plan.lanes[0]);
            refused(plan)
        };
        assert_eq!(
            with(&|lane| lane.project_id = "nowhere".into()),
            "lanes[0].project_id: No project nowhere. Call overview for the IDs."
        );
        // A project that is a plain folder.
        assert_eq!(
            with(&|lane| lane.project_id = "notes".into()),
            "lanes[0].project_id: Notes is a plain folder. A lane needs a git project: it gets a workspace and a PR."
        );
        assert_eq!(
            with(&|lane| lane.project_id = "chief".into()),
            "lanes[0].project_id is your own project: a lane works in a project of the owner."
        );
        assert_eq!(with(&|lane| lane.title = " ".into()), "lanes[0].title is needed: a text.");
        // Every agent named exists: of the lane, and of its review.
        assert_eq!(
            with(&|lane| lane.agent = "gemini".into()),
            "lanes[0].agent: no agent gemini. The agents: claude, codex, opencode."
        );
        assert_eq!(
            with(&|lane| lane.steps = vec![step(pb::PlanStepKind::OwnerTest, ""), step(pb::PlanStepKind::Review, "gemini")]),
            "lanes[0].steps[1].agent: no agent gemini. The agents: claude, codex, opencode."
        );
        assert_eq!(
            with(&|lane| lane.steps = vec![step(pb::PlanStepKind::OwnerTest, "codex")]),
            "lanes[0].steps[0].agent: only a review step has an agent."
        );
        assert_eq!(
            with(&|lane| lane.steps = vec![step(pb::PlanStepKind::Review, ""), step(pb::PlanStepKind::Review, "codex")]),
            "lanes[0].steps[1].kind: a lane has one step of each kind, and this is its second review."
        );
        assert_eq!(
            with(&|lane| lane.steps = vec![step(pb::PlanStepKind::Unspecified, "")]),
            "lanes[0].steps[0].kind must be review or owner_test."
        );
        // The agents that exist, and another git project.
        let mut named = one();
        named.lanes[0].agent = "codex".into();
        named.lanes[0].project_id = SITE.into();
        named.lanes[0].steps = vec![step(pb::PlanStepKind::Review, "claude")];
        let named = checked(named).plan;
        assert_eq!(
            (named.lanes[0].agent.as_str(), named.lanes[0].steps[0].agent.as_str()),
            ("codex", "claude")
        );
    }

    #[test]
    fn e3005_rule_4_after_names_another_lane_and_a_circle_is_refused() {
        let three = |a: &str, b: &str, c: &str| {
            plan(vec![
                after(lane("A", vec![task(1, "docs", &[])]), a),
                after(lane("B", vec![task(2, "docs", &[])]), b),
                after(lane("C", vec![task(3, "docs", &[])]), c),
            ])
        };
        // The key of Chief becomes the ID that the engine gave.
        let chain = checked(three("", "A", "B")).plan;
        let ids: Vec<&str> = chain.lanes.iter().map(|lane| lane.lane_id.as_str()).collect();
        assert_eq!(ids, ["id-2", "id-4", "id-6"]);
        let afters: Vec<&str> = chain.lanes.iter().map(|lane| lane.after_lane_id.as_str()).collect();
        assert_eq!(afters, ["", "id-2", "id-4"]);
        // A lane that comes later in the list may be named.
        assert_eq!(checked(three("C", "", "")).plan.lanes[0].after_lane_id, "id-6");

        assert_eq!(
            refused(three("", "D", "")),
            "lanes[1].after_lane_id names no lane of the plan: D. Give that lane this lane_id."
        );
        assert_eq!(refused(three("", "B", "")), "lanes[1].after_lane_id names its own lane.");
        // A circle of three lanes, and of two.
        assert_eq!(
            refused(three("C", "A", "B")),
            "The lanes wait for each other in a circle: \"Lane A\" is after \"Lane C\", \"Lane C\" is after \"Lane B\", \"Lane B\" is after \"Lane A\". One of them must start first."
        );
        assert_eq!(
            refused(three("", "C", "B")),
            "The lanes wait for each other in a circle: \"Lane B\" is after \"Lane C\", \"Lane C\" is after \"Lane B\". One of them must start first."
        );
        // Two lanes with one key.
        let mut twice = three("", "", "");
        twice.lanes[2].lane_id = "A".into();
        assert_eq!(
            refused(twice),
            "lanes[2].lane_id is the lane_id of lanes[0] too: each lane has its own."
        );
        // A lane needs no key.
        let mut bare = three("", "", "");
        bare.lanes.iter_mut().for_each(|lane| lane.lane_id.clear());
        assert_eq!(checked(bare).plan.lanes[2].lane_id, "id-6");

        // `waits_for_item` names a question for the owner.
        let waiting = |number: u32| {
            let mut waiting = three("", "", "");
            waiting.items.push(item(8, pb::PlanItemKind::QuestionToChief, "Yes."));
            waiting.items.push(item(9, pb::PlanItemKind::QuestionForOwner, "Which one?"));
            waiting.lanes[1].tasks[0].waits_for_item = number;
            waiting
        };
        assert_eq!(checked(waiting(9)).plan.lanes[1].tasks[0].waits_for_item, 9);
        for number in [8, 1, 12] {
            assert_eq!(
                refused(waiting(number)),
                format!("lanes[1].tasks[0].waits_for_item names item {number}, which is no question for the owner.")
            );
        }
    }

    #[test]
    fn e3005_rule_5_a_clash_orders_two_lanes_and_says_why() {
        let two = || {
            plan(vec![
                lane("A", vec![task(1, "docs", &["docs/a.md", "src/shared.rs"])]),
                lane("B", vec![task(2, "docs", &["src/b.rs"]), task(3, "docs", &["src/shared.rs"])]),
            ])
        };
        // The later one gets `after_lane_id` the earlier one, and `why`.
        let clash = checked(two());
        assert_eq!(clash.changes, ["Lane B after Lane A: both change src/shared.rs."]);
        let (a, b) = (&clash.plan.lanes[0], &clash.plan.lanes[1]);
        assert_eq!((a.after_lane_id.as_str(), a.why.as_str()), ("", ""));
        assert_eq!(
            (b.after_lane_id.as_str(), b.why.as_str()),
            (a.lane_id.as_str(), "Lane B after Lane A: both change src/shared.rs")
        );
        // A path is a path from the root of the project.
        let mut dotted = two();
        dotted.lanes[1].tasks[1].files = vec![" ./src/shared.rs".into()];
        assert_eq!(checked(dotted).changes, ["Lane B after Lane A: both change src/shared.rs."]);

        // No clash across two projects.
        let mut apart = two();
        apart.lanes[1].project_id = SITE.into();
        let apart = checked(apart);
        assert!(apart.changes.is_empty(), "{:?}", apart.changes);
        assert_eq!(apart.plan.lanes[1].after_lane_id, "");
        // No file in common, and a task with no file.
        let mut free = two();
        free.lanes[1].tasks[1].files = vec!["src/other.rs".into(), String::new()];
        free.lanes[0].tasks[0].files.push(String::new());
        assert!(checked(free).changes.is_empty());

        // One is after the other already, either way: Chief's order and his reason stay.
        for (first, then) in [(0, 1), (1, 0)] {
            let mut ordered = two();
            ordered.lanes[then].after_lane_id = ordered.lanes[first].lane_id.clone();
            ordered.lanes[then].why = "Chief's reason".into();
            let ordered = checked(ordered);
            assert!(ordered.changes.is_empty(), "{:?}", ordered.changes);
            assert_eq!(ordered.plan.lanes[then].after_lane_id, ordered.plan.lanes[first].lane_id);
            assert_eq!(ordered.plan.lanes[then].why, "Chief's reason");
        }

        // Three lanes with one file run one after the other.
        let shared = |key: &str, number: u32| lane(key, vec![task(number, "docs", &["src/shared.rs"])]);
        let three = checked(plan(vec![shared("A", 1), shared("B", 2), shared("C", 3)]));
        assert_eq!(
            three.changes,
            [
                "Lane B after Lane A: both change src/shared.rs.",
                "Lane C after Lane A: both change src/shared.rs.",
                "Lane C after Lane B: both change src/shared.rs.",
            ]
        );
        let afters: Vec<&str> = three.plan.lanes.iter().map(|lane| lane.after_lane_id.as_str()).collect();
        assert_eq!(afters, ["", "id-2", "id-4"]);
        assert_eq!(three.plan.lanes[2].why, "Lane C after Lane B: both change src/shared.rs");
        assert_eq!(three.plan.cost, "3 workspaces, 1 at once, 3 PRs. 3 tasks.");

        // A lane has one link. C is after B by Chief's word, and clashes
        // with A: B, the top of its chain, waits for A, so C still comes
        // after both.
        let chained = checked(plan(vec![
            shared("A", 1),
            lane("B", vec![task(2, "docs", &["src/b.rs"])]),
            after(shared("C", 3), "B"),
        ]));
        assert_eq!(
            chained.changes,
            ["Lane C after Lane A: both change src/shared.rs. \"Lane B\", which \"Lane C\" is after, now waits for \"Lane A\"."]
        );
        let afters: Vec<&str> = chained.plan.lanes.iter().map(|lane| lane.after_lane_id.as_str()).collect();
        assert_eq!(afters, ["", "id-2", "id-4"]);
        assert_eq!(chained.plan.lanes[1].why, "Lane C after Lane A: both change src/shared.rs");
    }

    #[test]
    fn e3005_rule_6_the_review_and_the_owners_test() {
        use pb::PlanStepKind::{OwnerTest, Review};
        let risky = |number: u32, kind: &str| pb::PlanTask {
            high_risk: true,
            ..task(number, kind, &[])
        };
        // A step added for high risk.
        let reviewed = checked(plan(vec![lane("A", vec![task(1, "docs", &[]), risky(2, "test")])]));
        assert_eq!(step_kinds(&reviewed.plan.lanes[0]), [Review]);
        assert_eq!(reviewed.changes, ["\"Lane A\" got a review step: it has a task of high risk."]);
        // The owner's test added: one for each of the four kinds that he can see.
        for kind in SEEN_KINDS {
            let seen = checked(plan(vec![lane("A", vec![task(1, "docs", &[]), task(2, kind, &[])])]));
            assert_eq!(step_kinds(&seen.plan.lanes[0]), [OwnerTest], "{kind}");
            assert_eq!(
                seen.changes,
                ["\"Lane A\" got a step where the owner tests: it has a task that he can see."],
                "{kind}"
            );
        }
        // And not added: nothing to see, or the lane has one.
        let unseen = checked(plan(vec![lane(
            "A",
            vec![task(1, "test", &[]), task(2, "docs", &[]), task(3, "research", &[])],
        )]));
        assert!(unseen.plan.lanes[0].steps.is_empty() && unseen.changes.is_empty());
        let mut has = plan(vec![lane("A", vec![risky(1, "feature")])]);
        has.lanes[0].steps = vec![step(Review, "codex"), step(OwnerTest, "")];
        let has = checked(has);
        assert!(has.changes.is_empty(), "{:?}", has.changes);
        assert_eq!(
            has.plan.lanes[0].steps,
            [step(Review, "codex"), step(OwnerTest, "")].map(|step| pb::PlanStep {
                state: pb::PlanStepState::Waiting as i32,
                ..step
            })
        );

        // Both added, in their order, each lane for itself.
        let both = checked(plan(vec![lane("A", vec![risky(1, "bug")]), lane("B", vec![task(2, "docs", &[])])]));
        assert_eq!(step_kinds(&both.plan.lanes[0]), [Review, OwnerTest]);
        assert!(both.plan.lanes[1].steps.is_empty());
        assert_eq!(
            both.changes,
            [
                "\"Lane A\" got a review step: it has a task of high risk.",
                "\"Lane A\" got a step where the owner tests: it has a task that he can see.",
            ]
        );
        // The order of the steps: the review, then the owner's test.
        let mut turned = plan(vec![lane("A", vec![task(1, "docs", &[])])]);
        turned.lanes[0].steps = vec![step(OwnerTest, ""), step(Review, "codex")];
        let turned = checked(turned);
        assert_eq!(step_kinds(&turned.plan.lanes[0]), [Review, OwnerTest]);
        assert_eq!(turned.plan.lanes[0].steps[0].agent, "codex");
        assert_eq!(
            turned.changes,
            ["The steps of \"Lane A\" are in their order now: the review, then the owner's test."]
        );
        // A review that is added comes before the test that Chief wrote.
        let mut added = plan(vec![lane("A", vec![risky(1, "docs")])]);
        added.lanes[0].steps = vec![step(OwnerTest, "")];
        let added = checked(added);
        assert_eq!(step_kinds(&added.plan.lanes[0]), [Review, OwnerTest]);
        assert_eq!(added.changes, ["\"Lane A\" got a review step: it has a task of high risk."]);
    }

    #[test]
    fn e3005_rule_7_the_ids_and_every_state_waiting() {
        let mut proposed = plan(vec![
            lane("A", vec![task(1, "bug", &[]), task(2, "docs", &[])]),
            after(lane("B", vec![task(3, "docs", &[])]), "A"),
        ]);
        // What Chief cannot set comes as nothing, whatever the plan holds.
        proposed.plan_id = "mine".into();
        proposed.state = pb::PlanState::Running as i32;
        proposed.cost = "free".into();
        proposed.started_ms = 7;
        proposed.items[0].answer = "yes".into();
        proposed.items[0].idea_id = "idea".into();
        proposed.lanes[0].state = pb::PlanLaneState::Merged as i32;
        proposed.lanes[0].workspace_id = "w".into();
        proposed.lanes[0].chat_id = "c".into();
        proposed.lanes[0].pull_request_url = "https://example.com/1".into();
        proposed.lanes[0].problem = "p".into();
        proposed.lanes[0].waits = "w".into();
        proposed.lanes[0].tasks[0].task_id = "mine".into();
        proposed.lanes[0].tasks[0].state = pb::PlanTaskState::Done as i32;
        proposed.lanes[0].tasks[0].problem = "p".into();
        proposed.lanes[0].steps = vec![pb::PlanStep {
            state: pb::PlanStepState::Done as i32,
            note: "n".into(),
            chat_id: "c".into(),
            item_id: "i".into(),
            rounds: 2,
            ..step(pb::PlanStepKind::OwnerTest, "")
        }];
        let made = checked(proposed).plan;
        // The plan, then each lane and after it its tasks.
        assert_eq!(made.plan_id, "id-1");
        let ids = |lane: &pb::PlanLane| {
            let tasks: Vec<String> = lane.tasks.iter().map(|task| task.task_id.clone()).collect();
            (lane.lane_id.clone(), tasks)
        };
        assert_eq!(
            ids(&made.lanes[0]),
            ("id-2".to_string(), vec!["id-3".to_string(), "id-4".to_string()])
        );
        assert_eq!(ids(&made.lanes[1]), ("id-5".to_string(), vec!["id-6".to_string()]));
        assert_eq!(made.lanes[1].after_lane_id, "id-2");
        assert_eq!((made.state(), made.thread_id.as_str()), (pb::PlanState::Proposed, "thread"));
        assert_eq!(
            (made.created_ms, made.changed_ms, made.started_ms, made.ended_ms),
            (1_000, 1_000, 0, 0)
        );
        assert_eq!((made.items[0].answer.as_str(), made.items[0].idea_id.as_str()), ("", ""));
        for lane in &made.lanes {
            assert_eq!(lane.state(), pb::PlanLaneState::Waiting);
            assert_eq!(
                [
                    &lane.workspace_id,
                    &lane.chat_id,
                    &lane.pull_request_url,
                    &lane.problem,
                    &lane.waits
                ],
                [""; 5]
            );
            for task in &lane.tasks {
                assert_eq!((task.state(), task.problem.as_str()), (pb::PlanTaskState::Waiting, ""));
            }
        }
        assert_eq!(
            made.lanes[0].steps,
            [pb::PlanStep {
                state: pb::PlanStepState::Waiting as i32,
                ..step(pb::PlanStepKind::OwnerTest, "")
            }]
        );
        assert_eq!(made.cost, "2 workspaces, 1 at once, 2 PRs. 3 tasks.");
        // The check makes no ID: with none left it fails, and it is no fault of the plan.
        let none = check(
            plan(vec![lane("A", vec![task(1, "docs", &[])])]),
            None,
            &host(),
            &mut ids_of(2),
            1_000,
        );
        assert_eq!(none.expect_err("no ID").code, ErrorCode::Internal);
    }

    /// The first `count` IDs of `ids`.
    fn ids_of(count: usize) -> impl Iterator<Item = String> {
        ids().take(count)
    }

    #[test]
    fn e3005_rule_8_the_cost_line_with_each_part_present_and_absent() {
        let single = |number: u32| lane(&format!("L{number}"), vec![task(number, "docs", &[])]);
        // No lane: no part at all.
        let mut none = plan(Vec::new());
        none.items.push(item(7, pb::PlanItemKind::Idea, ""));
        assert_eq!(checked(none).plan.cost, "");
        // One of each: no "s", and nothing waits.
        assert_eq!(checked(plan(vec![single(1)])).plan.cost, "1 workspace, 1 at once, 1 PR. 1 task.");
        // Never more at once than the engine runs.
        let wide = checked(plan((1..=5).map(single).collect())).plan;
        assert_eq!(wide.cost, format!("5 workspaces, {PLAN_LANES_AT_ONCE} at once, 5 PRs. 5 tasks."));
        // Lanes that are one after the other do not run at once: here 2
        // and 3 both wait for 1, and then run side by side.
        let tree = checked(plan(vec![single(1), after(single(2), "L1"), after(single(3), "L1")])).plan;
        assert_eq!(tree.cost, "3 workspaces, 2 at once, 3 PRs. 3 tasks.");
        let chain = checked(plan(vec![single(1), after(single(2), "L1"), after(single(3), "L2")])).plan;
        assert_eq!(chain.cost, "3 workspaces, 1 at once, 3 PRs. 3 tasks.");

        // The tasks that wait for an answer of the owner.
        let mut asked = plan(vec![lane(
            "A",
            vec![task(1, "docs", &[]), task(2, "docs", &[]), task(3, "docs", &[])],
        )]);
        asked.items.push(item(9, pb::PlanItemKind::QuestionForOwner, "Which one?"));
        asked.lanes[0].tasks[0].waits_for_item = 9;
        let mut one = checked(asked.clone()).plan;
        assert_eq!(one.cost, "1 workspace, 1 at once, 1 PR. 3 tasks. 1 waits for your answer.");
        asked.lanes[0].tasks[2].waits_for_item = 9;
        let mut two = checked(asked).plan;
        assert_eq!(two.cost, "1 workspace, 1 at once, 1 PR. 3 tasks. 2 wait for your answer.");
        // Once he answered, none waits.
        two.items[3].answer = "The first.".into();
        assert_eq!(cost(&two), "1 workspace, 1 at once, 1 PR. 3 tasks.");
        // A dropped task does not count, and neither does a dropped lane.
        one.lanes[0].tasks[0].state = pb::PlanTaskState::Dropped as i32;
        assert_eq!(cost(&one), "1 workspace, 1 at once, 1 PR. 2 tasks.");
        one.lanes[0].state = pb::PlanLaneState::Dropped as i32;
        assert_eq!(cost(&one), "");
    }

    // ------------------------------------------------- the example of 93.8

    #[test]
    fn e3005_the_ten_things_give_three_lanes_and_their_cost() {
        let Checked { plan, changes } = checked(ten_things());
        assert_eq!(plan.title, "Ten things from the walk");
        assert_eq!(plan.items.len(), 10);
        let kinds: Vec<&str> = plan.items.iter().map(|item| item_word(item.kind())).collect();
        assert_eq!(
            kinds,
            [
                "task",
                "task",
                "task",
                "task",
                "task",
                "task",
                "idea",
                "question_to_chief",
                "question_for_owner",
                "task"
            ]
        );
        // Three lanes, side by side.
        assert_eq!(plan.lanes.len(), 3);
        assert!(
            plan.lanes
                .iter()
                .all(|lane| lane.after_lane_id.is_empty() && lane.project_id == BASTION)
        );
        assert_eq!(lane_states(&plan), [pb::PlanLaneState::Waiting; 3]);
        // Queue A with four tasks: 1, 2, 3 and 10, and 2 waits for the answer to 9.
        let queue = &plan.lanes[0];
        assert!(queue.queue && !plan.lanes[1].queue && !plan.lanes[2].queue);
        let numbers = |lane: &pb::PlanLane| lane.tasks.iter().map(|task| task.items.clone()).collect::<Vec<_>>();
        assert_eq!(numbers(queue), [[1], [2], [3], [10]]);
        let waits: Vec<u32> = queue.tasks.iter().map(|task| task.waits_for_item).collect();
        assert_eq!(waits, [0, 9, 0, 0]);
        // 5 after 4 in lane B, and the plan says why.
        assert_eq!(numbers(&plan.lanes[1]), [[4], [5]]);
        assert_eq!(plan.lanes[1].why, "5 after 4: both change the screen of one idea");
        // A review on lane C, by Codex, before the owner's test.
        let risky = &plan.lanes[2];
        assert_eq!(numbers(risky), [[6]]);
        assert!(risky.tasks[0].high_risk && risky.tasks[0].size == "L");
        assert_eq!(step_kinds(risky), [pb::PlanStepKind::Review, pb::PlanStepKind::OwnerTest]);
        assert_eq!(risky.steps[0].agent, "codex");
        // The owner tests each lane: Chief left that to the check.
        assert_eq!(step_kinds(queue), [pb::PlanStepKind::OwnerTest]);
        assert_eq!(step_kinds(&plan.lanes[1]), [pb::PlanStepKind::OwnerTest]);
        assert_eq!(
            changes,
            [
                "\"Small fixes: Settings, the Run button, Talks\" got a step where the owner tests: it has a task that he can see.",
                "\"An idea starts a workspace and shows where it is\" got a step where the owner tests: it has a task that he can see.",
                "\"Share from Instagram into an idea\" got a step where the owner tests: it has a task that he can see.",
            ]
        );
        // The cost line.
        assert_eq!(plan.cost, "3 workspaces, 3 at once, 3 PRs. 7 tasks. 1 waits for your answer.");
        // What `read_plan` answers for it, and what `propose_plan` answered.
        assert_eq!(plan_text(&plan, &host()), TEN_THINGS_TEXT);
        assert_eq!(proposed_text(&Checked { plan, changes }), TEN_THINGS_PROPOSED);
    }

    /// The answer of `propose_plan` for the ten things, with the IDs of `ids`.
    const TEN_THINGS_PROPOSED: &str = r#"Proposed: plan id-1, "Ten things from the walk".
cost: 3 workspaces, 3 at once, 3 PRs. 7 tasks. 1 waits for your answer.

The check changed:
- "Small fixes: Settings, the Run button, Talks" got a step where the owner tests: it has a task that he can see.
- "An idea starts a workspace and shows where it is" got a step where the owner tests: it has a task that he can see.
- "Share from Instagram into an idea" got a step where the owner tests: it has a task that he can see.

The owner has not answered 9: he answers on the plan, in the app.
Nothing runs before the owner's yes. Tell him what the plan holds and wait: he starts it in the app, or he says yes here and you call start_plan. read_plan prints the plan with the IDs of its lanes and its tasks."#;

    #[test]
    fn e3005_the_answer_of_a_change_says_what_comes_next() {
        // Nothing changed by the check, nothing asked: a short answer.
        let plain = checked(plan(vec![lane("A", vec![task(1, "docs", &[])])]));
        assert_eq!(
            changed_text(&plain),
            "Changed: plan id-1, \"A plan\".\ncost: 1 workspace, 1 at once, 1 PR. 1 task.\n\nThe check changed nothing.\n\nThe owner has not seen this version. Tell him what changed and wait for his yes."
        );
        // A plan that runs, with two questions that the owner did not answer and one that he did.
        let mut asked = plan(vec![lane("A", vec![task(1, "docs", &[])])]);
        for number in [7, 8, 9] {
            asked.items.push(item(number, pb::PlanItemKind::QuestionForOwner, "Which one?"));
        }
        let mut asked = checked(asked);
        asked.plan.state = pb::PlanState::Running as i32;
        asked.plan.items[2].answer = "The first.".into();
        let text = changed_text(&asked);
        assert!(
            text.ends_with("\n\nThe owner has not answered 7 and 9: he answers on the plan, in the app.\nThe lanes that did not start wait for the owner's yes to this version. Show him the change and wait."),
            "{text}"
        );
        // A plan with no lane has no cost line.
        let mut bare = plan(Vec::new());
        bare.items.push(item(7, pb::PlanItemKind::Idea, ""));
        assert!(proposed_text(&checked(bare)).starts_with("Proposed: plan id-1, \"A plan\".\n\nThe check changed nothing.\n\n"));
    }

    /// The answer of `read_plan` for the ten things, with the IDs of `ids`.
    const TEN_THINGS_TEXT: &str = r#"Plan: Ten things from the walk
  plan: id-1 · state: proposed
  cost: 3 workspaces, 3 at once, 3 PRs. 7 tasks. 1 waits for your answer.

Items:
  1 · task · "In Settings it says Recieve, fix that"
  2 · task · "The orange of the Run button is too bright"
  3 · task · "The Voice row in the Settings sidebar has the wrong icon"
  4 · task · "A button in an idea that starts a workspace"
  5 · task · "And a badge of where each idea is"
  6 · task · "Share from Instagram straight into an idea"
  7 · idea · "Maybe one day Bastion in the car"
  8 · question_to_chief · "Is the phone PR green?"
      note: "Yes: every check of the phone PR passed."
  9 · question_for_owner · "Make the accent darker"
      note: "The accent of the Mac app, or the orange of 2?"
      answer: none yet
  10 · task · "The Talks page says No talk yet, make it No talks yet"

Lane: Small fixes: Settings, the Run button, Talks
  lane_id: id-2 · state: waiting
  project_id: 5a1f2c3d-4b5e-4f60-8a7b-9c0d1e2f3a4b (Bastion)
  queue: true
  tasks:
  - title: Fix "Recieve"
    task_id: id-3 · state: waiting
    items: 1 · kind: copy · size: S · high_risk: false
    files: apple/MacApp/Sources/BastionApp/Settings/SettingsStrings.swift
    prompt: "In the Settings window of the Mac app a label says \"Recieve\". Make it \"Receive\", there and wherever else the app says it. Done: no \"Recieve\" is left in apple/."
  - title: Run button orange
    task_id: id-4 · state: waiting
    items: 2 · kind: style · size: S · high_risk: false
    waits_for_item: 9
    files: apple/BastionKit/Sources/BastionKit/Design/Colors.swift
    prompt: "The orange of the Run button is too bright. Make it darker, as the owner's answer says. Done: the button uses the new color in light and in dark mode."
  - title: Voice icon, Settings
    task_id: id-5 · state: waiting
    items: 3 · kind: style · size: S · high_risk: false
    files: apple/MacApp/Sources/BastionApp/Settings/SettingsSidebar.swift
    prompt: "The Voice row of the Settings sidebar shows the wrong icon. Give it a microphone, in the style of the other rows. Done: the row shows it."
  - title: "No talks yet"
    task_id: id-6 · state: waiting
    items: 10 · kind: copy · size: S · high_risk: false
    files: apple/MacApp/Sources/BastionApp/Talks/TalksPage.swift
    prompt: "The empty Talks page says \"No talk yet\". Make it \"No talks yet\". Done: the page says it, and so does its test."
  steps: owner_test (waiting)

Lane: An idea starts a workspace and shows where it is
  lane_id: id-7 · state: waiting
  project_id: 5a1f2c3d-4b5e-4f60-8a7b-9c0d1e2f3a4b (Bastion)
  why: 5 after 4: both change the screen of one idea
  tasks:
  - title: Start a workspace
    task_id: id-8 · state: waiting
    items: 4 · kind: feature · size: M · high_risk: false
    files: apple/MacApp/Sources/BastionApp/Ideas/IdeaView.swift, engine/work/src/ideas.rs
    prompt: "Add a button to the screen of one idea that starts a workspace with the idea as its first prompt (docs/TODO.md 88). Done: a click makes the workspace, and the idea remembers it."
  - title: Badge of an idea
    task_id: id-9 · state: waiting
    items: 5 · kind: feature · size: M · high_risk: false
    files: apple/MacApp/Sources/BastionApp/Ideas/IdeaView.swift, apple/BastionKit/Sources/BastionKit/Ideas/IdeaBadge.swift
    prompt: "Show a badge on each idea that says where it is: new, in a workspace, merged (docs/TODO.md 88.3). Done: the list and the screen of one idea show it."
  steps: owner_test (waiting)

Lane: Share from Instagram into an idea
  lane_id: id-10 · state: waiting
  project_id: 5a1f2c3d-4b5e-4f60-8a7b-9c0d1e2f3a4b (Bastion)
  tasks:
  - title: Share into an idea
    task_id: id-11 · state: waiting
    items: 6 · kind: feature · size: L · high_risk: true
    files: apple/PhoneApp/ShareExtension/ShareViewController.swift, apple/BastionKit/Sources/BastionKit/Connection/HostToken.swift
    prompt: "A share extension of the iPhone app that takes a post of Instagram and saves it as an idea on the host (docs/TODO.md 89). It uses the token of the host: keep it in the keychain group of the app. Done: a share from Instagram shows up in Ideas."
  steps: review by codex (waiting), owner_test (waiting)"#;

    #[test]
    fn e3005_the_text_of_a_plan_shows_what_runs_and_what_waits() {
        let mut plan = checked(ten_things()).plan;
        plan.state = pb::PlanState::Running as i32;
        plan.items[6].idea_id = "idea-7".into();
        plan.items[8].answer = "The \"Run\" button.".into();
        let queue = &mut plan.lanes[0];
        queue.state = pb::PlanLaneState::NeedsYou as i32;
        queue.agent = "codex".into();
        queue.model = "gpt-5".into();
        queue.effort = "high".into();
        queue.workspace_id = "w-1".into();
        queue.chat_id = "c-1".into();
        queue.waits = "waits for your answer to 9".into();
        queue.tasks[0].state = pb::PlanTaskState::Done as i32;
        queue.tasks[0].prompt = "Two\nlines.".into();
        queue.tasks[0].files.clear();
        let risky = &mut plan.lanes[2];
        risky.state = pb::PlanLaneState::Failed as i32;
        risky.after_lane_id = "id-7".into();
        risky.problem = "the review rounds ran out".into();
        risky.pull_request_url = "https://example.com/pull/7".into();
        risky.tasks[0].state = pb::PlanTaskState::Failed as i32;
        risky.tasks[0].problem = "it was interrupted".into();
        risky.steps[0].state = pb::PlanStepState::Failed as i32;
        risky.steps[0].rounds = 3;
        risky.steps[0].note = "The token is logged.".into();
        risky.steps[1].state = pb::PlanStepState::Off as i32;
        risky.project_id = "gone".into();
        let text = plan_text(&plan, &host());
        for line in [
            "  plan: id-1 · state: running",
            "  The owner has not said yes to this version: the lanes that did not start wait for it.",
            "      saved to Ideas: idea-7",
            "      answer: \"The \\\"Run\\\" button.\"",
            "  lane_id: id-2 · state: needs_you",
            "  agent: codex",
            "  model: gpt-5",
            "  effort: high",
            "  waits: waits for your answer to 9",
            "  workspace_id: w-1",
            "  chat_id: c-1",
            "    task_id: id-3 · state: done",
            "    files: none",
            "    prompt: \"Two\\nlines.\"",
            "  lane_id: id-10 · state: failed",
            "  project_id: gone",
            "  after_lane_id: id-7 (An idea starts a workspace and shows where it is)",
            "  problem: the review rounds ran out",
            "  pull_request_url: https://example.com/pull/7",
            "    task_id: id-11 · state: failed",
            "    problem: it was interrupted",
            "  steps: review by codex (failed, round 3), owner_test (off)",
            "  note of review: The token is logged.",
        ] {
            assert!(text.lines().any(|found| found == line), "{line}\n{text}");
        }
        // A lane with no step says so.
        plan.lanes[1].steps.clear();
        assert!(plan_text(&plan, &host()).contains("\n  steps: none\n"));
        // Once the owner said yes to this version, nothing waits for it.
        plan.started_ms = plan.changed_ms;
        assert!(!plan_text(&plan, &host()).contains("has not said yes"));
    }

    // ------------------------------------------------- a change by Chief

    #[test]
    fn e3005_a_change_keeps_what_the_owner_did_by_hand() {
        use pb::PlanStepState::{Off, Waiting};
        // Lane A: task 1 of high risk, task 2. Lane B: task 3 waits for the answer to 9.
        let mut first = plan(vec![
            lane("A", vec![task(1, "feature", &[]), task(2, "copy", &[])]),
            lane("B", vec![task(3, "docs", &[])]),
        ]);
        first.lanes[0].tasks[0].high_risk = true;
        first.lanes[1].tasks[0].waits_for_item = 9;
        first.items.push(item(7, pb::PlanItemKind::Idea, ""));
        first.items.push(item(9, pb::PlanItemKind::QuestionForOwner, "Which one?"));
        let mut before = checked(first.clone()).plan;
        assert_eq!(before.cost, "2 workspaces, 2 at once, 2 PRs. 3 tasks. 1 waits for your answer.");
        // By hand: the review of A is off, task 2 is dropped, 9 has its answer.
        let switch = pb::PlanStepSwitch {
            lane_id: "id-2".into(),
            kind: pb::PlanStepKind::Review as i32,
            on: false,
        };
        switch_step(&mut before, &switch).expect("switched");
        drop_task(&mut before, "id-4").expect("dropped");
        let answer = pb::PlanAnswer {
            number: 9,
            answer: "The first.".into(),
        };
        answer_item(&mut before, &answer).expect("answered");

        // Chief sends the plan again with a new title and one more task, and
        // lane A with its `lane_id` and the `task_id` of its tasks.
        let mut again = first.clone();
        again.title = "A plan, changed".into();
        again.lanes[0].lane_id = "id-2".into();
        again.lanes[0].tasks[0].task_id = "id-3".into();
        again.lanes[0].tasks[1].task_id = "id-4".into();
        again.items.push(item(10, pb::PlanItemKind::Task, ""));
        again.lanes[1].tasks.push(task(10, "docs", &[]));
        let Checked { plan: kept, changes } = changed(again, &before).expect("checked");
        assert_eq!(changes, Vec::<String>::new());
        assert_eq!((kept.plan_id.as_str(), kept.thread_id.as_str()), ("id-1", "thread"));
        assert_eq!((kept.title.as_str(), kept.state()), ("A plan, changed", pb::PlanState::Proposed));
        assert_eq!((kept.created_ms, kept.changed_ms), (1_000, 2_000));
        // Lane A is the lane that it was.
        let a = &kept.lanes[0];
        let task_ids: Vec<&str> = a.tasks.iter().map(|task| task.task_id.as_str()).collect();
        assert_eq!((a.lane_id.as_str(), task_ids), ("id-2", vec!["id-3", "id-4"]));
        assert_eq!(
            a.tasks.iter().map(pb::PlanTask::state).collect::<Vec<_>>(),
            [pb::PlanTaskState::Waiting, pb::PlanTaskState::Dropped]
        );
        assert_eq!(
            a.steps.iter().map(|step| (step.kind(), step.state())).collect::<Vec<_>>(),
            [(pb::PlanStepKind::Review, Off), (pb::PlanStepKind::OwnerTest, Waiting)]
        );
        // Lane B came with Chief's key: a new lane, with new IDs.
        let b = &kept.lanes[1];
        let task_ids: Vec<&str> = b.tasks.iter().map(|task| task.task_id.as_str()).collect();
        assert_eq!((b.lane_id.as_str(), task_ids), ("new-1", vec!["new-2", "new-3"]));
        // The answer to a question that did not change stays, and the cost follows.
        assert_eq!(kept.items[4].answer, "The first.");
        assert_eq!(kept.cost, "2 workspaces, 2 at once, 2 PRs. 3 tasks.");

        // The same plan with no ID: nothing of lane A is kept, and the answer says so.
        let Checked { plan: fresh, changes } = changed(first.clone(), &before).expect("checked");
        assert_eq!(fresh.plan_id, "id-1");
        assert_eq!(fresh.lanes[0].lane_id, "new-1");
        assert!(fresh.lanes[0].tasks.iter().all(|task| task.state() == pb::PlanTaskState::Waiting));
        assert!(fresh.lanes[0].steps.iter().all(|step| step.state() == Waiting));
        assert_eq!(
            changes,
            [
                "\"Lane A\" got a review step: it has a task of high risk.",
                "\"Lane A\" got a step where the owner tests: it has a task that he can see.",
                "What the owner did by hand in \"Lane A\" is not kept: he switched off the review, and no lane came with its lane_id; he dropped the task \"Task 2\", and item 2 is in a task again.",
            ]
        );
        // A task that stays out is not said to come back: its item is not placed now.
        let mut out = first.clone();
        out.lanes[0].lane_id = "id-2".into();
        out.lanes[0].tasks.pop();
        out.items[1] = item(2, pb::PlanItemKind::NotPlaced, "The owner dropped it.");
        let Checked { plan: out, changes } = changed(out, &before).expect("checked");
        assert_eq!(changes, Vec::<String>::new());
        assert_eq!(out.lanes[0].steps[0].state(), Off, "the lane came with its ID");
        assert_eq!(out.lanes[0].tasks.len(), 1);

        // A question that changed has no answer any more.
        let mut asked = first.clone();
        asked.items[4].note = "Which of the two?".into();
        let Checked { plan: asked, changes } = changed(asked, &before).expect("checked");
        assert_eq!(asked.items[4].answer, "");
        assert!(
            changes.contains(&"The owner's answer to 9 is not kept: its question changed or is gone.".to_string()),
            "{changes:?}"
        );
        assert_eq!(asked.cost, "2 workspaces, 2 at once, 2 PRs. 3 tasks. 1 waits for your answer.");

        // A lane whose every task was dropped stays dropped, and a lane after it does not wait for it.
        let mut gone = before.clone();
        drop_task(&mut gone, "id-3").expect("dropped");
        assert_eq!(gone.lanes[0].state(), pb::PlanLaneState::Dropped);
        let mut back = sent(&gone);
        back.lanes[1].after_lane_id = "id-2".into();
        let back = changed(back, &gone).expect("checked").plan;
        assert_eq!(lane_states(&back), [pb::PlanLaneState::Dropped, pb::PlanLaneState::Waiting]);
        assert_eq!((back.lanes[1].after_lane_id.as_str(), back.lanes[1].why.as_str()), ("", ""));
        assert_eq!(back.lanes[0].steps.len(), 2, "a dropped lane gets no new step");
        assert_eq!(back.cost, "1 workspace, 1 at once, 1 PR. 1 task.");
    }

    #[test]
    fn e3005_a_running_plan_changes_only_where_it_waits() {
        let first = plan(vec![
            lane("A", vec![task(1, "bug", &["src/a.rs"])]),
            lane("B", vec![task(2, "docs", &["src/b.rs"])]),
        ]);
        let mut before = checked(first).plan;
        before.state = pb::PlanState::Running as i32;
        before.started_ms = 1_500;
        before.items.push(pb::PlanItem {
            idea_id: "idea-7".into(),
            ..item(7, pb::PlanItemKind::Idea, "")
        });
        let running = &mut before.lanes[0];
        running.state = pb::PlanLaneState::Running as i32;
        running.workspace_id = "w-a".into();
        running.chat_id = "c-a".into();
        running.tasks[0].state = pb::PlanTaskState::Running as i32;
        let must = "\"Lane A\" is running and must come back as it is. Only a lane that waits can change or be left out. read_plan prints the plan.";

        // Only the lane that waits changes: a new prompt, a second task, a step.
        let mut came = sent(&before);
        came.title = "Changed while it runs".into();
        came.items.push(item(3, pb::PlanItemKind::Task, ""));
        came.lanes[1].tasks[0].prompt = "Do 2, and say how.".into();
        came.lanes[1].tasks.push(task(3, "style", &[]));
        let Checked { plan: after, changes } = changed(came, &before).expect("checked");
        assert_eq!(
            changes,
            ["\"Lane B\" got a step where the owner tests: it has a task that he can see."]
        );
        assert_eq!(after.lanes[0], before.lanes[0], "the lane that runs is as it is stored");
        assert_eq!((after.state(), after.started_ms), (pb::PlanState::Running, 1_500));
        assert!(approved(&before) && !approved(&after), "the owner's yes was for the version before");
        assert_eq!((after.title.as_str(), after.changed_ms), ("Changed while it runs", 2_000));
        let b = &after.lanes[1];
        assert_eq!((b.lane_id.as_str(), b.state()), ("id-4", pb::PlanLaneState::Waiting));
        assert_eq!(b.tasks[0].prompt, "Do 2, and say how.");
        let task_ids: Vec<&str> = b.tasks.iter().map(|task| task.task_id.as_str()).collect();
        assert_eq!(task_ids, ["id-5", "new-1"]);
        assert_eq!(after.items[2].idea_id, "idea-7", "the idea that was saved at the start");

        // The lane that runs must come back as it is: every field that Chief writes.
        type Touch = dyn Fn(&mut pb::PlanLane);
        let changes: [(&str, &Touch); 9] = [
            ("title", &|lane| lane.title = "Lane A, better".into()),
            ("project_id", &|lane| lane.project_id = SITE.into()),
            ("queue", &|lane| lane.queue = true),
            ("agent", &|lane| lane.agent = "codex".into()),
            ("tasks", &|lane| lane.tasks.clear()),
            ("steps", &|lane| lane.steps.clear()),
            ("tasks[0].prompt", &|lane| lane.tasks[0].prompt.push('!')),
            ("tasks[0].files", &|lane| lane.tasks[0].files.clear()),
            ("tasks[0].task_id", &|lane| lane.tasks[0].task_id = "other".into()),
        ];
        for (field, change) in changes {
            let mut came = sent(&before);
            change(&mut came.lanes[0]);
            assert_eq!(
                changed(came, &before).expect_err(field),
                format!("lanes[0].{field} is not as the plan has it: {must}")
            );
        }
        // A task may come with no `task_id`.
        let mut bare = sent(&before);
        bare.lanes[0].tasks[0].task_id.clear();
        assert_eq!(changed(bare, &before).expect("checked").plan.lanes[0], before.lanes[0]);
        // It cannot be left out, with or without its tasks.
        let mut without = sent(&before);
        without.lanes.remove(0);
        assert_eq!(
            changed(without, &before).expect_err("left out"),
            format!("No lane has the lane_id id-2: {must}")
        );

        // The lane that waits can be left out: its item goes somewhere else.
        let mut left = sent(&before);
        left.lanes.pop();
        left.items[1] = item(2, pb::PlanItemKind::NotPlaced, "Not now.");
        let left = changed(left, &before).expect("checked").plan;
        assert_eq!(left.lanes, std::slice::from_ref(&before.lanes[0]));
        assert_eq!(left.cost, "1 workspace, 1 at once, 1 PR. 1 task.");

        // A lane is added. It clashes with the lane that runs, which cannot
        // wait: the new one does, wherever it is in the list.
        for at in [0, 2] {
            let mut more = sent(&before);
            more.items.push(item(3, pb::PlanItemKind::Task, ""));
            more.lanes.insert(at, lane("C", vec![task(3, "docs", &["src/a.rs"])]));
            let Checked { plan: more, changes } = changed(more, &before).expect("checked");
            assert_eq!(changes, ["Lane C after Lane A: both change src/a.rs."], "{at}");
            let added = &more.lanes[at];
            assert_eq!((added.lane_id.as_str(), added.after_lane_id.as_str()), ("new-1", "id-2"));
            assert_eq!(added.state(), pb::PlanLaneState::Waiting);
            assert!(more.lanes.contains(&before.lanes[0]));
        }
        // A lane that ended clashes with nothing: its work is merged, or will never be.
        for state in [pb::PlanLaneState::Merged, pb::PlanLaneState::Failed, pb::PlanLaneState::Stopped] {
            let mut ended = before.clone();
            ended.lanes[0].state = state as i32;
            let mut more = sent(&ended);
            more.items.push(item(3, pb::PlanItemKind::Task, ""));
            more.lanes.push(lane("C", vec![task(3, "docs", &["src/a.rs"])]));
            let more = changed(more, &ended).expect("checked");
            assert!(more.changes.is_empty(), "{state:?}: {:?}", more.changes);
            assert_eq!(more.plan.lanes[0], ended.lanes[0]);
        }

        // A plan that is only proposed has no lane that started: all of it can change.
        let mut proposed = before.clone();
        proposed.state = pb::PlanState::Proposed as i32;
        proposed.lanes[0].state = pb::PlanLaneState::Waiting as i32;
        let mut came = sent(&proposed);
        came.lanes[0].title = "Lane A, better".into();
        assert_eq!(changed(came, &proposed).expect("checked").plan.lanes[0].title, "Lane A, better");
        // A lane of it that was stopped comes back stopped with its ID, and gets no step;
        // without its ID it is a new lane, which waits.
        proposed.lanes[0].state = pb::PlanLaneState::Stopped as i32;
        proposed.lanes[0].steps.clear();
        let Checked { plan: again, changes } = changed(sent(&proposed), &proposed).expect("checked");
        assert_eq!(lane_states(&again), [pb::PlanLaneState::Stopped, pb::PlanLaneState::Waiting]);
        assert!(again.lanes[0].steps.is_empty() && changes.is_empty(), "{changes:?}");
        let mut anew = sent(&proposed);
        anew.lanes[0].lane_id = "A".into();
        let anew = changed(anew, &proposed).expect("checked").plan;
        assert_eq!(lane_states(&anew), [pb::PlanLaneState::Waiting; 2]);
        assert_eq!(step_kinds(&anew.lanes[0]), [pb::PlanStepKind::OwnerTest]);

        // A plan that ended does not change.
        for state in [pb::PlanState::Done, pb::PlanState::Stopped] {
            let mut over = before.clone();
            over.state = state as i32;
            let mut new = ids();
            let refused = check(sent(&over), Some(&over), &host(), &mut new, 2_000).expect_err("ended");
            assert_eq!(refused.code, ErrorCode::FailedPrecondition, "{state:?}");
        }
    }

    // --------------------------------------------------- the changes by hand

    /// A is first; B is after A; C is after B and its task waits for the
    /// answer to 9.
    fn chain() -> pb::Plan {
        let mut chain = plan(vec![
            lane("A", vec![task(1, "docs", &[]), task(2, "feature", &[])]),
            after(lane("B", vec![task(3, "docs", &[])]), "A"),
            after(lane("C", vec![task(4, "docs", &[])]), "B"),
        ]);
        chain.items.push(item(9, pb::PlanItemKind::QuestionForOwner, "Which one?"));
        chain.lanes[2].tasks[0].waits_for_item = 9;
        chain.lanes[2].why = "Lane C after Lane B: it needs its work".into();
        checked(chain).plan
    }

    #[test]
    fn e3005_by_hand_a_task_that_did_not_start_is_dropped_and_its_lane_with_its_last() {
        // A: id-2 with the tasks id-3 and id-4. B: id-5 with id-6. C: id-7 with id-8.
        let mut plan = chain();
        assert_eq!(
            drop_task(&mut plan, "id-3").expect("dropped"),
            Some("dropped the task \"Task 1\" of \"Lane A\"".to_string())
        );
        assert_eq!(plan.lanes[0].tasks[0].state(), pb::PlanTaskState::Dropped);
        assert_eq!(plan.lanes[0].state(), pb::PlanLaneState::Waiting, "a task is left");
        // A second time changes nothing.
        let same = plan.clone();
        assert_eq!(drop_task(&mut plan, "id-3").expect("a repeat"), None);
        assert_eq!(plan, same);
        assert_eq!(drop_task(&mut plan, "id-99").expect_err("unknown").code, ErrorCode::NotFound);

        // The last task of a lane dropped: the lane is dropped.
        assert_eq!(
            drop_task(&mut plan, "id-6").expect("dropped"),
            Some("dropped the task \"Task 3\" of \"Lane B\", its last one: the lane is dropped".to_string())
        );
        assert_eq!(
            lane_states(&plan),
            [pb::PlanLaneState::Waiting, pb::PlanLaneState::Dropped, pb::PlanLaneState::Waiting]
        );
        // C was after B: it would never start. It is after A now, and says why.
        assert_eq!(plan.lanes[2].after_lane_id, "id-2");
        assert_eq!(plan.lanes[2].why, "Lane C after Lane A: the lane between them was dropped");
        assert_eq!(plan.lanes[1].after_lane_id, "id-2", "the dropped lane is as it was");
        // With A dropped too, C waits for no lane.
        drop_task(&mut plan, "id-4").expect("dropped");
        assert_eq!(plan.lanes[0].state(), pb::PlanLaneState::Dropped);
        assert_eq!((plan.lanes[2].after_lane_id.as_str(), plan.lanes[2].why.as_str()), ("", ""));
        assert_eq!(cost(&plan), "1 workspace, 1 at once, 1 PR. 1 task. 1 waits for your answer.");

        // A task that started, and a task of a lane that started.
        let mut started = chain();
        started.lanes[0].state = pb::PlanLaneState::Running as i32;
        started.lanes[0].tasks[0].state = pb::PlanTaskState::Running as i32;
        for task_id in ["id-3", "id-4"] {
            let refused = drop_task(&mut started, task_id).expect_err("started");
            assert_eq!(refused.code, ErrorCode::FailedPrecondition, "{task_id}");
        }
        assert_eq!(started.lanes[0].tasks[1].state(), pb::PlanTaskState::Waiting);
    }

    #[test]
    fn e3005_by_hand_a_step_is_switched_and_a_question_answered() {
        use pb::PlanStepKind::{OwnerTest, Review};
        let switch = |kind: pb::PlanStepKind, on: bool| pb::PlanStepSwitch {
            lane_id: "id-2".into(),
            kind: kind as i32,
            on,
        };
        let mut plan = chain();
        assert_eq!(step_kinds(&plan.lanes[0]), [OwnerTest]);
        assert_eq!(
            switch_step(&mut plan, &switch(OwnerTest, false)).expect("off"),
            Some("switched off the owner's test of \"Lane A\"".to_string())
        );
        assert_eq!(plan.lanes[0].steps[0].state(), pb::PlanStepState::Off);
        assert_eq!(switch_step(&mut plan, &switch(OwnerTest, false)).expect("a repeat"), None);
        assert_eq!(
            switch_step(&mut plan, &switch(OwnerTest, true)).expect("on"),
            Some("switched on the owner's test of \"Lane A\"".to_string())
        );
        assert_eq!(plan.lanes[0].steps[0].state(), pb::PlanStepState::Waiting);
        assert_eq!(switch_step(&mut plan, &switch(OwnerTest, true)).expect("a repeat"), None);
        // A step that the lane does not have, a lane that the plan does not have, no kind.
        assert_eq!(
            switch_step(&mut plan, &switch(Review, false)).expect_err("no review").code,
            ErrorCode::NotFound
        );
        let elsewhere = pb::PlanStepSwitch {
            lane_id: "id-99".into(),
            ..switch(OwnerTest, false)
        };
        assert_eq!(switch_step(&mut plan, &elsewhere).expect_err("no lane").code, ErrorCode::NotFound);
        let unspecified = switch(pb::PlanStepKind::Unspecified, false);
        assert_eq!(
            switch_step(&mut plan, &unspecified).expect_err("no kind").code,
            ErrorCode::InvalidArgument
        );
        // A lane that started.
        plan.lanes[0].state = pb::PlanLaneState::Running as i32;
        assert_eq!(
            switch_step(&mut plan, &switch(OwnerTest, false)).expect_err("started").code,
            ErrorCode::FailedPrecondition
        );

        // A question answered.
        let answer = |number: u32, words: &str| pb::PlanAnswer {
            number,
            answer: words.to_string(),
        };
        let mut plan = chain();
        assert_eq!(cost(&plan), "3 workspaces, 1 at once, 3 PRs. 4 tasks. 1 waits for your answer.");
        assert_eq!(
            answer_item(&mut plan, &answer(9, " The first. ")).expect("answered"),
            Some("answered 9 (\"Which one?\"): The first.".to_string())
        );
        assert_eq!(plan.items[4].answer, "The first.");
        assert_eq!(cost(&plan), "3 workspaces, 1 at once, 3 PRs. 4 tasks.");
        assert_eq!(answer_item(&mut plan, &answer(9, "The first.")).expect("a repeat"), None);
        // He can answer again until a task took the answer.
        assert!(answer_item(&mut plan, &answer(9, "The second.")).expect("again").is_some());
        plan.lanes[2].tasks[0].state = pb::PlanTaskState::Running as i32;
        assert_eq!(
            answer_item(&mut plan, &answer(9, "The third.")).expect_err("taken").code,
            ErrorCode::FailedPrecondition
        );
        assert_eq!(plan.items[4].answer, "The second.");
        // No words, no such item, an item that is no question for the owner.
        assert_eq!(
            answer_item(&mut plan, &answer(9, "  ")).expect_err("empty").code,
            ErrorCode::InvalidArgument
        );
        assert_eq!(
            answer_item(&mut plan, &answer(12, "Yes.")).expect_err("none").code,
            ErrorCode::NotFound
        );
        assert_eq!(
            answer_item(&mut plan, &answer(1, "Yes.")).expect_err("a task").code,
            ErrorCode::InvalidArgument
        );
    }

    #[test]
    fn e3005_stop_marks_one_lane_or_every_lane_that_has_not_ended() {
        use pb::PlanLaneState::{Dropped, Failed, InReview, Merged, Running, Stopped, Waiting};
        let running = || {
            let mut plan = chain();
            plan.state = pb::PlanState::Running as i32;
            plan.lanes[0].state = Running as i32;
            plan.lanes[0].waits = "waits for a free slot".into();
            plan
        };
        // One lane: the plan runs on.
        let mut plan = running();
        assert_eq!(stop_lanes(&mut plan, "id-2", 5_000).expect("stopped"), ["Lane A"]);
        assert_eq!(lane_states(&plan), [Stopped, Waiting, Waiting]);
        assert_eq!((plan.state(), plan.ended_ms), (pb::PlanState::Running, 0));
        assert_eq!(plan.lanes[0].waits, "");
        assert_eq!(
            plan.lanes[0].tasks[0].state(),
            pb::PlanTaskState::Waiting,
            "the runner settles its tasks"
        );
        // A lane that ended is not stopped again, and an unknown lane is not found.
        assert_eq!(
            stop_lanes(&mut plan, "id-2", 5_000).expect_err("ended").code,
            ErrorCode::FailedPrecondition
        );
        assert_eq!(
            stop_lanes(&mut plan, "id-99", 5_000).expect_err("unknown").code,
            ErrorCode::NotFound
        );
        // The last lanes one by one: with every lane ended, the plan is stopped.
        stop_lanes(&mut plan, "id-5", 6_000).expect("stopped");
        assert_eq!(plan.state(), pb::PlanState::Running);
        stop_lanes(&mut plan, "id-7", 7_000).expect("stopped");
        assert_eq!((plan.state(), plan.ended_ms), (pb::PlanState::Stopped, 7_000));
        assert_eq!(
            stop_lanes(&mut plan, "", 8_000).expect_err("ended").code,
            ErrorCode::FailedPrecondition
        );

        // The whole plan: every lane that has not ended, and no other.
        let mut plan = running();
        plan.lanes.push(plan.lanes[1].clone());
        plan.lanes.push(plan.lanes[1].clone());
        plan.lanes.push(plan.lanes[1].clone());
        for (at, state) in [(1, Merged), (2, Failed), (3, Dropped), (4, InReview)] {
            plan.lanes[at].state = state as i32;
        }
        let stopped = stop_lanes(&mut plan, "", 9_000).expect("stopped");
        assert_eq!(stopped, ["Lane A", "Lane B", "Lane B"]);
        assert_eq!(lane_states(&plan), [Stopped, Merged, Failed, Dropped, Stopped, Stopped]);
        assert_eq!((plan.state(), plan.ended_ms), (pb::PlanState::Stopped, 9_000));

        // A plan that is only proposed: the owner turns it down.
        let mut proposed = chain();
        assert_eq!(stop_lanes(&mut proposed, "", 9_000).expect("stopped").len(), 3);
        assert_eq!(proposed.state(), pb::PlanState::Stopped);
    }

    // ------------------------------------------------------- the owner's yes

    #[test]
    fn e3005_the_owners_yes_is_for_one_version_of_a_plan() {
        // A: id-2 with the tasks id-3 and id-4. B: id-5 with id-6 and id-7.
        let first = plan(vec![
            lane("A", vec![task(1, "docs", &[]), task(2, "docs", &[])]),
            lane("B", vec![task(3, "docs", &[]), task(5, "docs", &[])]),
        ]);
        let mut running = checked(first).plan;
        running.items.push(item(9, pb::PlanItemKind::QuestionForOwner, "Which one?"));
        assert_eq!((running.created_ms, running.changed_ms, running.started_ms), (1_000, 1_000, 0));
        // A plan that is proposed has no yes.
        assert!(!approved(&running));
        assert_eq!(no_yes(&running), None);
        // His yes: it runs, and it is approved.
        say_yes(&mut running, 1_500);
        assert_eq!((running.state(), running.started_ms), (pb::PlanState::Running, 1_500));
        assert!(approved(&running));
        assert_eq!(
            no_yes(&running),
            Some("this plan runs, and the owner said yes to this version".to_string())
        );
        // Lane A started.
        running.lanes[0].state = pb::PlanLaneState::Running as i32;
        running.lanes[0].workspace_id = "w-a".into();
        running.lanes[0].tasks[0].state = pb::PlanTaskState::Running as i32;

        // A change by Chief takes the yes away: `changed_ms` moves and
        // `started_ms` stays. The lane that started is untouched.
        let mut more = sent(&running);
        more.items.push(item(4, pb::PlanItemKind::Task, ""));
        more.lanes.push(lane("C", vec![task(4, "docs", &[])]));
        let waiting = changed(more.clone(), &running).expect("checked").plan;
        assert_eq!(
            (waiting.state(), waiting.started_ms, waiting.changed_ms),
            (pb::PlanState::Running, 1_500, 2_000)
        );
        assert!(!approved(&waiting));
        assert_eq!(waiting.lanes[0], running.lanes[0]);
        assert_eq!(lane_states(&waiting)[1..], [pb::PlanLaneState::Waiting; 2]);
        assert_eq!(no_yes(&waiting), None, "it can get his yes again");
        // A change that names no new thing takes it away too, and so does
        // one in the millisecond of the start.
        let same = changed(sent(&running), &running).expect("checked").plan;
        assert!(!approved(&same));
        let mut ids = ids();
        let at_once = check(more, Some(&running), &host(), &mut ids, 1_500).expect("checked").plan;
        assert_eq!((at_once.started_ms, at_once.changed_ms), (1_500, 1_501));
        assert!(!approved(&at_once));

        // His yes to the change: approved again, from now.
        let mut again = waiting.clone();
        say_yes(&mut again, 3_000);
        assert_eq!(
            (again.state(), again.started_ms, again.changed_ms),
            (pb::PlanState::Running, 3_000, 2_000)
        );
        assert!(approved(&again));
        assert_eq!(again.lanes, waiting.lanes, "a yes moves no lane");
        // A clock that went back does not make his yes older than the change.
        let mut back = waiting.clone();
        say_yes(&mut back, 1_900);
        assert!(back.started_ms == 2_000 && approved(&back));
        // A plan that ended gets no yes.
        for state in [pb::PlanState::Done, pb::PlanState::Stopped] {
            let mut over = waiting.clone();
            over.state = state as i32;
            assert!(no_yes(&over).is_some_and(|why| why.ends_with("and cannot start")), "{state:?}");
        }

        // A change by hand is the owner's own. On an approved plan: it stays approved.
        let drop = Change::DropTaskId("id-6".into());
        let mut by_hand = again.clone();
        let changed_by_hand = change_by_hand(&mut by_hand, Some(&drop), 4_000).expect("dropped");
        assert_eq!(changed_by_hand, Some("dropped the task \"Task 3\" of \"Lane B\"".to_string()));
        assert_eq!((by_hand.started_ms, by_hand.changed_ms), (4_000, 4_000));
        assert!(approved(&by_hand));
        assert_eq!(by_hand.cost, "3 workspaces, 3 at once, 3 PRs. 4 tasks.");
        // The same change again is none: no time moves.
        assert_eq!(change_by_hand(&mut by_hand, Some(&drop), 5_000).expect("a repeat"), None);
        assert_eq!((by_hand.started_ms, by_hand.changed_ms), (4_000, 4_000));
        // On a plan that waits for his yes to a change of Chief: it still waits.
        let answer = Change::Answer(pb::PlanAnswer {
            number: 9,
            answer: "The first.".into(),
        });
        let mut still = waiting.clone();
        assert!(change_by_hand(&mut still, Some(&answer), 4_000).expect("answered").is_some());
        assert_eq!((still.started_ms, still.changed_ms), (1_500, 4_000));
        assert!(!approved(&still));
        // A clock that went back before his last yes does not approve it.
        let mut went_back = waiting.clone();
        assert!(change_by_hand(&mut went_back, Some(&answer), 1_000).expect("answered").is_some());
        assert_eq!((went_back.started_ms, went_back.changed_ms), (1_500, 2_000));
        assert!(!approved(&went_back));
        // On a plan that is only proposed: it does not start by it.
        let mut proposed = waiting.clone();
        proposed.state = pb::PlanState::Proposed as i32;
        proposed.started_ms = 0;
        assert!(change_by_hand(&mut proposed, Some(&answer), 4_000).expect("answered").is_some());
        assert_eq!((proposed.state(), proposed.started_ms), (pb::PlanState::Proposed, 0));
        // A change that is refused, and no change at all.
        let unknown = Change::DropTaskId("id-99".into());
        assert_eq!(
            change_by_hand(&mut still, Some(&unknown), 6_000).expect_err("unknown").code,
            ErrorCode::NotFound
        );
        assert_eq!(
            change_by_hand(&mut still, None, 6_000).expect_err("no change").code,
            ErrorCode::InvalidArgument
        );
        assert_eq!(still.changed_ms, 4_000);
        let mut over = still.clone();
        over.state = pb::PlanState::Done as i32;
        assert_eq!(
            change_by_hand(&mut over, Some(&answer), 6_000).expect_err("ended").code,
            ErrorCode::FailedPrecondition
        );

        // Chief brings back a task that the owner dropped. The plan was
        // approved after his drop; with the task back it waits for a yes,
        // and the answer says what was not kept.
        assert!(approved(&by_hand));
        let not_kept =
            "What the owner did by hand in \"Lane B\" is not kept: he dropped the task \"Task 3\", and item 3 is in a task again.";
        let mut brought = sent(&by_hand);
        brought.lanes[1].tasks[0].task_id.clear();
        let Checked { plan: brought, changes } = changed(brought, &by_hand).expect("checked");
        assert_eq!(
            brought.lanes[1].tasks.iter().map(pb::PlanTask::state).collect::<Vec<_>>(),
            [pb::PlanTaskState::Waiting; 2]
        );
        assert_eq!(brought.lanes[1].tasks[0].task_id, "new-1", "a new task");
        assert!(!approved(&brought), "no lane starts before his yes");
        assert_eq!((brought.started_ms, brought.changed_ms), (4_000, 4_001));
        assert_eq!(changes, [not_kept]);
        // With its `task_id` the task stays dropped, and the version still needs his yes.
        let Checked { plan: kept, changes } = changed(sent(&by_hand), &by_hand).expect("checked");
        assert_eq!(kept.lanes[1].tasks[0].state(), pb::PlanTaskState::Dropped);
        assert!(changes.is_empty() && !approved(&kept), "{changes:?}");

        // He dropped the whole lane: it is dropped for good, and comes back
        // as it is. Its item can still go into a new lane, as a version that
        // he must approve.
        let mut gone = by_hand.clone();
        let last = Change::DropTaskId("id-7".into());
        assert!(change_by_hand(&mut gone, Some(&last), 4_500).expect("dropped").is_some());
        assert_eq!(gone.lanes[1].state(), pb::PlanLaneState::Dropped);
        assert!(approved(&gone));
        let mut revived = sent(&gone);
        revived.lanes[1].tasks[0].prompt = "Do 3 after all.".into();
        assert_eq!(
            changed(revived, &gone).expect_err("a dropped lane"),
            "lanes[1].tasks[0].prompt is not as the plan has it: \"Lane B\" is dropped and must come back as it is. Only a lane that waits can change or be left out. read_plan prints the plan."
        );
        let mut anew = sent(&gone);
        anew.lanes.push(lane("D", vec![task(3, "docs", &[])]));
        let Checked { plan: anew, changes } = changed(anew, &gone).expect("checked");
        assert_eq!(anew.lanes[1], gone.lanes[1], "the dropped lane is as it is stored");
        let added = &anew.lanes[3];
        assert_eq!((added.title.as_str(), added.state()), ("Lane D", pb::PlanLaneState::Waiting));
        assert_eq!(added.tasks[0].items, [3]);
        assert!(!approved(&anew));
        assert_eq!(changes, [not_kept]);
        // An item that is in no task at all is still refused.
        let mut lost = sent(&gone);
        lost.items.push(item(6, pb::PlanItemKind::Task, ""));
        assert_eq!(changed(lost, &gone).expect_err("no task"), "item 6 is in no task.");
    }

    // ------------------------------------------------------- with an engine

    #[test]
    fn e3005_an_idea_item_becomes_an_idea_with_the_owners_words() {
        let idea = idea_of(&item(7, pb::PlanItemKind::Idea, ""), 5_000);
        assert!(bastion_protocol::ids::is_lower_uuid(&idea.idea_id));
        assert_eq!((idea.title.as_str(), idea.body.as_str()), ("Said 7", ""));
        assert_eq!((idea.source.as_str(), idea.created_ms), ("typed", 5_000));
        // More than one line: the first is the title, and the body has it all.
        let mut long = item(7, pb::PlanItemKind::Idea, "");
        long.said = format!(" Bastion in the car \n{}", "é".repeat(IDEA_TEXT_MAX_BYTES));
        let idea = idea_of(&long, 5_000);
        assert_eq!(idea.title, "Bastion in the car");
        assert!(idea.body.starts_with("Bastion in the car \néé") && idea.body.len() <= IDEA_TEXT_MAX_BYTES);
        // One long line: the title is its start.
        long.said = "é".repeat(IDEA_TITLE_MAX_BYTES);
        let idea = idea_of(&long, 5_000);
        assert_eq!(
            (idea.title.len(), idea.body.len()),
            (IDEA_TITLE_MAX_BYTES, IDEA_TITLE_MAX_BYTES * 2)
        );
    }

    /// The events of part 30 that came since the last call.
    fn chief_events(events: &mut tokio::sync::broadcast::Receiver<ChiefEvent>) -> Vec<ChiefEvent> {
        let mut seen = Vec::new();
        while let Ok(event) = events.try_recv() {
            seen.push(event);
        }
        seen
    }

    /// Review finding: the words that a lane that runs sends on (its items)
    /// are part of the version that the owner said yes to.
    #[test]
    fn e3005_a_running_plan_keeps_the_items_of_a_lane_that_started() {
        let mut before = checked(plan(vec![
            lane("A", vec![task(1, "bug", &["src/a.rs"])]),
            lane("B", vec![task(2, "docs", &["src/b.rs"])]),
        ]))
        .plan;
        before.state = pb::PlanState::Running as i32;
        before.started_ms = 1_500;
        before.lanes[0].state = pb::PlanLaneState::Running as i32;
        let must = "Item 1 is not as the plan has it: \"Lane A\" is running and must come back as it is. Only a lane that waits can change or be left out. read_plan prints the plan. Its kind, said and note are part of it.";
        type Touch = dyn Fn(&mut pb::PlanItem);
        let touches: [&Touch; 3] = [
            &|item| item.said = "Remove the button".into(),
            &|item| item.note = "Why not.".into(),
            &|item| item.kind = pb::PlanItemKind::NotPlaced as i32,
        ];
        for touch in touches {
            let mut came = sent(&before);
            came.items.iter_mut().filter(|item| item.number == 1).for_each(touch);
            assert_eq!(changed(came, &before).expect_err("an item of the lane that runs"), must);
        }
        // An item of the lane that waits still changes.
        let mut came = sent(&before);
        came.items
            .iter_mut()
            .filter(|item| item.number == 2)
            .for_each(|item| item.said = "Docs, short".into());
        let after = changed(came, &before).expect("checked").plan;
        assert_eq!(
            after.items.iter().find(|item| item.number == 2).map(|item| item.said.as_str()),
            Some("Docs, short")
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3005_a_change_by_hand_is_published_and_wakes_the_thread() {
        let c = ClaudeWorld::new().await;
        let w = &c.c.w;
        let engine = &w.engine;
        // The plan of a thread of Chief's project: a line for an ID that is
        // no thread is dropped (section 6 rule 2). The lines stay for the
        // test to read: the sender sends none.
        let thread = c.claude_chat_in(&chief_workspace(w).workspace_id).await.chat_id;
        engine.hold_chief_wakes();
        let plan = pb::Plan {
            thread_id: thread.clone(),
            ..checked(ten_things()).plan
        };
        engine.publish_plan(&plan).expect("stored");
        let mut events = engine.chief_events();
        let plan_changed = ChiefEvent::PlanChanged { plan_id: "id-1".into() };
        let change = |change: Change| pb::ChangePlan {
            plan_id: "id-1".into(),
            change: Some(change),
        };
        let stored = || w.store.lock().expect("lock").plan("id-1").expect("read").expect("the plan");
        let woke = |words: &str| vec![format!("Plan \"Ten things from the walk\" (id-1): the owner {words}.")];

        // A task dropped: stored, published, an event for the cards, a line for the thread.
        let drop = change(Change::DropTaskId("id-4".into()));
        let dropped = engine.change_plan(drop.clone()).await.expect("dropped");
        assert_eq!(dropped.lanes[0].tasks[1].state(), pb::PlanTaskState::Dropped);
        assert!(dropped.changed_ms > plan.changed_ms, "{}", dropped.changed_ms);
        assert_eq!(
            dropped.cost, "3 workspaces, 3 at once, 3 PRs. 6 tasks.",
            "the task that waited is gone"
        );
        assert_eq!(stored(), dropped);
        assert_eq!(w.registry.host_snapshot().plans, std::slice::from_ref(&dropped));
        assert_eq!(chief_events(&mut events), std::slice::from_ref(&plan_changed));
        assert_eq!(
            engine.chief_wake_take(&thread),
            woke("dropped the task \"Run button orange\" of \"Small fixes: Settings, the Run button, Talks\"")
        );
        // The same again: nothing changes, and nobody is told.
        assert_eq!(engine.change_plan(drop).await.expect("a repeat"), dropped);
        assert!(chief_events(&mut events).is_empty() && engine.chief_wake_take(&thread).is_empty());

        // A step switched.
        let switch = change(Change::Step(pb::PlanStepSwitch {
            lane_id: "id-10".into(),
            kind: pb::PlanStepKind::Review as i32,
            on: false,
        }));
        let switched = engine.change_plan(switch).await.expect("switched");
        assert_eq!(switched.lanes[2].steps[0].state(), pb::PlanStepState::Off);
        assert!(switched.changed_ms >= dropped.changed_ms);
        assert_eq!(chief_events(&mut events), std::slice::from_ref(&plan_changed));
        assert_eq!(
            engine.chief_wake_take(&thread),
            woke("switched off the review of \"Share from Instagram into an idea\"")
        );
        // A question answered.
        let answer = change(Change::Answer(pb::PlanAnswer {
            number: 9,
            answer: "The Run button.".into(),
        }));
        let answered = engine.change_plan(answer).await.expect("answered");
        assert_eq!(answered.items[8].answer, "The Run button.");
        assert_eq!(chief_events(&mut events), std::slice::from_ref(&plan_changed));
        assert_eq!(
            engine.chief_wake_take(&thread),
            [
                "Plan \"Ten things from the walk\" (id-1): the owner answered 9 (\"The accent of the Mac app, or the orange of 2?\"): The Run button."
            ]
        );
        assert_eq!(stored(), answered);

        // A change that is refused changes nothing.
        let refused = engine.change_plan(change(Change::DropTaskId("none".into()))).await;
        assert_eq!(refused.expect_err("no such task").code, ErrorCode::NotFound);
        let nothing = pb::ChangePlan {
            plan_id: "id-1".into(),
            change: None,
        };
        assert_eq!(
            engine.change_plan(nothing).await.expect_err("no change").code,
            ErrorCode::InvalidArgument
        );
        let elsewhere = pb::ChangePlan {
            plan_id: "id-2".into(),
            change: Some(Change::DropTaskId("id-3".into())),
        };
        assert_eq!(
            engine.change_plan(elsewhere).await.expect_err("no such plan").code,
            ErrorCode::NotFound
        );
        // An answer that would take the plan over its size.
        let long = change(Change::Answer(pb::PlanAnswer {
            number: 9,
            answer: "x".repeat(PLAN_BYTES_MAX),
        }));
        assert_eq!(
            engine.change_plan(long).await.expect_err("too long").code,
            ErrorCode::InvalidArgument
        );
        assert_eq!(stored(), answered);
        assert!(chief_events(&mut events).is_empty() && engine.chief_wake_take(&thread).is_empty());

        // One lane stopped, then the plan: it leaves the snapshot, and stays in the list.
        let stop = |lane_id: &str| pb::StopPlan {
            plan_id: "id-1".into(),
            lane_id: lane_id.to_string(),
        };
        let one = engine.stop_plan(stop("id-7")).await.expect("stopped");
        assert_eq!(
            lane_states(&one),
            [pb::PlanLaneState::Waiting, pb::PlanLaneState::Stopped, pb::PlanLaneState::Waiting]
        );
        assert_eq!((one.state(), one.changed_ms), (pb::PlanState::Proposed, answered.changed_ms));
        assert_eq!(w.registry.host_snapshot().plans, std::slice::from_ref(&one));
        assert_eq!(chief_events(&mut events), std::slice::from_ref(&plan_changed));
        let all = engine.stop_plan(stop("")).await.expect("stopped");
        assert_eq!(lane_states(&all), [pb::PlanLaneState::Stopped; 3]);
        assert!(all.state() == pb::PlanState::Stopped && all.ended_ms > 0);
        assert!(w.registry.host_snapshot().plans.is_empty());
        assert_eq!(engine.list_plans().await.expect("list").plans, std::slice::from_ref(&all));
        assert_eq!(chief_events(&mut events), std::slice::from_ref(&plan_changed));
        // A plan that ended does not change, start or stop.
        let ended = [
            engine.change_plan(change(Change::DropTaskId("id-3".into()))).await,
            engine.start_plan(pb::StartPlan { plan_id: "id-1".into() }).await,
            engine.stop_plan(stop("")).await,
        ];
        for refused in ended {
            assert_eq!(refused.expect_err("ended").code, ErrorCode::FailedPrecondition);
        }
        assert!(engine.chief_wake_take(&thread).is_empty(), "a stop wakes nobody");
    }

    // Observe the owner's immediate changes before the plan runner handles PlanChanged.
    #[tokio::test(flavor = "current_thread")]
    async fn e3005_the_owners_click_approves_a_change_of_chief_and_saves_its_idea() {
        let w = EngineWorld::new("exit 1").await;
        let engine = &w.engine;
        let ideas = || w.store.lock().expect("lock").list_ideas().expect("the ideas");
        let answer = |plan_id: &str, words: &str| pb::ChangePlan {
            plan_id: plan_id.to_string(),
            change: Some(Change::Answer(pb::PlanAnswer {
                number: 9,
                answer: words.to_string(),
            })),
        };
        // A plan that runs with the owner's yes: its queue is merged, and
        // its idea was saved at the start.
        let mut running = checked(ten_things()).plan;
        say_yes(&mut running, 1_500);
        running.lanes[0].state = pb::PlanLaneState::Merged as i32;
        running.items[6].idea_id = "saved-at-the-start".into();
        // Chief changes it, as `change_plan` does: an idea joins it.
        let mut came = sent(&running);
        came.items.push(pb::PlanItem {
            said: "Bastion on a watch".into(),
            ..item(11, pb::PlanItemKind::Idea, "")
        });
        let waiting = changed(came, &running).expect("checked").plan;
        assert!(!approved(&waiting));
        engine.publish_plan(&waiting).expect("stored");
        assert!(ideas().is_empty(), "8.4: an idea is not saved at the change");
        let mut events = engine.chief_events();

        // A change by hand on it is the owner's own, and no yes to Chief's: it still waits.
        let answered = engine.change_plan(answer("id-1", "The Run button.")).await.expect("answered");
        assert!(!approved(&answered));
        assert!(answered.started_ms == 1_500 && answered.changed_ms > waiting.changed_ms);
        assert!(ideas().is_empty());

        // His click, with nothing more: approved from now, and the idea is saved.
        let start = || pb::StartPlan { plan_id: "id-1".into() };
        let yes = engine.start_plan(start()).await.expect("approved");
        assert!(approved(&yes) && yes.state() == pb::PlanState::Running);
        assert!(yes.started_ms >= yes.changed_ms && yes.changed_ms == answered.changed_ms);
        assert_eq!(yes.lanes, answered.lanes, "his yes moves no lane: the runner does");
        let saved = ideas();
        assert_eq!(saved.len(), 1, "{saved:?}");
        assert_eq!(saved[0].title, "Bastion on a watch");
        assert_eq!(yes.items[10].idea_id, saved[0].idea_id);
        assert_eq!(yes.items[6].idea_id, "saved-at-the-start", "an idea is saved once");
        let plan_changed = ChiefEvent::PlanChanged { plan_id: "id-1".into() };
        assert!(chief_events(&mut events).contains(&plan_changed));
        // A second click has nothing to approve.
        let twice = engine.start_plan(start()).await.expect_err("approved");
        assert_eq!(twice.code, ErrorCode::FailedPrecondition);
        assert_eq!(ideas().len(), 1);

        // A change by hand on a plan that is approved: it stays approved.
        let mut two = (1..).map(|n| format!("two-{n}"));
        let mut other = check(ten_things(), None, &host(), &mut two, 1_000).expect("checked").plan;
        say_yes(&mut other, 1_500);
        engine.publish_plan(&other).expect("stored");
        let by_hand = engine.change_plan(answer("two-1", "The accent.")).await.expect("answered");
        assert!(approved(&by_hand));
        assert!(by_hand.changed_ms > 1_500 && by_hand.started_ms == by_hand.changed_ms);
    }

    /// Chief's project and its one workspace, as `open_chief` makes them: a
    /// plain folder `<root>/chief` with `chief` set.
    fn chief_workspace(w: &EngineWorld) -> pb::Workspace {
        let folder = w.top.join("root/chief");
        std::fs::create_dir_all(&folder).expect("Chief's folder");
        let store = w.store.lock().expect("lock");
        let project = ProjectRow {
            project_id: new_id(),
            name: "Chief".into(),
            organization_id: store.first_organization_id().expect("the organization"),
            kind: pb::ProjectKind::Folder,
            origin_url: String::new(),
            main_path: folder.to_string_lossy().into_owned(),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: 9_000,
            chief: true,
        };
        store.insert_project(&project).expect("Chief's project");
        let workspace = pb::Workspace {
            workspace_id: new_id(),
            project_id: project.project_id,
            name: "Chief".into(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: 9_000,
            ..Default::default()
        };
        store.insert_workspace(&workspace).expect("its workspace");
        workspace
    }

    /// One call of a tool by the agent of a chat, through the hub: the text
    /// of the answer, and whether it is an error of the tool.
    async fn tool(w: &EngineWorld, chat_id: &str, name: &str, arguments: &Value) -> (String, bool) {
        let caller = Caller {
            device_id: CLI_DEVICE_ID.to_string(),
            local: true,
            connection: 7,
            peer_pid: None,
        };
        let message = json!({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": name, "arguments": arguments}});
        let call = pb::HubCall {
            chat_id: chat_id.to_string(),
            message: message.to_string(),
        };
        let reply = w.engine.hub_call(call, &caller).await.expect("a reply").reply;
        let reply: Value = serde_json::from_str(&reply).expect("JSON");
        let text = reply["result"]["content"][0]["text"].as_str();
        let text = text.unwrap_or_else(|| panic!("no text in {reply}")).to_string();
        (text, reply["result"]["isError"].as_bool().expect("isError"))
    }

    /// A prompt of `author` to a chat.
    async fn says(w: &EngineWorld, chat_id: &str, author: &str, words: &str) {
        let send = pb::SendPrompt {
            steer: false,
            chat_id: chat_id.to_string(),
            prompt_id: new_id(),
            blocks: vec![pb::PromptBlock {
                block: Some(Block::Text(words.to_string())),
            }],
        };
        w.engine.send_prompt_as(send, author).await.expect("accepted");
    }

    #[test]
    fn e3005_only_an_empty_author_is_the_owners_yes() {
        let row = |author: &str, state: pb::PromptState, accepted_ms: u64| bastion_store::ChatPromptRow {
            chat_id: "thread".into(),
            prompt_id: "prompt".into(),
            state,
            segment: 0,
            offset: 0,
            accepted_ms,
            author: author.into(),
        };
        let delivered = pb::PromptState::Delivered;
        // The owner wrote in an app after the change, and Chief got it.
        assert!(owners_yes(&row("", delivered, 2_001), 2_000));
        // Chief, the engine, the command line and an agent of `run_agent`
        // are never his word.
        for author in [AUTHOR_CHIEF, AUTHOR_BASTION, "cli", "agent", "owner"] {
            assert!(!owners_yes(&row(author, delivered, 2_001), 2_000), "{author}");
        }
        // Not after the change, still in the queue, or cancelled there.
        assert!(!owners_yes(&row("", delivered, 2_000), 2_000));
        assert!(!owners_yes(&row("", delivered, 1_999), 2_000));
        assert!(!owners_yes(&row("", pb::PromptState::Accepted, 3_000), 2_000));
        assert!(!owners_yes(&row("", pb::PromptState::Cancelled, 3_000), 2_000));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3005_only_a_prompt_of_the_owner_that_chief_got_is_his_yes() {
        let c = ClaudeWorld::new().await;
        let w = &c.c.w;
        let thread = c.claude_chat_in(&chief_workspace(w).workspace_id).await.chat_id;
        let not_seen = (NOT_SEEN.to_string(), true);
        assert_eq!(NOT_SEEN, "The owner has not seen this version. Show it and wait for his yes.");

        // The owner asks, and Chief proposes: he wrote before this version.
        says(w, &thread, "", "Do these ten things.").await;
        c.c.turns(&thread, 1).await;
        let arguments: Value = serde_json::from_str(&TEN_THINGS.replace(BASTION, &c.c.project.project_id)).expect("JSON");
        let (proposed, is_error) = tool(w, &thread, "propose_plan", &arguments).await;
        assert!(!is_error, "{proposed}");
        let plan = w.store.lock().expect("lock").open_plans().expect("read").remove(0);
        assert_eq!((plan.thread_id.as_str(), plan.state()), (thread.as_str(), pb::PlanState::Proposed));
        let start = json!({"plan": plan.plan_id});
        assert_eq!(tool(w, &thread, "start_plan", &start).await, not_seen);

        // A wake of the engine and a message of Chief are not the owner.
        for (turns, author) in [(2, AUTHOR_BASTION), (3, AUTHOR_CHIEF)] {
            says(w, &thread, author, "Go.").await;
            c.c.turns(&thread, turns).await;
            assert_eq!(tool(w, &thread, "start_plan", &start).await, not_seen, "{author}");
        }
        // His yes waits in the queue behind a turn: Chief did not read it yet.
        c.gate();
        says(w, &thread, AUTHOR_BASTION, "A lane failed.").await;
        c.gated().await;
        says(w, &thread, "", "Yes, go.").await;
        assert_eq!(tool(w, &thread, "start_plan", &start).await, not_seen, "queued");
        assert_eq!(
            w.store.lock().expect("lock").plan(&plan.plan_id).expect("read"),
            Some(plan.clone()),
            "a start that is refused changes nothing"
        );
        // The turn ends, his yes is delivered: the plan starts.
        c.go();
        c.c.turns(&thread, 5).await;
        let (started, is_error) = tool(w, &thread, "start_plan", &start).await;
        assert!(!is_error, "{started}");
        assert_eq!(
            started,
            format!(
                "Started: plan {}, \"Ten things from the walk\". 1 idea is saved to Ideas. The engine runs it with no help. You are woken when a lane fails, when a review says stop and when the plan ends.",
                plan.plan_id
            )
        );
        // It runs, and he said yes to this version: nothing is left to start.
        assert_eq!(
            tool(w, &thread, "start_plan", &start).await,
            (
                "Nothing starts: this plan runs, and the owner said yes to this version.".to_string(),
                true
            )
        );
    }
}
