//! Card S3001 (lead). The tables of part 30, Chief (CONTRACTS-30.md 2.4,
//! migration `0033_part30.sql`): `chief_action`, `chief_item`,
//! `chief_decision` and `plan`, and the two columns of a workspace that only
//! the owner's commands and Chief's starts change.
//!
//! An action, an item and a plan are stored whole, as their message of the
//! schema in `body`. The columns beside it are copies for the indexes: `put`
//! takes them from the body, so they never disagree with it.
//!
//! What is read with a row that exists is in the file of its table:
//! `Workspace.level` and `Workspace.chief_thread_id` in `workspaces.rs`,
//! `ProjectRow.chief` and `chief_project` in `projects.rs`,
//! `ChatPromptRow.author` in `chats.rs`.

use bastion_protocol::pb;
use prost::Message;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store, StoreError};

/// A time or a count of a body for its INTEGER column.
fn i64_of(value: u64, what: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what} does not fit an integer: {value}")))
}

/// The message of a `body` column. `what` names the row in the error.
fn decode<M: Message + Default>(body: &[u8], what: &str) -> Result<M> {
    M::decode(body).map_err(|error| StoreError::Corrupt(format!("the body of {what} does not decode: {error}")))
}

impl Store {
    /// The bodies that a literal `SELECT body …` gives, in its order.
    fn bodies<M: Message + Default>(&self, sql: &str, values: impl rusqlite::Params, what: &str) -> Result<Vec<M>> {
        let mut statement = self.conn().prepare(sql)?;
        let rows = statement.query_map(values, |row| row.get::<_, Vec<u8>>(0))?;
        let mut found = Vec::new();
        for body in rows {
            found.push(decode(&body?, what)?);
        }
        Ok(found)
    }

    /// The one body that a literal `SELECT body … WHERE <id> = ?1` gives.
    fn body<M: Message + Default>(&self, sql: &str, id: &str, what: &str) -> Result<Option<M>> {
        let body: Option<Vec<u8>> = self.conn().query_row(sql, [id], |row| row.get(0)).optional()?;
        body.map(|body| decode(&body, what)).transpose()
    }

    // ------------------------------------------------------------ actions

    /// The action `action_id`. `None`: no such action.
    pub fn chief_action(&self, action_id: &str) -> Result<Option<pb::ChiefAction>> {
        self.body("SELECT body FROM chief_action WHERE action_id = ?1", action_id, "a chief_action")
    }

    /// Stores an action: a new row, or the row of its `action_id` replaced.
    /// `state` and `created_ms` of the row are those of the action.
    pub fn put_chief_action(&self, action: &pb::ChiefAction) -> Result<()> {
        self.conn().execute(
            "INSERT INTO chief_action (action_id, state, created_ms, body) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT (action_id) DO UPDATE SET state = excluded.state, created_ms = excluded.created_ms, body = excluded.body",
            params![
                action.action_id,
                action.state,
                i64_of(action.created_ms, "created_ms")?,
                action.encode_to_vec()
            ],
        )?;
        Ok(())
    }

    /// The actions that are `HELD` or `DRAFT` (the open set of 2.3), oldest
    /// first by `created_ms`, then by the ID.
    pub fn open_actions(&self) -> Result<Vec<pb::ChiefAction>> {
        self.bodies(
            "SELECT body FROM chief_action WHERE state IN (?1, ?2) ORDER BY created_ms, action_id",
            params![pb::ChiefActionState::Held as i32, pb::ChiefActionState::Draft as i32],
            "a chief_action",
        )
    }

    /// Every action whose `workspace_id` is this one, of every state, oldest
    /// first.
    // ponytail: a read of every row. The table of 2.4 has no column for the
    // workspace; add one, with its index, when the count of actions makes
    // this slow.
    pub fn actions_of_workspace(&self, workspace_id: &str) -> Result<Vec<pb::ChiefAction>> {
        let all: Vec<pb::ChiefAction> =
            self.bodies("SELECT body FROM chief_action ORDER BY created_ms, action_id", [], "a chief_action")?;
        Ok(all.into_iter().filter(|action| action.workspace_id == workspace_id).collect())
    }

    // -------------------------------------------------------------- items

    /// The item `item_id`. `None`: no such item.
    pub fn chief_item(&self, item_id: &str) -> Result<Option<pb::ChiefItem>> {
        self.body("SELECT body FROM chief_item WHERE item_id = ?1", item_id, "a chief_item")
    }

    /// Stores an item: a new row, or the row of its `item_id` replaced.
    /// `answered_ms` and `created_ms` of the row are those of the item.
    pub fn put_chief_item(&self, item: &pb::ChiefItem) -> Result<()> {
        self.conn().execute(
            "INSERT INTO chief_item (item_id, answered_ms, created_ms, body) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT (item_id) DO UPDATE SET answered_ms = excluded.answered_ms, created_ms = excluded.created_ms, body = excluded.body",
            params![
                item.item_id,
                i64_of(item.answered_ms, "answered_ms")?,
                i64_of(item.created_ms, "created_ms")?,
                item.encode_to_vec()
            ],
        )?;
        Ok(())
    }

    /// The items with no answer (`answered_ms` 0), oldest first by
    /// `created_ms`, then by the ID.
    pub fn open_items(&self) -> Result<Vec<pb::ChiefItem>> {
        self.bodies(
            "SELECT body FROM chief_item WHERE answered_ms = 0 ORDER BY created_ms, item_id",
            [],
            "a chief_item",
        )
    }

    // -------------------------------------------------------------- plans

    /// The plan `plan_id`. `None`: no such plan.
    pub fn plan(&self, plan_id: &str) -> Result<Option<pb::Plan>> {
        self.body("SELECT body FROM plan WHERE plan_id = ?1", plan_id, "a plan")
    }

    /// Stores a plan: a new row, or the row of its `plan_id` replaced.
    /// `state` and `created_ms` of the row are those of the plan.
    pub fn put_plan(&self, plan: &pb::Plan) -> Result<()> {
        self.conn().execute(
            "INSERT INTO plan (plan_id, state, created_ms, body) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT (plan_id) DO UPDATE SET state = excluded.state, created_ms = excluded.created_ms, body = excluded.body",
            params![
                plan.plan_id,
                plan.state,
                i64_of(plan.created_ms, "created_ms")?,
                plan.encode_to_vec()
            ],
        )?;
        Ok(())
    }

    /// The plans that are `PROPOSED` or `RUNNING` (the open set of 2.3),
    /// oldest first by `created_ms`, then by the ID.
    pub fn open_plans(&self) -> Result<Vec<pb::Plan>> {
        self.bodies(
            "SELECT body FROM plan WHERE state IN (?1, ?2) ORDER BY created_ms, plan_id",
            params![pb::PlanState::Proposed as i32, pb::PlanState::Running as i32],
            "a plan",
        )
    }

    /// Every plan, newest first by `created_ms`, then by the ID; at most
    /// `limit`.
    pub fn plans(&self, limit: usize) -> Result<Vec<pb::Plan>> {
        self.bodies(
            "SELECT body FROM plan ORDER BY created_ms DESC, plan_id DESC LIMIT ?1",
            [i64::try_from(limit).unwrap_or(i64::MAX)],
            "a plan",
        )
    }

    // ---------------------------------------------------------- decisions

    /// Adds a question of an agent that Chief answered in a workspace (7.3).
    pub fn add_decision(&self, workspace_id: &str, decision: &pb::ChiefDecision) -> Result<()> {
        self.conn().execute(
            "INSERT INTO chief_decision (workspace_id, at_ms, question, answer) VALUES (?1, ?2, ?3, ?4)",
            params![workspace_id, i64_of(decision.at_ms, "at_ms")?, decision.question, decision.answer],
        )?;
        Ok(())
    }

    /// The decisions of a workspace, oldest first; two of one moment in the
    /// order they were added.
    pub fn decisions_of(&self, workspace_id: &str) -> Result<Vec<pb::ChiefDecision>> {
        let mut statement = self
            .conn()
            .prepare("SELECT question, answer, at_ms FROM chief_decision WHERE workspace_id = ?1 ORDER BY at_ms, rowid")?;
        let rows = statement.query_map([workspace_id], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?, row.get::<_, i64>(2)?))
        })?;
        let mut decisions = Vec::new();
        for row in rows {
            let (question, answer, at_ms) = row?;
            decisions.push(pb::ChiefDecision {
                question,
                answer,
                at_ms: u64::try_from(at_ms).map_err(|_| StoreError::Corrupt(format!("chief_decision.at_ms holds {at_ms}")))?,
            });
        }
        Ok(decisions)
    }

    // ------------------------------------------------- a workspace's level

    /// Sets the level of a workspace (section 3). `NotFound` for no such
    /// workspace. `update_workspace` never writes this column.
    pub fn set_workspace_level(&self, workspace_id: &str, level: pb::WorkspaceLevel) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE workspace SET level = ?2 WHERE workspace_id = ?1",
            params![workspace_id, level as i32],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("workspace {workspace_id}")));
        }
        Ok(())
    }

    /// Sets the thread of Chief that follows a workspace; empty for none.
    /// `NotFound` for no such workspace. `update_workspace` never writes
    /// this column.
    pub fn set_chief_thread(&self, workspace_id: &str, thread_id: &str) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE workspace SET chief_thread_id = ?2 WHERE workspace_id = ?1",
            params![workspace_id, thread_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("workspace {workspace_id}")));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use bastion_protocol::ids::new_id;

    use super::*;
    use crate::{ChatPromptRow, ChatRow, ProjectRow};

    fn project(store: &Store, name: &str, chief: bool, created_ms: u64) -> ProjectRow {
        ProjectRow {
            project_id: new_id(),
            name: name.into(),
            organization_id: store.first_organization_id().expect("the organization"),
            kind: if chief { pb::ProjectKind::Folder } else { pb::ProjectKind::Git },
            origin_url: String::new(),
            main_path: format!("/tmp/{name}"),
            settings: pb::ProjectSettings {
                base_branch: "main".into(),
                ..Default::default()
            },
            branch_prefix: String::new(),
            created_ms,
            chief,
        }
    }

    fn workspace(project_id: &str, name: &str) -> pb::Workspace {
        pb::Workspace {
            workspace_id: new_id(),
            project_id: project_id.into(),
            name: name.into(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: 10,
            ..Default::default()
        }
    }

    fn action(state: pb::ChiefActionState, workspace_id: &str, created_ms: u64) -> pb::ChiefAction {
        pb::ChiefAction {
            action_id: new_id(),
            thread_id: "thread".into(),
            kind: pb::ChiefActionKind::Send as i32,
            state: state as i32,
            workspace_id: workspace_id.into(),
            text: "Fix the login.".into(),
            created_ms,
            ..Default::default()
        }
    }

    #[test]
    fn s3001_an_action_round_trips_and_the_lists_follow_its_state() {
        use pb::ChiefActionState::{Done, Draft, Dropped, Failed, Held, Undone};
        let store = Store::open_in_memory(1).expect("open");
        assert_eq!(store.chief_action("none").expect("read"), None);
        assert!(store.open_actions().expect("list").is_empty());

        let held = action(Held, "w1", 300);
        let draft = action(Draft, "w2", 100);
        let done = action(Done, "w1", 200);
        for one in [&held, &draft, &done] {
            store.put_chief_action(one).expect("put");
        }
        assert_eq!(store.chief_action(&held.action_id).expect("read"), Some(held.clone()));
        assert_eq!(
            store.open_actions().expect("list"),
            [draft.clone(), held.clone()],
            "HELD and DRAFT, oldest first"
        );
        assert_eq!(
            store.actions_of_workspace("w1").expect("of w1"),
            [done.clone(), held.clone()],
            "every state, oldest first"
        );
        assert!(store.actions_of_workspace("w3").expect("of w3").is_empty());

        // A put of the same ID replaces the row, with its indexed columns.
        for (state, open) in [(Undone, 1), (Failed, 1), (Dropped, 1), (Done, 1), (Held, 2)] {
            let changed = pb::ChiefAction {
                state: state as i32,
                problem: "why".into(),
                ended_ms: 900,
                ..held.clone()
            };
            store.put_chief_action(&changed).expect("put again");
            assert_eq!(store.chief_action(&held.action_id).expect("read"), Some(changed));
            assert_eq!(store.open_actions().expect("list").len(), open, "{state:?}");
        }
        let rows: i64 = store
            .conn()
            .query_row("SELECT count(*) FROM chief_action", [], |row| row.get(0))
            .expect("count");
        assert_eq!(rows, 3);
        // Two of one moment: by the ID.
        let (mut a, mut b) = (action(Draft, "w9", 50), action(Draft, "w9", 50));
        if a.action_id > b.action_id {
            std::mem::swap(&mut a, &mut b);
        }
        store.put_chief_action(&b).expect("put");
        store.put_chief_action(&a).expect("put");
        assert_eq!(store.actions_of_workspace("w9").expect("of w9"), [a, b]);
    }

    #[test]
    fn s3001_an_item_round_trips_and_leaves_the_open_ones_when_answered() {
        let store = Store::open_in_memory(1).expect("open");
        let item = |created_ms: u64| pb::ChiefItem {
            item_id: new_id(),
            thread_id: "thread".into(),
            kind: pb::ChiefItemKind::Question as i32,
            workspace_id: "w1".into(),
            title: "Which color?".into(),
            body: "The button.".into(),
            choices: vec![pb::ChiefChoice {
                choice_id: "blue".into(),
                label: "Blue".into(),
            }],
            decisions: vec![pb::ChiefDecision {
                question: "q".into(),
                answer: "a".into(),
                at_ms: 3,
            }],
            created_ms,
            ..Default::default()
        };
        let (newer, older) = (item(200), item(100));
        store.put_chief_item(&newer).expect("put");
        store.put_chief_item(&older).expect("put");
        assert_eq!(store.chief_item("none").expect("read"), None);
        assert_eq!(store.chief_item(&newer.item_id).expect("read"), Some(newer.clone()));
        assert_eq!(store.open_items().expect("open"), [older.clone(), newer.clone()], "oldest first");

        let answered = pb::ChiefItem {
            choice_id: "blue".into(),
            note: "as the logo".into(),
            answered_ms: 500,
            ..older.clone()
        };
        store.put_chief_item(&answered).expect("put again");
        assert_eq!(store.chief_item(&older.item_id).expect("read"), Some(answered));
        assert_eq!(store.open_items().expect("open"), [newer]);
    }

    #[test]
    fn s3001_a_plan_round_trips_and_the_lists_follow_its_state() {
        use pb::PlanState::{Done, Proposed, Running, Stopped};
        let store = Store::open_in_memory(1).expect("open");
        let plan = |state: pb::PlanState, created_ms: u64| pb::Plan {
            plan_id: new_id(),
            thread_id: "thread".into(),
            title: format!("plan {created_ms}"),
            state: state as i32,
            items: vec![pb::PlanItem {
                number: 1,
                said: "make the button blue".into(),
                kind: pb::PlanItemKind::Task as i32,
                ..Default::default()
            }],
            lanes: vec![pb::PlanLane {
                lane_id: new_id(),
                title: "The button".into(),
                tasks: vec![pb::PlanTask {
                    task_id: new_id(),
                    items: vec![1],
                    files: vec!["a.swift".into()],
                    ..Default::default()
                }],
                steps: vec![pb::PlanStep {
                    kind: pb::PlanStepKind::OwnerTest as i32,
                    ..Default::default()
                }],
                ..Default::default()
            }],
            cost: "1 workspaces".into(),
            created_ms,
            ..Default::default()
        };
        let proposed = plan(Proposed, 300);
        let running = plan(Running, 100);
        let done = plan(Done, 200);
        let stopped = plan(Stopped, 400);
        for one in [&proposed, &running, &done, &stopped] {
            store.put_plan(one).expect("put");
        }
        assert_eq!(store.plan("none").expect("read"), None);
        assert_eq!(store.plan(&done.plan_id).expect("read"), Some(done.clone()));
        assert_eq!(
            store.open_plans().expect("open"),
            [running.clone(), proposed.clone()],
            "PROPOSED and RUNNING, oldest first"
        );
        assert_eq!(
            store.plans(50).expect("all"),
            [stopped.clone(), proposed.clone(), done.clone(), running.clone()],
            "newest first"
        );
        assert_eq!(store.plans(2).expect("two"), [stopped.clone(), proposed.clone()]);
        assert!(store.plans(0).expect("none").is_empty());

        let ended = pb::Plan {
            state: Done as i32,
            ended_ms: 900,
            ..running.clone()
        };
        store.put_plan(&ended).expect("put again");
        assert_eq!(store.plan(&running.plan_id).expect("read"), Some(ended));
        assert_eq!(store.open_plans().expect("open"), [proposed]);
        assert_eq!(store.plans(50).expect("all").len(), 4);
    }

    #[test]
    fn s3001_a_body_that_does_not_decode_is_corrupt() {
        let store = Store::open_in_memory(1).expect("open");
        store
            .conn()
            .execute("INSERT INTO plan (plan_id, state, created_ms, body) VALUES ('p', 1, 1, x'ff')", [])
            .expect("a broken row");
        assert!(matches!(store.plan("p"), Err(StoreError::Corrupt(_))));
        assert!(matches!(store.open_plans(), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn s3001_the_decisions_of_a_workspace_are_kept_in_their_order() {
        let store = Store::open_in_memory(1).expect("open");
        let decision = |question: &str, at_ms: u64| pb::ChiefDecision {
            question: question.into(),
            answer: format!("answer to {question}"),
            at_ms,
        };
        assert!(store.decisions_of("w1").expect("none").is_empty());
        store.add_decision("w1", &decision("second", 20)).expect("add");
        store.add_decision("w1", &decision("first", 10)).expect("add");
        store.add_decision("w1", &decision("third", 20)).expect("add");
        store.add_decision("w2", &decision("other", 5)).expect("add");
        assert_eq!(
            store.decisions_of("w1").expect("of w1"),
            [decision("first", 10), decision("second", 20), decision("third", 20)]
        );
        assert_eq!(store.decisions_of("w2").expect("of w2"), [decision("other", 5)]);
    }

    #[test]
    fn s3001_the_level_and_the_thread_of_a_workspace() {
        let store = Store::open_in_memory(1).expect("open");
        let row = project(&store, "app", false, 5);
        store.insert_project(&row).expect("project");
        let made = workspace(&row.project_id, "caracas");
        store.insert_workspace(&made).expect("workspace");
        // As it was stored: the engine reads 0 as "You steer".
        let read = store.workspace(&made.workspace_id).expect("read").expect("there");
        assert_eq!((read.level, read.chief_thread_id.as_str()), (0, ""));

        store
            .set_workspace_level(&made.workspace_id, pb::WorkspaceLevel::ChiefSteers)
            .expect("level");
        store.set_chief_thread(&made.workspace_id, "thread-1").expect("thread");
        let read = store.workspace(&made.workspace_id).expect("read").expect("there");
        assert_eq!(read.level(), pb::WorkspaceLevel::ChiefSteers);
        assert_eq!(read.chief_thread_id, "thread-1");
        assert_eq!(store.workspaces().expect("all"), std::slice::from_ref(&read));
        assert_eq!(
            store.workspaces_of(&row.project_id).expect("of the project"),
            std::slice::from_ref(&read)
        );

        // A step that read the workspace before the owner took it back
        // writes its other columns, and not the old level.
        store
            .set_workspace_level(&made.workspace_id, pb::WorkspaceLevel::YouSteer)
            .expect("level");
        let stale = pb::Workspace {
            name: "caracas-2".into(),
            ..read.clone()
        };
        store.update_workspace(&stale).expect("update");
        let now = store.workspace(&made.workspace_id).expect("read").expect("there");
        assert_eq!((now.name.as_str(), now.level()), ("caracas-2", pb::WorkspaceLevel::YouSteer));
        assert_eq!(now.chief_thread_id, "thread-1", "the thread stays");
        store.set_chief_thread(&made.workspace_id, "").expect("no thread");
        assert_eq!(
            store.workspace(&made.workspace_id).expect("read").expect("there").chief_thread_id,
            ""
        );

        // One that is made with its level keeps it.
        let steered = pb::Workspace {
            level: pb::WorkspaceLevel::ChiefSteers as i32,
            chief_thread_id: "thread-2".into(),
            ..workspace(&row.project_id, "lima")
        };
        store.insert_workspace(&steered).expect("workspace");
        assert_eq!(store.workspace(&steered.workspace_id).expect("read"), Some(steered));

        assert!(matches!(
            store.set_workspace_level(&new_id(), pb::WorkspaceLevel::ChiefDrafts),
            Err(StoreError::NotFound(_))
        ));
        assert!(matches!(store.set_chief_thread(&new_id(), "t"), Err(StoreError::NotFound(_))));
    }

    #[test]
    fn s3001_chief_of_a_project_is_set_at_its_insert() {
        let store = Store::open_in_memory(1).expect("open");
        assert_eq!(store.chief_project().expect("none"), None);
        let plain = project(&store, "app", false, 5);
        store.insert_project(&plain).expect("project");
        assert_eq!(store.chief_project().expect("none"), None);
        let chief = project(&store, "Chief", true, 9);
        store.insert_project(&chief).expect("chief");
        assert_eq!(store.chief_project().expect("read"), Some(chief.clone()));
        assert_eq!(store.project(&chief.project_id).expect("read"), Some(chief.clone()));
        assert_eq!(store.projects().expect("all"), [plain.clone(), chief.clone()]);
        assert_eq!(store.project_by_main_path(&chief.main_path).expect("by path"), Some(chief.clone()));

        // An update keeps it, whatever the row says.
        let renamed = ProjectRow {
            name: "Chief 2".into(),
            chief: false,
            ..chief.clone()
        };
        store.update_project(&renamed).expect("update");
        let read = store.project(&chief.project_id).expect("read").expect("there");
        assert_eq!((read.name.as_str(), read.chief), ("Chief 2", true));
        let turned = ProjectRow {
            chief: true,
            ..plain.clone()
        };
        store.update_project(&turned).expect("update");
        assert!(!store.project(&plain.project_id).expect("read").expect("there").chief);
    }

    #[test]
    fn s3001_the_author_of_a_prompt_is_stored_with_it() {
        let store = Store::open_in_memory(1).expect("open");
        let row = project(&store, "app", false, 5);
        store.insert_project(&row).expect("project");
        let made = workspace(&row.project_id, "caracas");
        store.insert_workspace(&made).expect("workspace");
        let chat = ChatRow {
            chat_id: new_id(),
            workspace_id: made.workspace_id.clone(),
            agent: "claude".into(),
            account: "a".into(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: 1,
            active_ms: 1,
        };
        store.insert_chat(&chat).expect("chat");
        for (offset, author) in [(0, ""), (100, "chief"), (200, "bastion")] {
            let prompt = ChatPromptRow {
                chat_id: chat.chat_id.clone(),
                prompt_id: new_id(),
                state: pb::PromptState::Accepted,
                segment: 1,
                offset,
                accepted_ms: 7,
                author: author.into(),
            };
            store.insert_chat_prompt(&prompt).expect("insert");
            assert_eq!(store.chat_prompt(&chat.chat_id, &prompt.prompt_id).expect("read"), Some(prompt));
        }
        let authors: Vec<String> = store
            .accepted_chat_prompts(&chat.chat_id)
            .expect("the queue")
            .into_iter()
            .map(|prompt| prompt.author)
            .collect();
        assert_eq!(authors, ["", "chief", "bastion"]);
    }
}
