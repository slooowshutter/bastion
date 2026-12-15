//! CONTRACTS-2.md 6.8 (5 Dec 2026): the owner's groups of workspaces, by
//! theme, across every project of the host. Each change goes to the store
//! first, then to the `host` stream.

use bastion_core::EngineError;
use bastion_core::limits::WORKSPACE_GROUP_NAME_MAX;
use bastion_protocol::ids::is_valid_id;
use bastion_protocol::pb;
use bastion_protocol::pb::host_event::Event;

use crate::engine::{Engine, now_ms, upsert};

/// A glyph or a color of a group: kept as the client sent it, within the
/// limit of a name. Empty is allowed: the client's own.
fn check_mark(what: &str, text: &str) -> Result<(), EngineError> {
    if text.chars().count() > WORKSPACE_GROUP_NAME_MAX || text.chars().any(char::is_control) {
        return Err(EngineError::invalid(format!(
            "the {what} of a group has at most {WORKSPACE_GROUP_NAME_MAX} characters and no control character"
        )));
    }
    Ok(())
}

impl Engine {
    /// `upsert_workspace_group`: a new group, last, or the new name, glyph
    /// and color of one.
    pub(crate) fn upsert_workspace_group(&self, upsert_group: pb::UpsertWorkspaceGroup) -> Result<pb::WorkspaceGroup, EngineError> {
        let group = upsert_group.group.ok_or_else(|| EngineError::invalid("say which group"))?;
        if !is_valid_id(&group.group_id) {
            return Err(EngineError::invalid("the ID of a group is a UUID of version 4"));
        }
        let name = group.name.trim();
        if name.is_empty() || name.chars().count() > WORKSPACE_GROUP_NAME_MAX || name.chars().any(char::is_control) {
            return Err(EngineError::invalid(format!(
                "the name of a group has 1 to {WORKSPACE_GROUP_NAME_MAX} characters and no control character"
            )));
        }
        check_mark("glyph", &group.glyph)?;
        check_mark("color", &group.color)?;
        let group = pb::WorkspaceGroup {
            name: name.to_string(),
            ..group
        };
        let kept = self.store(|s| s.upsert_workspace_group(&group, now_ms()))?;
        self.publish_group(&kept);
        Ok(kept)
    }

    /// `remove_workspace_group`: each of its workspaces is in no group from
    /// then on, and gets its event before the group's.
    pub(crate) fn remove_workspace_group(&self, remove: pb::RemoveWorkspaceGroup) -> Result<(), EngineError> {
        let group_id = remove.group_id;
        for workspace_id in self.store(|s| s.remove_workspace_group(&group_id))? {
            let workspace = self.workspace(&workspace_id)?;
            self.publish_workspace_as(&workspace, true);
        }
        self.registry().publish(|snapshot| {
            snapshot.workspace_groups.retain(|old| old.group_id != group_id);
            Some(Event::WorkspaceGroupRemoved(pb::Removed { id: group_id.clone() }))
        });
        Ok(())
    }

    /// `reorder_workspace_groups`: each group whose place changed gets its
    /// event.
    pub(crate) fn reorder_workspace_groups(&self, reorder: pb::ReorderWorkspaceGroups) -> Result<(), EngineError> {
        for group in self.store(|s| s.reorder_workspace_groups(&reorder.group_ids))? {
            self.publish_group(&group);
        }
        Ok(())
    }

    /// `set_workspace_group`: the workspace in the group, or in none.
    pub(crate) fn set_workspace_group(&self, set: pb::SetWorkspaceGroup) -> Result<pb::Workspace, EngineError> {
        self.store(|s| s.set_workspace_group(&set.workspace_id, &set.group_id))?;
        let workspace = self.workspace(&set.workspace_id)?;
        self.publish_workspace_as(&workspace, true);
        Ok(workspace)
    }

    /// Keep a pin change in order with publications by long-running workspace steps.
    /// The pin alone never changes a group or wakes Chief.
    pub(crate) fn set_workspace_pin(&self, set: pb::SetWorkspacePin) -> Result<pb::Workspace, EngineError> {
        let _line = self.inner.chief.act.publish_line();
        let workspace = self.store(|s| s.set_workspace_pin(&set, now_ms()))?;
        self.registry().publish(|snapshot| {
            if let Some(shown) = snapshot
                .workspaces
                .iter_mut()
                .find(|old| old.workspace_id == workspace.workspace_id)
            {
                shown.pin = workspace.pin;
                Some(Event::WorkspaceUpserted(shown.clone()))
            } else {
                snapshot.workspaces.push(workspace.clone());
                Some(Event::WorkspaceUpserted(workspace.clone()))
            }
        });
        Ok(workspace)
    }

    fn publish_group(&self, group: &pb::WorkspaceGroup) {
        self.registry().publish(|snapshot| {
            upsert(&mut snapshot.workspace_groups, group, |old| old.group_id == group.group_id);
            // The snapshot keeps the order of the host.
            snapshot
                .workspace_groups
                .sort_by(|a, b| (a.position, a.created_ms, &a.group_id).cmp(&(b.position, b.created_ms, &b.group_id)));
            Some(Event::WorkspaceGroupUpserted(group.clone()))
        });
    }
}
