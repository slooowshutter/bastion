//! CONTRACTS-2.md 6.8 (5 Dec 2026). The table `workspace_group`, the
//! owner's groups of workspaces across every project, and the column
//! `workspace.group_id`. The engine checks the fields; the store keeps what
//! it is given.

use bastion_protocol::pb;
use rusqlite::{OptionalExtension, TransactionBehavior, params};

use crate::{Result, Store, StoreError};

const COLUMNS: &str = "group_id, name, glyph, color, position, created_ms";

fn group_of(row: &rusqlite::Row<'_>) -> Result<pb::WorkspaceGroup> {
    let position: i64 = row.get("position")?;
    let created_ms: i64 = row.get("created_ms")?;
    Ok(pb::WorkspaceGroup {
        group_id: row.get("group_id")?,
        name: row.get("name")?,
        glyph: row.get("glyph")?,
        color: row.get("color")?,
        position: u32::try_from(position).map_err(|_| StoreError::Corrupt(format!("position does not fit a u32: {position}")))?,
        created_ms: u64::try_from(created_ms).map_err(|_| StoreError::Corrupt(format!("created_ms does not fit a u64: {created_ms}")))?,
    })
}

impl Store {
    /// Every group, in the order of `position`, then of `created_ms` and the ID.
    pub fn workspace_groups(&self) -> Result<Vec<pb::WorkspaceGroup>> {
        let sql = format!("SELECT {COLUMNS} FROM workspace_group ORDER BY position, created_ms, group_id");
        let mut stmt = self.conn().prepare(&sql)?;
        stmt.query_and_then([], group_of)?.collect()
    }

    pub fn workspace_group(&self, group_id: &str) -> Result<Option<pb::WorkspaceGroup>> {
        let sql = format!("SELECT {COLUMNS} FROM workspace_group WHERE group_id = ?1");
        let mut stmt = self.conn().prepare(&sql)?;
        let mut rows = stmt.query(params![group_id])?;
        rows.next()?.map(group_of).transpose()
    }

    /// Makes the group, last, at `now_ms`, or changes the name, the glyph
    /// and the color of the group with its ID. `position` and `created_ms`
    /// of `group` are not read. The answer is the group as it is kept.
    pub fn upsert_workspace_group(&self, group: &pb::WorkspaceGroup, now_ms: u64) -> Result<pb::WorkspaceGroup> {
        let now = i64::try_from(now_ms).map_err(|_| StoreError::Invalid(format!("a time that does not fit: {now_ms}")))?;
        self.conn().execute(
            "INSERT INTO workspace_group (group_id, name, glyph, color, position, created_ms)
             VALUES (?1, ?2, ?3, ?4, (SELECT coalesce(max(position) + 1, 0) FROM workspace_group), ?5)
             ON CONFLICT (group_id) DO UPDATE SET name = excluded.name, glyph = excluded.glyph, color = excluded.color",
            params![group.group_id, group.name, group.glyph, group.color, now],
        )?;
        self.workspace_group(&group.group_id)?
            .ok_or_else(|| StoreError::Corrupt(format!("the group {} is not there after its write", group.group_id)))
    }

    /// Removes the group and takes each of its workspaces out of it, in one
    /// transaction. The answer is the IDs of those workspaces. `NotFound`
    /// for no such group.
    pub fn remove_workspace_group(&self, group_id: &str) -> Result<Vec<String>> {
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        if tx.execute("DELETE FROM workspace_group WHERE group_id = ?1", params![group_id])? == 0 {
            return Err(StoreError::NotFound(format!("workspace group {group_id}")));
        }
        let left: Vec<String> = tx
            .prepare("UPDATE workspace SET group_id = '' WHERE group_id = ?1 RETURNING workspace_id")?
            .query_map(params![group_id], |row| row.get(0))?
            .collect::<std::result::Result<_, _>>()?;
        tx.commit()?;
        Ok(left)
    }

    /// Gives each group its place in `group_ids`, from 0, in one
    /// transaction. `Invalid` unless `group_ids` holds every group once.
    /// The answer is the groups whose place changed, in their new order.
    pub fn reorder_workspace_groups(&self, group_ids: &[String]) -> Result<Vec<pb::WorkspaceGroup>> {
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        let mut kept: Vec<String> = tx
            .prepare("SELECT group_id FROM workspace_group")?
            .query_map([], |row| row.get(0))?
            .collect::<std::result::Result<_, _>>()?;
        let mut given = group_ids.to_vec();
        kept.sort();
        given.sort();
        if kept != given {
            return Err(StoreError::Invalid(
                "the new order must hold every group of this host, each once".to_string(),
            ));
        }
        let mut moved = Vec::new();
        for (place, group_id) in group_ids.iter().enumerate() {
            let place = i64::try_from(place).map_err(|_| StoreError::Invalid("too many groups".to_string()))?;
            let changed = tx.execute(
                "UPDATE workspace_group SET position = ?2 WHERE group_id = ?1 AND position <> ?2",
                params![group_id, place],
            )?;
            if changed > 0 {
                moved.push(group_id.clone());
            }
        }
        tx.commit()?;
        moved
            .iter()
            .map(|group_id| {
                self.workspace_group(group_id)?
                    .ok_or_else(|| StoreError::Corrupt(format!("the group {group_id} is not there after its move")))
            })
            .collect()
    }

    /// Puts the workspace in the group, or in none for an empty `group_id`.
    /// `NotFound` for no such workspace or no such group.
    pub fn set_workspace_group(&self, workspace_id: &str, group_id: &str) -> Result<()> {
        let tx = rusqlite::Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        if !group_id.is_empty()
            && tx
                .query_row("SELECT 1 FROM workspace_group WHERE group_id = ?1", params![group_id], |_| Ok(()))
                .optional()?
                .is_none()
        {
            return Err(StoreError::NotFound(format!("workspace group {group_id}")));
        }
        let changed = tx.execute(
            "UPDATE workspace SET group_id = ?2 WHERE workspace_id = ?1",
            params![workspace_id, group_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("workspace {workspace_id}")));
        }
        tx.commit()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use bastion_protocol::ids::new_id;
    use bastion_protocol::pb;

    use crate::{FIRST_ORGANIZATION_ID, Store, StoreError};

    fn group(group_id: &str, name: &str) -> pb::WorkspaceGroup {
        pb::WorkspaceGroup {
            group_id: group_id.into(),
            name: name.into(),
            ..Default::default()
        }
    }

    /// A store with one project and the workspaces `ids`.
    fn store_with(ids: &[&str]) -> Store {
        let store = Store::open_in_memory(1_000).expect("open");
        store
            .conn()
            .execute(
                "INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, \
                 copy_list, shared_folders, rebuildable, created_ms) \
                 VALUES ('p', 'alpha', ?1, 'git', '/x/alpha', 'main', '[]', '[]', '[]', 1)",
                [FIRST_ORGANIZATION_ID],
            )
            .expect("project");
        for (at, id) in ids.iter().enumerate() {
            let workspace = pb::Workspace {
                workspace_id: id.to_string(),
                project_id: "p".into(),
                state: pb::WorkspaceState::Ready as i32,
                created_ms: at as u64,
                ..Default::default()
            };
            store.insert_workspace(&workspace).expect("workspace");
        }
        store
    }

    fn group_of(store: &Store, workspace_id: &str) -> String {
        store.workspace(workspace_id).expect("read").expect("there").group_id
    }

    fn names(store: &Store) -> Vec<(String, u32)> {
        store
            .workspace_groups()
            .expect("read")
            .into_iter()
            .map(|group| (group.name, group.position))
            .collect()
    }

    #[test]
    fn e116_a_new_group_is_last_and_a_change_keeps_its_place_and_time() {
        let store = store_with(&[]);
        let (a, b) = (new_id(), new_id());
        let first = store.upsert_workspace_group(&group(&a, "A"), 10).expect("a");
        assert_eq!((first.position, first.created_ms), (0, 10));
        assert_eq!(store.upsert_workspace_group(&group(&b, "B"), 20).expect("b").position, 1);
        let changed = pb::WorkspaceGroup {
            glyph: "cpu".into(),
            color: "#fff".into(),
            position: 7,
            ..group(&a, "A2")
        };
        let kept = store.upsert_workspace_group(&changed, 30).expect("changed");
        assert_eq!(
            (
                kept.name.as_str(),
                kept.glyph.as_str(),
                kept.color.as_str(),
                kept.position,
                kept.created_ms
            ),
            ("A2", "cpu", "#fff", 0, 10)
        );
        assert_eq!(names(&store), [("A2".into(), 0), ("B".into(), 1)]);
        assert_eq!(store.workspace_group(&b).expect("read").map(|g| g.name), Some("B".into()));
        assert!(store.workspace_group("none").expect("read").is_none());
    }

    #[test]
    fn e116_a_removed_group_empties_its_workspaces_at_once() {
        let store = store_with(&["w1", "w2", "w3"]);
        let (a, b) = (new_id(), new_id());
        store.upsert_workspace_group(&group(&a, "A"), 1).expect("a");
        store.upsert_workspace_group(&group(&b, "B"), 2).expect("b");
        for (workspace, group_id) in [("w1", &a), ("w2", &a), ("w3", &b)] {
            store.set_workspace_group(workspace, group_id).expect("set");
        }
        let mut left = store.remove_workspace_group(&a).expect("removed");
        left.sort();
        assert_eq!(left, ["w1", "w2"]);
        assert_eq!(
            (group_of(&store, "w1"), group_of(&store, "w2"), group_of(&store, "w3")),
            (String::new(), String::new(), b.clone())
        );
        assert_eq!(names(&store), [("B".into(), 1)], "the others keep their place");
        assert!(matches!(store.remove_workspace_group(&a), Err(StoreError::NotFound(_))));
    }

    #[test]
    fn e116_a_reorder_needs_every_group_once() {
        let store = store_with(&[]);
        let ids: Vec<String> = (0..3).map(|_| new_id()).collect();
        for (at, (id, name)) in ids.iter().zip(["A", "B", "C"]).enumerate() {
            store.upsert_workspace_group(&group(id, name), at as u64).expect("made");
        }
        let order = |picks: &[usize]| picks.iter().map(|&i| ids[i].clone()).collect::<Vec<_>>();
        let moved: Vec<String> = store
            .reorder_workspace_groups(&order(&[2, 0, 1]))
            .expect("reordered")
            .into_iter()
            .map(|group| group.name)
            .collect();
        assert_eq!(moved, ["C", "A", "B"], "each moved");
        assert_eq!(names(&store), [("C".into(), 0), ("A".into(), 1), ("B".into(), 2)]);
        let moved = store.reorder_workspace_groups(&order(&[2, 1, 0])).expect("again");
        assert_eq!(
            moved.iter().map(|g| g.name.as_str()).collect::<Vec<_>>(),
            ["B", "A"],
            "C stays first"
        );

        for wrong in [
            order(&[0, 1]),
            order(&[0, 1, 2, 2]),
            order(&[0, 0, 1]),
            vec!["x".into(), ids[1].clone(), ids[2].clone()],
        ] {
            assert!(
                matches!(store.reorder_workspace_groups(&wrong), Err(StoreError::Invalid(_))),
                "{wrong:?}"
            );
        }
        assert_eq!(
            names(&store),
            [("C".into(), 0), ("B".into(), 1), ("A".into(), 2)],
            "nothing changed"
        );
    }

    #[test]
    fn e116_a_group_is_set_kept_by_an_update_and_given_at_the_insert() {
        let store = store_with(&["w1"]);
        let a = new_id();
        store.upsert_workspace_group(&group(&a, "A"), 1).expect("a");
        assert!(matches!(store.set_workspace_group("w1", "none"), Err(StoreError::NotFound(_))));
        assert!(matches!(store.set_workspace_group("none", &a), Err(StoreError::NotFound(_))));
        assert!(matches!(store.set_workspace_group("none", ""), Err(StoreError::NotFound(_))));
        assert_eq!(group_of(&store, "w1"), "");

        store.set_workspace_group("w1", &a).expect("set");
        // A copy from before the group (a long task holds one) does not take it back.
        let mut old = store.workspace("w1").expect("read").expect("there");
        old.group_id.clear();
        old.name = "oslo".into();
        store.update_workspace(&old).expect("update");
        assert_eq!(group_of(&store, "w1"), a);
        store.set_workspace_group("w1", "").expect("none");
        assert_eq!(group_of(&store, "w1"), "");

        let made = pb::Workspace {
            workspace_id: "w2".into(),
            project_id: "p".into(),
            state: pb::WorkspaceState::Creating as i32,
            group_id: a.clone(),
            ..Default::default()
        };
        store.insert_workspace(&made).expect("insert");
        assert_eq!(group_of(&store, "w2"), a);
    }
}
