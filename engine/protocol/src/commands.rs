//! The rules of every command, in one table: one row for each arm of
//! `Command.body`. The connection (`bastion-net`) and the engine
//! (`bastion-work`) read their rules here (`Body::rule`), so a new arm is classified in
//! one place, and does not build until it has its row.

use crate::pb::command::Body;

/// Who answers a command.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Answerer {
    /// The registry of the terminals (part 1).
    Registry,
    /// The connection, before the engine: the commands of an approver
    /// (CONTRACTS-7.md 8.1), and the links of the tailnet (CONTRACTS-8.md
    /// 20.1).
    Connection,
    /// The engine above the registry.
    Engine,
}

/// The rules of one command.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CommandRule {
    /// The name of its arm in the schema. An error names a command by it,
    /// never by a field: a field can hold a secret (CONTRACTS-4.md 21.2).
    pub name: &'static str,
    /// The lowest protocol version that has it: 1 for an arm of the frozen
    /// schema of version 1, 2 for every other (CONTRACTS-7.md 2.4).
    pub protocol: u32,
    pub answerer: Answerer,
    /// The engine stores its result for `COMMAND_RESULT_TTL`, for a
    /// command sent again with the same ID (CONTRACTS-2.md section 5).
    pub stored: bool,
    /// The registry of the terminals stores its result for its own
    /// `result_ttl` (CONTRACTS.md section 8.1).
    pub registry_stored: bool,
    /// It runs beside the later commands of its connection, because it can
    /// take long.
    pub beside: bool,
    /// Only an approver sends it (CONTRACTS-8.md 3.2).
    pub needs_approver: bool,
    /// From the device `cli` it is refused with "Use the app.": an agent on
    /// the host speaks as `cli`.
    pub app_only: bool,
}

/// A row of an arm that is new in protocol 2: not in the frozen schema of
/// version 1 (`tests/fixtures/protocol/v1/bastion.proto`). A test of this
/// file checks each row against that schema.
const fn v2(name: &'static str) -> CommandRule {
    CommandRule {
        name,
        protocol: 2,
        answerer: Answerer::Engine,
        stored: false,
        registry_stored: false,
        beside: false,
        needs_approver: false,
        app_only: false,
    }
}

/// A row of an arm of the frozen schema of version 1.
const fn v1(name: &'static str) -> CommandRule {
    CommandRule { protocol: 1, ..v2(name) }
}

impl CommandRule {
    const fn stored(self) -> CommandRule {
        CommandRule { stored: true, ..self }
    }

    const fn registry_stored(self) -> CommandRule {
        CommandRule {
            registry_stored: true,
            ..self
        }
    }

    const fn beside(self) -> CommandRule {
        CommandRule { beside: true, ..self }
    }

    const fn app_only(self) -> CommandRule {
        CommandRule { app_only: true, ..self }
    }

    /// From an approver that is not `cli` only.
    const fn approver(self) -> CommandRule {
        CommandRule {
            needs_approver: true,
            app_only: true,
            ..self
        }
    }

    const fn by(self, answerer: Answerer) -> CommandRule {
        CommandRule { answerer, ..self }
    }
}

impl Body {
    /// The rules of this command.
    pub fn rule(&self) -> CommandRule {
        use Answerer::{Connection, Registry};
        match self {
            Body::OpenTerminal(_) => v1("open_terminal").stored().registry_stored(),
            Body::ResizeTerminal(_) => v1("resize_terminal").by(Registry),
            Body::CloseTerminal(_) => v1("close_terminal").by(Registry).registry_stored(),
            Body::ListTerminals(_) => v1("list_terminals").by(Registry),
            // Part 2 (CONTRACTS-2.md section 5). A clone, git and `gh` take their time.
            Body::ListFolder(_) => v1("list_folder"),
            Body::OpenProject(_) => v1("open_project").stored(),
            Body::ListRepos(_) => v1("list_repos").beside(),
            Body::CloneProject(_) => v1("clone_project").stored().beside(),
            Body::CreateProject(_) => v1("create_project").stored().beside(),
            Body::UpdateProject(_) => v1("update_project"),
            Body::RemoveProject(_) => v1("remove_project").stored(),
            Body::CreateWorkspace(_) => v1("create_workspace").stored(),
            Body::RetryWorkspace(_) => v1("retry_workspace").stored(),
            Body::DiscardWorkspace(_) => v1("discard_workspace").stored().beside(),
            Body::CopyAgain(_) => v1("copy_again").stored().beside(),
            Body::CreateOrganization(_) => v1("create_organization").stored(),
            Body::UpdateOrganization(_) => v1("update_organization"),
            Body::PreferClaudeAccount(_) => v2("prefer_claude_account").stored().app_only(),
            Body::ReadClaudeNewChatMode(_) => v2("read_claude_new_chat_mode").app_only(),
            Body::SetClaudeNewChatMode(_) => v2("set_claude_new_chat_mode").stored().app_only(),
            Body::SetAccountChange(_) => v2("set_account_change").stored().app_only(),
            Body::SetResetDefault(_) => v2("set_reset_default").stored().app_only(),
            Body::ReadResetWindow(_) => v2("read_reset_window").app_only(),
            Body::SetResetWindow(_) => v2("set_reset_window").stored().app_only(),
            Body::ListHabits(_) => v2("list_habits").app_only(),
            Body::ReadHabitActivity(_) => v2("read_habit_activity").app_only(),
            Body::ChangeHabit(_) => v2("change_habit").stored().app_only(),
            Body::ListOwnerMemories(_) => v2("list_owner_memories").app_only(),
            Body::ChangeOwnerMemory(_) => v2("change_owner_memory").stored().app_only(),
            Body::ReadPhoneAlerts(_) => v2("read_phone_alerts").app_only(),
            Body::ChangePhoneAlerts(_) => v2("change_phone_alerts").stored().app_only(),
            Body::ReadReviewAlerts(_) => v2("read_review_alerts").app_only(),
            Body::ChangeReviewAlerts(_) => v2("change_review_alerts").stored().app_only(),
            Body::CreateGitLogin(_) => v1("create_git_login").stored(),
            Body::CheckGitLogin(_) => v1("check_git_login").beside(),
            // Part 3 (CONTRACTS-3.md section 11.1). A process that does not
            // listen takes seconds to stop.
            Body::CreateChat(_) => v1("create_chat").stored(),
            Body::UpdateChat(_) => v1("update_chat"),
            Body::SendPrompt(_) => v1("send_prompt"),
            Body::CancelPrompt(_) => v1("cancel_prompt"),
            Body::InterruptChat(_) => v1("interrupt_chat"),
            Body::CheckedChatAction(_) => v2("checked_chat_action").app_only(),
            Body::AnswerApproval(_) => v1("answer_approval"),
            Body::StopChat(_) => v1("stop_chat").beside(),
            Body::RetryChat(_) => v1("retry_chat"),
            Body::ReadEvents(_) => v1("read_events"),
            Body::ListCheckpoints(_) => v1("list_checkpoints"),
            Body::RestoreCheckpoint(_) => v1("restore_checkpoint").stored().beside(),
            // The third version of CONTRACTS-3.md (sections 15 and 16). A call
            // of the hub can wait many minutes.
            Body::UploadAttachment(_) => v1("upload_attachment"),
            Body::HubCall(_) => v1("hub_call").beside(),
            // Part 6 (the table of CONTRACTS-6.md section 2): git and `gh` take
            // their time, and a big query of the usage too. An archive waits
            // for the agents to stop, and moves files.
            Body::ListFiles(_) => v1("list_files").beside(),
            Body::ReadFile(_) => v1("read_file"),
            Body::WriteFile(_) => v1("write_file").stored(),
            Body::DiffWorkspace(_) => v1("diff_workspace").beside(),
            Body::DiffFile(_) => v1("diff_file").beside(),
            Body::CreatePullRequest(_) => v1("create_pull_request").stored().beside(),
            Body::PreviewArchive(_) => v1("preview_archive").beside(),
            Body::ArchiveWorkspace(_) => v1("archive_workspace").stored().beside(),
            Body::RestoreWorkspace(_) => v1("restore_workspace").stored().beside(),
            Body::DeleteWorkspace(_) => v1("delete_workspace").stored().beside(),
            Body::UsageQuery(_) => v1("usage_query").beside(),
            Body::LimitHistory(_) => v1("limit_history").beside(),
            Body::PushBranch(_) => v1("push_branch").stored().beside(),
            // CONTRACTS-6.md 5.7: `gh`, as above. A merge is the owner's click,
            // and a resend after a cut must not merge twice; an agent on the
            // host speaks as `cli` and merges with `gh` itself (5.6). The
            // two reads are anyone's.
            Body::MergePullRequest(_) => v2("merge_pull_request").stored().beside().app_only(),
            Body::PreparePullMerge(_) => v2("prepare_pull_merge").beside().app_only(),
            Body::ConfirmPullMerge(_) => v2("confirm_pull_merge").stored().beside().app_only(),
            Body::ReadPullRequest(_) => v2("read_pull_request").beside(),
            Body::RefreshPullRequest(_) => v2("refresh_pull_request").beside(),
            // Part 5 (the table of CONTRACTS-5.md section 2): a program of an
            // agent, the files of a workspace, git, a side process. An agent
            // entry names the program that the engine starts, and an allowed
            // project config runs programs outside the sandbox: the app's
            // (CONTRACTS-5.md 3.1, 5.10; lead decision at the merge of part 4).
            Body::UpsertAgent(_) => v1("upsert_agent").app_only(),
            Body::RemoveAgent(_) => v1("remove_agent").app_only(),
            Body::CheckAgent(_) => v1("check_agent").beside(),
            Body::OpenAgentLogin(_) => v1("open_agent_login").stored(),
            Body::ListModels(_) => v1("list_models").beside(),
            Body::AllowProjectConfig(_) => v1("allow_project_config").app_only(),
            Body::RemoveNestedRepo(_) => v1("remove_nested_repo").beside(),
            Body::ReadProjectConfig(_) => v1("read_project_config").beside(),
            // Part 4 (CONTRACTS-4.md section 2, "Only the app changes the
            // tools"): `bastion chat allow` speaks as `cli`, and an agent on
            // the host can run it. A login asks a server, a device command
            // runs.
            Body::UpsertMcpServer(_) => v1("upsert_mcp_server").app_only(),
            Body::RemoveMcpServer(_) => v1("remove_mcp_server").beside().app_only(),
            Body::SetMcpSecret(_) => v1("set_mcp_secret").app_only(),
            Body::McpHeaderKeys(_) => v2("mcp_header_keys").beside().approver(),
            Body::BeginMcpLogin(_) => v1("begin_mcp_login").beside().app_only(),
            Body::FinishMcpLogin(_) => v1("finish_mcp_login").stored().beside().app_only(),
            Body::ReconnectMcpServer(_) => v1("reconnect_mcp_server").beside().app_only(),
            Body::ListChatTools(_) => v1("list_chat_tools").beside(),
            Body::SetToolState(_) => v1("set_tool_state").app_only(),
            Body::UpsertSubagent(_) => v1("upsert_subagent").app_only(),
            Body::RemoveSubagent(_) => v1("remove_subagent").app_only(),
            Body::ReadSubagent(_) => v1("read_subagent").beside(),
            Body::RegisterDevice(_) => v1("register_device"),
            Body::UnregisterDevice(_) => v1("unregister_device"),
            Body::AnswerDeviceRun(_) => v1("answer_device_run"),
            Body::RunDeviceCommand(_) => v1("run_device_command").stored().beside(),
            // Part 7 (CONTRACTS-7.md section 8).
            Body::AnswerPair(_) => v2("answer_pair").by(Connection),
            Body::RegisterPush(_) => v2("register_push"),
            Body::RemovePush(_) => v2("remove_push"),
            Body::SetPresence(_) => v2("set_presence"),
            Body::SetPushKey(_) => v2("set_push_key"),
            Body::BeginPairing(_) => v2("begin_pairing").by(Connection),
            Body::EndPairing(_) => v2("end_pairing").by(Connection),
            // Part 8 (the table of CONTRACTS-8.md 3.1): a move stops agents,
            // packs and unpacks files, and runs git; a chunk is a disk read or
            // an `fsync`. A move is the Mac app's (3.2).
            Body::PreviewMove(_) => v2("preview_move").beside(),
            Body::MoveOutPrepare(_) => v2("move_out_prepare").stored().beside().approver(),
            Body::MoveRead(_) => v2("move_read").beside().approver(),
            Body::MoveOutFinish(_) => v2("move_out_finish").stored().beside().approver(),
            Body::MoveCancel(_) => v2("move_cancel").beside().approver(),
            Body::MoveInBegin(_) => v2("move_in_begin").beside().approver(),
            Body::MoveWrite(_) => v2("move_write").beside().approver(),
            Body::MoveInFinish(_) => v2("move_in_finish").stored().beside().approver(),
            // Search (CONTRACTS-9.md section 1): git or a walk of the folder,
            // up to `SEARCH_TIMEOUT`.
            Body::SearchFiles(_) => v2("search_files").beside(),
            // Part 10 (CONTRACTS-10.md 2.2): the ideas and the feedback are the
            // owner's, and a voice session talks for him. An agent sends
            // feedback only through the hub tool `send_feedback`. The rule of
            // `set_voice_key` from `cli` needs the voice file: `voice.rs`.
            // The start is a call to ElevenLabs, up to `VOICE_START_TIMEOUT`.
            Body::SaveIdea(_) => v2("save_idea").app_only(),
            Body::DeleteIdea(_) => v2("delete_idea").app_only(),
            Body::ListIdeas(_) => v2("list_ideas").app_only(),
            Body::ListFeedback(_) => v2("list_feedback").app_only(),
            Body::UpdateFeedback(_) => v2("update_feedback").app_only(),
            Body::SetVoiceKey(_) => v2("set_voice_key"),
            Body::StartVoice(_) => v2("start_voice").beside().app_only(),
            Body::ReadIdea(_) => v2("read_idea").app_only(),
            // Part 11 (CONTRACTS-11.md, "Protocol rules"): the talks and the
            // voice, by the same rule. The voices are the same call.
            Body::ListTalks(_) => v2("list_talks").app_only(),
            Body::ReadTalk(_) => v2("read_talk").app_only(),
            Body::ReadVoiceSettings(_) => v2("read_voice_settings").app_only(),
            Body::SetVoiceSettings(_) => v2("set_voice_settings").app_only(),
            Body::ListVoices(_) => v2("list_voices").beside().app_only(),
            // Part 23 (CONTRACTS-23.md 1.1): by the same rule.
            Body::ReadVoiceAgent(_) => v2("read_voice_agent").beside().app_only(),
            Body::SetVoiceAgent(_) => v2("set_voice_agent").app_only(),
            Body::ListVoiceProviders(_) => v2("list_voice_providers").beside().app_only(),
            // A key of a provider is a key of the Vault: from an approver.
            Body::SetVoiceProvider(_) => v2("set_voice_provider").beside().approver(),
            Body::RemoveVoiceProvider(_) => v2("remove_voice_provider").approver(),
            Body::PreviewVoice(_) => v2("preview_voice").beside().app_only(),
            // Part 13 (CONTRACTS-13.md 3.1): an agent has the project's files,
            // and the owner's databases are not its tool (rule 1). A walk of the
            // workspace, a session that opens, a statement of up to
            // `DATA_QUERY_TIMEOUT`; and the stop of one, which must not wait
            // behind it (rule 2).
            Body::ListDataConnections(_) => v2("list_data_connections").beside().app_only(),
            Body::ReadDataSchema(_) => v2("read_data_schema").beside().app_only(),
            Body::ReadDataStructure(_) => v2("read_data_structure").beside().app_only(),
            Body::ReadDataRows(_) => v2("read_data_rows").beside().app_only(),
            Body::RunDataQuery(_) => v2("run_data_query").beside().app_only(),
            Body::ReadDataCell(_) => v2("read_data_cell").beside().app_only(),
            Body::StopDataRun(_) => v2("stop_data_run").beside().app_only(),
            // Part 15 (CONTRACTS-15.md, "Protocol rules"): the photos of ideas,
            // by the rule of part 10.
            Body::PutIdeaPhoto(_) => v2("put_idea_photo").app_only(),
            Body::ReadIdeaPhoto(_) => v2("read_idea_photo").app_only(),
            // Part 12 (CONTRACTS-12.md 9.2, 9.3, 9.6, 10.2): what an agent loads,
            // its approval mode and the logs are the owner's; an agent must
            // never change its own mode or read a log.
            Body::ListChatStarts(_) => v2("list_chat_starts"),
            Body::ListAgentInventory(_) => v2("list_agent_inventory").app_only(),
            Body::AgentInventoryAction(_) => v2("agent_inventory_action").app_only(),
            Body::CheckAgentServerCopy(_) => v2("check_agent_server_copy").beside().app_only(),
            Body::FinishAgentSignIn(_) => v2("finish_agent_sign_in").app_only(),
            Body::ListApprovalModes(_) => v2("list_approval_modes"),
            Body::SetApprovalMode(_) => v2("set_approval_mode").app_only(),
            Body::ListLogFiles(_) => v2("list_log_files").app_only(),
            Body::LogFileAction(_) => v2("log_file_action").app_only(),
            Body::SetLogSettings(_) => v2("set_log_settings").app_only(),
            Body::ReadLogFile(_) => v2("read_log_file").app_only(),
            // Part 17 (CONTRACTS-17.md 7.4): the owner's tests are his own.
            Body::AnswerTestItem(_) => v2("answer_test_item").app_only(),
            Body::AnswerCurrentTest(_) => v2("answer_current_test").app_only(),
            Body::ReopenCurrentTest(_) => v2("reopen_current_test").app_only(),
            // Part 18 (CONTRACTS-18.md, "Protocol rules" and "The approver
            // rule"): the keys of the Vault and the sign-in to X are the Mac
            // app's; the rest is the owner's, by the rule of part 10. A sync
            // can read X for up to `X_SYNC_WAIT`, and a sign-in waits for X.
            Body::ListVault(_) => v2("list_vault").app_only(),
            Body::ChangeVaultPool(_) => v2("change_vault_pool").beside().approver(),
            Body::SetVaultKey(_) => v2("set_vault_key").approver(),
            Body::RemoveVaultKey(_) => v2("remove_vault_key").approver(),
            Body::BeginXLogin(_) => v2("begin_x_login").approver(),
            Body::FinishXLogin(_) => v2("finish_x_login").beside().approver(),
            Body::SignOutX(_) => v2("sign_out_x").approver(),
            Body::ReadXAccount(_) => v2("read_x_account").app_only(),
            Body::SyncX(_) => v2("sync_x").beside().app_only(),
            Body::ListXPosts(_) => v2("list_x_posts").app_only(),
            Body::ReadXMedia(_) => v2("read_x_media").app_only(),
            Body::StartBuild(_) => v2("start_build").app_only(),
            Body::ListAsks(_) => v2("list_asks").app_only(),
            // CONTRACTS-18.md 11.3: the owner's marks, from any of his devices.
            Body::MarkXPost(_) => v2("mark_x_post").app_only(),
            // CONTRACTS-3.md section 18.
            Body::SteerPrompt(_) => v2("steer_prompt"),
            // Part 32 (CONTRACTS-32.md section 2): the icon is the owner's
            // arrangement, as `update_project`: any device may set it. A list
            // runs `git ls-files`, and a read can be large: both beside.
            Body::ListProjectIcons(_) => v2("list_project_icons").beside(),
            Body::ReadProjectIconFile(_) => v2("read_project_icon_file").beside(),
            Body::SetProjectIcon(_) => v2("set_project_icon"),
            // Part 19 (CONTRACTS-8.md 19.1): `sysctl`, `ps`, `pmset`,
            // `fdesetup` and `defaults`, each up to `MACHINE_READ_TIMEOUT`.
            // An agent on the host speaks as `cli`: it may read the health,
            // and never restart the Mac or change how it sleeps.
            Body::ReadMachineHealth(_) => v2("read_machine_health").beside(),
            Body::ReadMachineLoad(_) => v2("read_machine_load").beside().app_only(),
            Body::ReadMachineFacts(_) => v2("read_machine_facts").beside().app_only(),
            Body::ReadBranchCommits(_) => v2("read_branch_commits").beside().app_only(),
            Body::ReadWorkspaceActivity(_) => v2("read_workspace_activity").beside().app_only(),
            Body::ReadTurnPreview(_) => v2("read_turn_preview").beside().app_only(),
            Body::ReadRecentTools(_) => v2("read_recent_tools").beside().app_only(),
            Body::ReadChatPreview(_) => v2("read_chat_preview").beside().app_only(),
            Body::ReadRecentTurns(_) => v2("read_recent_turns").beside().app_only(),
            Body::ReadProjectMerges(_) => v2("read_project_merges").beside().app_only(),
            Body::ReadChiefAnswers(_) => v2("read_chief_answers").beside().app_only(),
            Body::RunWorkspaceCommand(_) => v2("run_workspace_command").stored().approver(),
            Body::CheckWorkspaceCommand(_) => v2("check_workspace_command").stored().beside().approver(),
            Body::ReadProjectPrompt(_) => v2("read_project_prompt").approver(),
            Body::SetProjectPrompt(_) => v2("set_project_prompt").stored().approver(),
            Body::ReadWorkspaceArtifact(_) => v2("read_workspace_artifact").beside().app_only(),
            Body::ListSavedArtifacts(_) => v2("list_saved_artifacts").beside().app_only(),
            Body::ReadSavedArtifact(_) => v2("read_saved_artifact").beside().app_only(),
            Body::ChangeSavedArtifact(_) => v2("change_saved_artifact").app_only(),
            Body::ListArchivedArtifacts(_) => v2("list_archived_artifacts").beside().app_only(),
            Body::ReadArchivedArtifact(_) => v2("read_archived_artifact").beside().app_only(),
            Body::SaveArchivedArtifact(_) => v2("save_archived_artifact").app_only(),
            Body::ListRedisSources(_) => v2("list_redis_sources").beside().app_only(),
            Body::ScanRedis(_) => v2("scan_redis").beside().app_only(),
            Body::ReadRedisKey(_) => v2("read_redis_key").beside().app_only(),
            Body::ReadRedisEntries(_) => v2("read_redis_entries").beside().app_only(),
            Body::ReadRedisServer(_) => v2("read_redis_server").beside().app_only(),
            Body::ReadRedisSlowLog(_) => v2("read_redis_slow_log").beside().app_only(),
            Body::ReadRedisMetadata(_) => v2("read_redis_metadata").beside().app_only(),
            Body::ReadRedisStream(_) => v2("read_redis_stream").beside().app_only(),
            Body::SetKeepAwake(_) => v2("set_keep_awake").beside().app_only(),
            Body::RestartMachine(_) => v2("restart_machine").beside().app_only(),
            Body::CancelRestart(_) => v2("cancel_restart").beside().app_only(),
            // CONTRACTS-2.md 6.7: a title is the owner's, as `update_chat`'s
            // title: any device may set it.
            Body::RenameWorkspace(_) => v2("rename_workspace"),
            // CONTRACTS-2.md 6.8: the groups are the owner's arrangement, as
            // a title: any device may change them.
            Body::UpsertWorkspaceGroup(_) => v2("upsert_workspace_group"),
            Body::RemoveWorkspaceGroup(_) => v2("remove_workspace_group"),
            Body::ReorderWorkspaceGroups(_) => v2("reorder_workspace_groups"),
            Body::SetWorkspaceGroup(_) => v2("set_workspace_group"),
            Body::SetWorkspacePin(_) => v2("set_workspace_pin").stored().app_only(),
            // Part 20 (CONTRACTS-8.md 20.1): the connection layer answers
            // them, beside the later commands: it alone knows which device
            // is connected from where. It refuses a test from the device
            // `cli`: a test sends up to hundreds of MB to a phone.
            Body::ReadTailnet(_) => v2("read_tailnet").by(Connection).beside(),
            Body::TestLink(_) => v2("test_link").by(Connection).beside().app_only(),
            // Part 21 (CONTRACTS-8.md 21.1): `plutil`, `launchctl` and two
            // reads of TCC.db, each up to `MACHINE_READ_TIMEOUT`. The list is
            // the owner's: it names his folders and what macOS lets the
            // engine do.
            Body::ReadAccess(_) => v2("read_access").beside().app_only(),
            // Part 26 (CONTRACTS-26.md section 4): Phone Bridge.
            Body::RegisterPhone(_) => v2("register_phone"),
            Body::UnregisterPhone(_) => v2("unregister_phone"),
            Body::AnswerPhoneQuery(_) => v2("answer_phone_query"),
            // Part 30 (CONTRACTS-30.md 2.3): an agent of a workspace can run
            // the `bastion` command line, and must not raise a level, send a
            // draft, answer an item or start a plan. Nor make Chief's
            // project (4.3, card E3010): `open_chief` is the app's.
            Body::OpenChief(_) => v2("open_chief").app_only(),
            Body::SetWorkspaceLevel(_) => v2("set_workspace_level").app_only(),
            Body::DecideChiefAction(_) => v2("decide_chief_action").app_only(),
            Body::AnswerChiefItem(_) => v2("answer_chief_item").app_only(),
            Body::AnswerCurrentChiefItem(_) => v2("answer_current_chief_item").app_only(),
            Body::ReadPlan(_) => v2("read_plan"),
            Body::ListPlans(_) => v2("list_plans"),
            Body::ChangePlan(_) => v2("change_plan").app_only(),
            Body::ChangeReportedPlan(_) => v2("change_reported_plan").app_only(),
            Body::StartReportedPlan(_) => v2("start_reported_plan").app_only(),
            Body::ResolveWorkerAttempt(_) => v2("resolve_worker_attempt").app_only(),
            Body::ReadChiefWork(_) => v2("read_chief_work").beside().app_only(),
            Body::ChangeChiefRequest(_) => v2("change_chief_request").app_only(),
            Body::StartPlan(_) => v2("start_plan").app_only(),
            Body::StopPlan(_) => v2("stop_plan").app_only(),
        }
    }
}

#[cfg(test)]
mod tests {
    use std::collections::HashSet;

    use prost::Message;

    use super::*;
    use crate::pb;

    /// The arms of `Command.body` in a schema file: name and field number.
    fn command_arms(path: &str) -> Vec<(String, u32)> {
        let file = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(path);
        let text = std::fs::read_to_string(&file).unwrap_or_else(|error| panic!("{}: {error}", file.display()));
        let start = text.find("message Command {").expect("the message Command");
        let oneof = &text[start..];
        let oneof = &oneof[..oneof.find("\n  }").expect("the end of its oneof")];
        oneof
            .lines()
            .filter_map(|line| {
                let line = line.trim().strip_suffix(';')?;
                let (field, number) = line.split_once(" = ")?;
                let name = field.split_whitespace().nth(1)?;
                Some((name.to_string(), number.parse().ok()?))
            })
            .filter(|(name, _)| name != "command_id")
            .collect()
    }

    /// The body of the arm `number`, with its message empty, as prost reads
    /// it from the wire.
    fn body_of(number: u32) -> Body {
        let mut wire = Vec::new();
        prost::encoding::encode_key(number, prost::encoding::WireType::LengthDelimited, &mut wire);
        wire.push(0);
        let command = pb::Command::decode(wire.as_slice()).unwrap_or_else(|error| panic!("arm {number}: {error}"));
        command.body.unwrap_or_else(|| panic!("arm {number} is no arm of the body"))
    }

    /// Every arm of the schema has its row, with its own name, and protocol
    /// 1 exactly for the arms of the frozen schema of version 1
    /// (CONTRACTS-7.md 2.4): a new arm never reaches a client of version 1.
    #[test]
    fn fix_net_every_arm_has_its_row() {
        let arms = command_arms("../../proto/bastion/v1/bastion.proto");
        assert!(arms.len() > 100, "only {} arms read from the schema", arms.len());
        let old: HashSet<String> = command_arms("../../tests/fixtures/protocol/v1/bastion.proto")
            .into_iter()
            .map(|(name, _)| name)
            .collect();
        assert!(old.contains("run_device_command") && !old.contains("answer_pair"), "{old:?}");
        for (name, number) in &arms {
            let row = body_of(*number).rule();
            assert_eq!(row.name, name, "arm {number}");
            let protocol = if old.contains(name) { 1 } else { 2 };
            assert_eq!(row.protocol, protocol, "{name}");
        }
    }

    /// CONTRACTS-30.md 2.3: the nine commands of Chief, each with its arm,
    /// its name and its rule. Protocol 2, answered by the engine; app only
    /// where an agent of a workspace must not send it from the command line
    /// (`open_chief` too since 4.3 of commit a55ad0ed, card E3010).
    #[test]
    fn s3001_the_rules_of_the_nine_commands() {
        let table = [
            (300, "open_chief", true),
            (301, "set_workspace_level", true),
            (302, "decide_chief_action", true),
            (303, "answer_chief_item", true),
            (304, "read_plan", false),
            (305, "list_plans", false),
            (306, "change_plan", true),
            (307, "start_plan", true),
            (308, "stop_plan", true),
        ];
        let arms = command_arms("../../proto/bastion/v1/bastion.proto");
        let of_part_30: Vec<(String, u32)> = arms.into_iter().filter(|(_, number)| (300..=319).contains(number)).collect();
        let expected: Vec<(String, u32)> = table.iter().map(|(number, name, _)| (name.to_string(), *number)).collect();
        assert_eq!(of_part_30, expected, "the arms 300 to 319 of the schema");
        for (number, name, app_only) in table {
            let row = body_of(number).rule();
            let rule = CommandRule { app_only, ..v2(name) };
            assert_eq!(row, rule, "{name}");
            assert_eq!(
                (row.protocol, row.answerer, row.stored, row.beside, row.needs_approver),
                (2, Answerer::Engine, false, false, false),
                "{name}"
            );
        }
    }

    /// The registry stores the results of exactly the two commands of
    /// CONTRACTS.md section 8.1.
    #[test]
    fn fix_agents_engine_the_registry_stores_open_and_close_only() {
        let stored: Vec<&str> = command_arms("../../proto/bastion/v1/bastion.proto")
            .iter()
            .map(|(_, number)| body_of(*number).rule())
            .filter(|row| row.registry_stored)
            .map(|row| row.name)
            .collect();
        assert_eq!(stored, ["open_terminal", "close_terminal"]);
    }
}
