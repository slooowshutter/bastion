-- Conductor for Mac. Definitions only. Load into an empty SQLite database.
BEGIN;

CREATE TABLE _sqlx_migrations (
    version BIGINT PRIMARY KEY,
    description TEXT NOT NULL,
    installed_on TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    success BOOLEAN NOT NULL,
    checksum BLOB NOT NULL,
    execution_time BIGINT NOT NULL
);

CREATE TABLE assets (
                    id TEXT PRIMARY KEY,
                    uploader_user_id TEXT,
                    storage_key TEXT NOT NULL,
                    content_type TEXT,
                    byte_size INTEGER CHECK (byte_size IS NULL OR byte_size >= 0),
                    etag TEXT,
                    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'materializing', 'ready', 'deleted')),
                    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    deleted_at TEXT,
                    original_name TEXT,
                    media_kind TEXT,
                    width INTEGER,
                    height INTEGER,
                    CHECK ((width IS NULL AND height IS NULL) OR (width IS NOT NULL AND height IS NOT NULL AND width > 0 AND height > 0))
                );

CREATE TABLE attachments (
                    id TEXT PRIMARY KEY,
                    type TEXT,
                    original_name TEXT,
                    path TEXT,
                    is_loading INTEGER DEFAULT 0,
                    session_id TEXT,
                    session_message_id TEXT,
                    is_draft INTEGER DEFAULT 1,
                    created_at TEXT NOT NULL DEFAULT (datetime('now'))
                , comment_id TEXT, width INTEGER, height INTEGER, asset_id TEXT);

CREATE TABLE commit_checks (
                    id TEXT PRIMARY KEY,
                    pull_request_repository TEXT,
                    sha TEXT,
                    source TEXT,
                    check_run_id INTEGER,
                    name TEXT,
                    workflow_name TEXT,
                    status TEXT,
                    conclusion TEXT,
                    details_url TEXT,
                    started_at TEXT,
                    completed_at TEXT,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE connected_apps (
                    user_id TEXT,
                    client_id TEXT,
                    name TEXT,
                    access TEXT,
                    last_connected_at TEXT, revoked_at TEXT,
                    PRIMARY KEY (user_id, client_id)
                );

CREATE TABLE favorite_models (
                    organization_id TEXT,
                    user_id TEXT,
                    id TEXT,
                    position INTEGER,
                    configuration TEXT,
                    created_at TEXT,
                    updated_at TEXT,
                    version INTEGER DEFAULT 1,
                    PRIMARY KEY (organization_id, user_id, id)
                );

CREATE TABLE grants (
                    id TEXT PRIMARY KEY,
                    resource_type TEXT,
                    resource_id TEXT,
                    group_id TEXT,
                    role TEXT,
                    origin TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE harness_accounts (
                    id TEXT PRIMARY KEY,
                    user_id TEXT,
                    harness TEXT,
                    name TEXT,
                    kind TEXT,
                    position INTEGER,
                    enabled INTEGER DEFAULT 1,
                    email TEXT,
                    plan TEXT,
                    organization_name TEXT,
                    secret_id TEXT,
                    connection_state TEXT DEFAULT 'unchecked',
                    connection_message TEXT,
                    checked_at TEXT,
                    usage TEXT,
                    usage_read_at TEXT,
                    usage_paused_until TEXT,
                    usage_failed_at TEXT,
                    limited_until TEXT,
                    limit_reset_known INTEGER,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    version INTEGER DEFAULT 1
                , models TEXT, models_read_at TEXT, models_failed_at TEXT);

CREATE TABLE local_conductor_decision_options (
                    decision_id TEXT,
                    option_key TEXT,
                    position INTEGER,
                    label TEXT,
                    detail TEXT,
                    asset_id TEXT,
                    chosen INTEGER DEFAULT 0,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    PRIMARY KEY (decision_id, option_key)
                );

CREATE TABLE local_conductor_decision_workers (
                    decision_id TEXT,
                    worker_session_id TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    PRIMARY KEY (decision_id, worker_session_id)
                );

CREATE TABLE local_conductor_decisions (
                    id TEXT PRIMARY KEY,
                    conductor_id TEXT,
                    number INTEGER,
                    key TEXT,
                    state TEXT,
                    question TEXT,
                    context TEXT,
                    priority TEXT,
                    allow_text INTEGER,
                    multi_select INTEGER,
                    recommended_option_key TEXT,
                    default_option_key TEXT,
                    asset_id TEXT,
                    deadline_at TEXT,
                    resolved_at TEXT,
                    resolved_by_user_id TEXT,
                    answer_text TEXT,
                    withdrawal_reason TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                , artifact_id TEXT, artifact_version INTEGER);

CREATE TABLE local_conductor_message_workers (
                    session_id TEXT,
                    message_id TEXT,
                    worker_session_id TEXT,
                    source TEXT,
                    removed_at TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    PRIMARY KEY (session_id, message_id, worker_session_id)
                );

CREATE TABLE local_conductor_signals (
                    conductor_id TEXT,
                    key TEXT,
                    text TEXT,
                    wakes INTEGER,
                    worker_session_id TEXT,
                    message_id TEXT,
                    delivered_at TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    PRIMARY KEY (conductor_id, key)
                );

CREATE TABLE local_conductor_worker_loadout_models (
                    loadout_id TEXT,
                    id TEXT,
                    position INTEGER,
                    configuration TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    PRIMARY KEY (loadout_id, id)
                );

CREATE TABLE local_conductor_worker_loadouts (
                    id TEXT PRIMARY KEY,
                    name TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE local_conductors (
                    id TEXT PRIMARY KEY,
                    session_id TEXT,
                    name TEXT,
                    avatar TEXT,
                    guideline TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                , worker_loadout_id TEXT, is_onboarding INTEGER DEFAULT 0);

CREATE TABLE local_workspace_deletion_tombstones (
                    workspace_id TEXT,
                    revision INTEGER,
                    deleted_at TEXT
                , organization_id TEXT);

CREATE TABLE local_workspace_number_counters (
                    organization_id TEXT PRIMARY KEY,
                    last_workspace_number INTEGER DEFAULT 0,
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE local_workspace_revision_counters (
                    organization_id TEXT PRIMARY KEY,
                    latest_revision INTEGER,
                    pruned_through_revision INTEGER DEFAULT 0
                );

CREATE TABLE mcp_server_repository_exclusions (
                    id TEXT PRIMARY KEY,
                    mcp_server_id TEXT,
                    repository_id TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE mcp_servers (
                    id TEXT PRIMARY KEY,
                    user_id TEXT,
                    name TEXT,
                    url TEXT,
                    auth_type TEXT,
                    oauth_client_id TEXT,
                    oauth_status TEXT,
                    oauth_status_detail TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                , headers_secret_id TEXT, oauth_tokens_secret_id TEXT, oauth_client_secret_id TEXT);

CREATE TABLE migration_rollbacks (
                    version INTEGER PRIMARY KEY,
                    down_sql TEXT NOT NULL
                );

CREATE TABLE navigation_section_memberships (
                    id TEXT PRIMARY KEY,
                    section_id TEXT NOT NULL,
                    workspace_id TEXT NOT NULL,
                    created_at TEXT NOT NULL
                , version INTEGER DEFAULT 1, updated_at TEXT, position INTEGER);

CREATE TABLE navigation_sections (
                    id TEXT PRIMARY KEY,
                    organization_id TEXT NOT NULL,
                    user_id TEXT NOT NULL,
                    name TEXT NOT NULL,
                    icon_name TEXT,
                    sort_order INTEGER NOT NULL,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                , emoji TEXT, kind TEXT, version INTEGER DEFAULT 1, snapshot_changed_at TEXT);

CREATE TABLE principal_groups (
                    id TEXT PRIMARY KEY,
                    organization_id TEXT,
                    kind TEXT,
                    subject_kind TEXT,
                    subject_id TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE project_repositories (
                    id TEXT PRIMARY KEY,
                    project_id TEXT,
                    repository_id TEXT,
                    position INTEGER,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE projects (
                    id TEXT PRIMARY KEY,
                    kind TEXT,
                    display_name TEXT,
                    storage_name TEXT,
                    icon TEXT,
                    display_order INTEGER DEFAULT 0,
                    hidden INTEGER DEFAULT 0,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                , alias_name TEXT, organization_id TEXT);

CREATE TABLE pull_requests (
                    id TEXT PRIMARY KEY,
                    pull_request_repository TEXT,
                    number INTEGER,
                    state TEXT,
                    is_draft INTEGER,
                    title TEXT,
                    url TEXT,
                    body TEXT,
                    author_login TEXT,
                    author_avatar_url TEXT,
                    head_ref TEXT,
                    head_sha TEXT,
                    base_ref TEXT,
                    base_sha TEXT,
                    merge_state_status TEXT,
                    review_decision TEXT,
                    viewer_permission TEXT,
                    viewer_did_author INTEGER,
                    viewer_latest_review_sha TEXT,
                    auto_merge_enabled INTEGER,
                    nested_lists TEXT,
                    remote_updated_at TEXT,
                    fetched_at TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                , github_repository_id INTEGER, viewer_can_enable_auto_merge INTEGER);

CREATE TABLE repos (
                    id TEXT PRIMARY KEY,
                    remote_url TEXT,
                    name TEXT,
                    default_branch TEXT DEFAULT 'main',
                    root_path TEXT,
                    setup_script TEXT,
                    created_at TEXT NOT NULL DEFAULT (datetime('now')),
                    updated_at TEXT NOT NULL DEFAULT (datetime('now'))
                , storage_version INTEGER DEFAULT 1, archive_script TEXT, display_order INTEGER DEFAULT 0, run_script TEXT, run_script_mode TEXT DEFAULT 'concurrent', remote TEXT, custom_prompt_code_review TEXT, custom_prompt_create_pr TEXT, custom_prompt_rename_branch TEXT, conductor_config TEXT, custom_prompt_general TEXT, icon TEXT, hidden INTEGER DEFAULT 0, custom_prompt_fix_errors TEXT, custom_prompt_resolve_merge_conflicts TEXT, file_include_globs TEXT, spotlight_testing INTEGER DEFAULT 0, version INTEGER DEFAULT 1, lifecycle_step TEXT, failure_code TEXT, failure_reason TEXT, failure_phase TEXT, root_missing INTEGER, display_name TEXT, legacy_storage_version INTEGER, organization_id TEXT);

CREATE TABLE review_comments (
                    id TEXT PRIMARY KEY,
                    workspace_id TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT,
                    updated_at TEXT,
                    review_ready_at TEXT,
                    remote_updated_at TEXT,
                    edited_at TEXT,
                    file_path TEXT,
                    line_number INTEGER,
                    end_line_number INTEGER,
                    body TEXT,
                    state TEXT,
                    location TEXT,
                    remote_url TEXT,
                    author TEXT,
                    author_avatar_url TEXT,
                    thread_id TEXT,
                    reply_to_comment_id TEXT,
                    suggestion_base_code TEXT,
                    is_outdated INTEGER,
                    is_resolved INTEGER
                , provider TEXT, kind TEXT, remote_id TEXT);

CREATE TABLE runner_environments (
                    id TEXT PRIMARY KEY,
                    organization_id TEXT,
                    user_id TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE secrets (
                    id TEXT PRIMARY KEY,
                    scope TEXT,
                    key TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE session_events (
                    session_id TEXT,
                    session_index INTEGER,
                    event_id TEXT,
                    event_type TEXT,
                    content TEXT,
                    received_at TEXT
                , reverted_at TEXT);

CREATE TABLE session_message_inbox_state (
                    session_id TEXT PRIMARY KEY,
                    generation INTEGER DEFAULT 1,
                    next_position INTEGER DEFAULT 1,
                    paused_at TEXT,
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                , pause_reason TEXT);

CREATE TABLE session_messages (
                    id TEXT PRIMARY KEY,
                    session_id TEXT,
                    role TEXT,
                    content TEXT,
                    created_at TEXT NOT NULL DEFAULT (datetime('now'))
                , sent_at TEXT, full_message TEXT, cancelled_at TEXT, model TEXT, sdk_message_id TEXT, last_assistant_message_id TEXT, turn_id TEXT, is_resumable_message INTEGER, queue_order INTEGER, sender_id TEXT, sender_session_id TEXT, sender_api_key_name TEXT, sender_source TEXT, sender_turn_id TEXT, sender_message_id TEXT);

CREATE TABLE session_messages_inbox (
                    id TEXT PRIMARY KEY,
                    session_id TEXT,
                    sender_user_id TEXT,
                    delivery_attempt_id TEXT,
                    delivery_payload TEXT,
                    config TEXT,
                    delivery_mode TEXT DEFAULT 'steer',
                    position INTEGER,
                    revision INTEGER DEFAULT 1,
                    delivery_status TEXT DEFAULT 'pending',
                    received_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    claimed_at TEXT,
                    claim_session_event_watermark INTEGER,
                    ingested_at TEXT,
                    ingested_session_index INTEGER,
                    edit_hold_id TEXT,
                    edit_hold_sender_user_id TEXT,
                    edit_hold_expires_at TEXT,
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                , sender_app_client_id TEXT);

CREATE TABLE session_state (
                    session_id TEXT PRIMARY KEY,
                    live_state TEXT,
                    live_state_updated_at TEXT,
                    config TEXT,
                    config_updated_at TEXT
                , agent_launcher_user_id TEXT);

CREATE TABLE session_transcript_messages (
                    session_id TEXT,
                    message_id TEXT,
                    role TEXT,
                    turn_id TEXT,
                    session_index INTEGER,
                    message_index INTEGER,
                    content_session_index INTEGER,
                    sdk_message_id TEXT,
                    sent_at TEXT, kind TEXT, tool_name TEXT, tool_use_id TEXT, parent_tool_use_id TEXT, is_error INTEGER, model TEXT, input_tokens INTEGER, output_tokens INTEGER, cache_read_tokens INTEGER, cache_creation_tokens INTEGER, fast_mode_state TEXT, label TEXT,
                    PRIMARY KEY (session_id, message_id)
                );

CREATE TABLE session_transcript_state (
                    session_id TEXT PRIMARY KEY,
                    normalizer_version INTEGER,
                    from_index INTEGER,
                    through_index INTEGER
                , compaction_index INTEGER);

CREATE TABLE "sessions" (
                        id TEXT PRIMARY KEY,
                        status TEXT DEFAULT 'idle',
                        claude_session_id TEXT,
                        unread_count INTEGER DEFAULT 0,
                        freshly_compacted INTEGER DEFAULT 0,
                        context_token_count INTEGER DEFAULT 0,
                        created_at TEXT NOT NULL DEFAULT (datetime('now')),
                        updated_at TEXT NOT NULL DEFAULT (datetime('now'))
                    , is_compacting INTEGER DEFAULT 0, model TEXT, permission_mode TEXT DEFAULT 'default', DEPRECATED_thinking_level TEXT DEFAULT 'NONE', last_user_message_at TEXT, resume_session_at TEXT, workspace_id TEXT, is_hidden INTEGER DEFAULT 0, agent_type, title TEXT DEFAULT 'Untitled', context_used_percent FLOAT, DEPRECATED_thinking_enabled INTEGER DEFAULT 1, codex_thinking_level TEXT, fast_mode INTEGER DEFAULT 0, agent_personality TEXT, claude_effort_level TEXT, feed_offset INTEGER, queue_paused_at TEXT, remote_archived_at TEXT, acp_config TEXT, last_message_at TEXT, created_by_session_id TEXT, created_by_turn_id TEXT, closed_at TEXT, created_by_message_id TEXT, estimated_cost_usd REAL, total_tokens INTEGER, version INTEGER DEFAULT 1, creator_user_id TEXT, activity_phrase TEXT, computer_use_enabled INTEGER DEFAULT 0, created_by_app_client_id TEXT, harness_account_id TEXT, conductor_id TEXT, conductor_chat_state TEXT, cyber_access TEXT);

CREATE TABLE settings (
                    scope TEXT DEFAULT 'installation',
                    parameter TEXT DEFAULT '',
                    key TEXT,
                    entry TEXT DEFAULT '',
                    value TEXT,
                    secret_id TEXT,
                    version INTEGER DEFAULT 1,
                    value_changed_at TEXT,
                    deprecated_at TEXT,
                    ignores_lower_scopes INTEGER,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    PRIMARY KEY (scope, parameter, key, entry)
                );

CREATE TABLE symlinks_pending_deletion (
                    id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))),
                    path TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    organization_id TEXT,
                    workspace_id TEXT,
                    target_path TEXT
                );

CREATE TABLE workspace_checkouts (
                    id TEXT PRIMARY KEY,
                    workspace_id TEXT,
                    repository_id TEXT,
                    path TEXT,
                    position INTEGER,
                    branch TEXT,
                    initialization_parent_branch TEXT,
                    intended_target_branch TEXT,
                    archive_commit TEXT,
                    pr_title TEXT,
                    pr_description TEXT,
                    branch_detached INTEGER,
                    derived_status TEXT DEFAULT 'in-progress',
                    lifecycle_step TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                , upstream_branch TEXT, upstream_remote_url TEXT);

CREATE TABLE workspace_ios_simulator_device_picks (
                    workspace_id TEXT PRIMARY KEY,
                    udid TEXT,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE workspace_links (
                    id TEXT PRIMARY KEY,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    organization_id TEXT,
                    source_workspace_id TEXT,
                    kind TEXT,
                    target_workspace_id TEXT,
                    directory_path TEXT,
                    position INTEGER
                );

CREATE TABLE workspace_pull_requests (
                    id TEXT PRIMARY KEY,
                    organization_id TEXT,
                    workspace_id TEXT,
                    repository_id TEXT,
                    pull_request_repository TEXT,
                    number INTEGER,
                    url TEXT,
                    link_source TEXT,
                    linked_at TEXT,
                    unlinked_at TEXT,
                    version INTEGER DEFAULT 1,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                , github_repository_id INTEGER);

CREATE TABLE workspace_temporary_resources (
                    id TEXT PRIMARY KEY,
                    workspace_id TEXT,
                    environment TEXT,
                    kind TEXT,
                    external_id TEXT,
                    payload TEXT,
                    created_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                    updated_at TEXT DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
                );

CREATE TABLE workspaces (
                    local_id TEXT PRIMARY KEY,
                    project_id TEXT,
                    DEPRECATED_city_name TEXT,
                    directory_name TEXT,
                    DEPRECATED_archived INTEGER DEFAULT 0,
                    active_session_id TEXT,
                    branch TEXT,
                    created_at TEXT NOT NULL DEFAULT (datetime('now')),
                    updated_at TEXT NOT NULL DEFAULT (datetime('now'))
                , unread INTEGER DEFAULT 0, placeholder_branch_name TEXT, state TEXT DEFAULT 'active', initialization_parent_branch TEXT, big_terminal_mode INTEGER DEFAULT 0, setup_log_path TEXT, initialization_log_path TEXT, initialization_files_copied INTEGER, pinned_at TEXT, notes TEXT, intended_target_branch TEXT, manual_status TEXT, derived_status TEXT DEFAULT 'in-progress', archive_commit TEXT, pr_title TEXT, pr_description TEXT, secondary_directory_name TEXT, hosting_server_url TEXT, sandbox_provider TEXT, workspace_path TEXT, user_set_workspace_name INTEGER DEFAULT 0, user_set_branch_name INTEGER DEFAULT 0, workspace_name TEXT, permission_level TEXT, creator_user_id TEXT, remote_file_sync_enabled INTEGER DEFAULT 0, creator_client_id TEXT, organization_id TEXT, assignee_user_id TEXT, watcher_user_ids TEXT, workspace_template_id TEXT, is_computer_admin INTEGER NOT NULL DEFAULT 0, auto_forward_enabled INTEGER DEFAULT 1, restricted INTEGER, access_level TEXT, number INTEGER, port_forwarding_enabled INTEGER DEFAULT 0, id TEXT, revision INTEGER, last_activity_at TEXT, created_by_session_id TEXT, created_by_turn_id TEXT, version INTEGER DEFAULT 1, created_by_message_id TEXT, lifecycle_step TEXT, failure_reason TEXT, failure_phase TEXT, setup_script_failure_reason TEXT, failure_code TEXT, lifecycle_warning TEXT, branch_detached INTEGER, root_ownership TEXT, fork_source_session_id TEXT, fork_source_turn_id TEXT, transfer_source_cloud_workspace_id TEXT, upstream_branch TEXT, upstream_remote_url TEXT, archive_conductor_root TEXT, runner_environment_id TEXT, parent_workspace_id TEXT, created_by_app_client_id TEXT);

CREATE UNIQUE INDEX idx_assets_storage_key ON assets (storage_key);

CREATE INDEX idx_attachments_asset_id ON attachments (asset_id);

CREATE INDEX idx_attachments_comment_id ON attachments(comment_id);

CREATE INDEX idx_attachments_is_draft ON attachments(is_draft);

CREATE INDEX idx_attachments_session_id ON attachments(session_id);

CREATE INDEX idx_attachments_session_message_id ON attachments(session_message_id);

CREATE UNIQUE INDEX idx_commit_checks_check_run ON commit_checks (pull_request_repository, check_run_id) WHERE check_run_id IS NOT NULL;

CREATE INDEX idx_commit_checks_commit ON commit_checks (pull_request_repository, sha);

CREATE UNIQUE INDEX idx_commit_checks_status ON commit_checks (pull_request_repository, sha, name) WHERE source = 'status';

CREATE INDEX idx_favorite_models_scope_position
                    ON favorite_models (organization_id, user_id, position);

CREATE INDEX idx_grants_group_resource_type ON grants (group_id, resource_type);

CREATE UNIQUE INDEX idx_grants_resource_group ON grants (resource_type, resource_id, group_id);

CREATE INDEX idx_harness_accounts_user_harness_position ON harness_accounts (user_id, harness, position);

CREATE INDEX idx_local_conductor_decision_workers_worker_session_id ON local_conductor_decision_workers (worker_session_id);

CREATE INDEX idx_local_conductor_decisions_conductor_id_key ON local_conductor_decisions (conductor_id, key);

CREATE INDEX idx_local_conductor_decisions_number ON local_conductor_decisions (number);

CREATE INDEX idx_local_conductor_decisions_state_deadline_at ON local_conductor_decisions (state, deadline_at);

CREATE INDEX idx_local_conductor_message_workers_worker_session_id ON local_conductor_message_workers (worker_session_id);

CREATE INDEX idx_local_conductor_signals_delivered_at ON local_conductor_signals (delivered_at);

CREATE INDEX idx_local_conductors_session_id ON local_conductors (session_id);

CREATE INDEX idx_local_workspace_deletion_tombstones_organization_revision
                    ON local_workspace_deletion_tombstones (organization_id, revision);

CREATE UNIQUE INDEX idx_local_workspace_deletion_tombstones_workspace_id
                    ON local_workspace_deletion_tombstones (workspace_id);

CREATE INDEX idx_mcp_server_repository_exclusions_mcp_server_id ON mcp_server_repository_exclusions (mcp_server_id);

CREATE INDEX idx_mcp_server_repository_exclusions_repository_id ON mcp_server_repository_exclusions (repository_id);

CREATE INDEX idx_mcp_servers_user_name ON mcp_servers (user_id, name);

CREATE INDEX idx_navigation_section_memberships_section_position
                    ON navigation_section_memberships (section_id, position);

CREATE INDEX idx_navigation_sections_scope_sort_order
                    ON navigation_sections (organization_id, user_id, sort_order);

CREATE UNIQUE INDEX idx_principal_groups_subject ON principal_groups (subject_kind, subject_id, kind);

CREATE INDEX idx_project_repositories_project_position ON project_repositories (project_id, position);

CREATE INDEX idx_project_repositories_repository_id ON project_repositories (repository_id);

CREATE INDEX idx_pull_requests_head_ref ON pull_requests (pull_request_repository, head_ref);

CREATE UNIQUE INDEX idx_pull_requests_repository_number ON pull_requests (pull_request_repository, number);

CREATE INDEX idx_review_comments_workspace ON review_comments (workspace_id);

CREATE INDEX idx_review_comments_workspace_remote
                    ON review_comments(workspace_id, provider, kind, remote_id);

CREATE INDEX idx_review_comments_workspace_thread ON review_comments (workspace_id, thread_id);

CREATE INDEX idx_review_comments_workspace_timeline ON review_comments (workspace_id, COALESCE(review_ready_at, created_at), id);

CREATE INDEX idx_runner_environments_user_id ON runner_environments (user_id);

CREATE INDEX idx_secrets_scope ON secrets (scope);

CREATE UNIQUE INDEX idx_session_events_event_id
                    ON session_events (session_id, event_id);

CREATE INDEX idx_session_events_frontend_rpc
                    ON session_events (session_id, event_type)
                    WHERE event_type = 'frontendRpcRequest' OR event_type = 'frontendRpcResponse';

CREATE UNIQUE INDEX idx_session_events_session_index
                    ON session_events (session_id, session_index);

CREATE INDEX idx_session_events_unreverted
                    ON session_events (session_id, session_index)
                    WHERE reverted_at IS NULL;

CREATE INDEX idx_session_events_user_messages
                    ON session_events (session_id, event_type, session_index)
                    WHERE event_type = 'userMessage';

CREATE INDEX idx_session_messages_cancelled_at ON session_messages(session_id, cancelled_at);

CREATE INDEX idx_session_messages_inbox_delivery_attempt ON session_messages_inbox (delivery_attempt_id);

CREATE INDEX idx_session_messages_inbox_session_position ON session_messages_inbox (session_id, position, id);

CREATE INDEX idx_session_messages_oldest_user_row
                ON session_messages (session_id, julianday(sent_at))
                WHERE role = 'user' AND cancelled_at IS NULL
                    AND content IS NOT NULL AND sent_at IS NOT NULL;

CREATE INDEX idx_session_messages_queued_session_id
                ON session_messages(session_id)
                WHERE sent_at IS NULL AND cancelled_at IS NULL;

CREATE INDEX idx_session_messages_sdk_message_id
                ON session_messages(session_id, sdk_message_id)
                WHERE sdk_message_id IS NOT NULL;

CREATE INDEX idx_session_messages_sent_at ON session_messages(session_id, sent_at);

CREATE INDEX idx_session_messages_turn_id
                ON session_messages(turn_id);

CREATE INDEX idx_session_messages_user_turns
                ON session_messages(session_id, role, turn_id, id, sent_at, cancelled_at)
                WHERE role = 'user';

CREATE INDEX idx_session_transcript_messages_content_order
                    ON session_transcript_messages (session_id, content_session_index, message_index);

CREATE INDEX idx_session_transcript_messages_sdk_message_id
                    ON session_transcript_messages (session_id, sdk_message_id)
                    WHERE sdk_message_id IS NOT NULL;

CREATE INDEX idx_session_transcript_messages_user_order
                    ON session_transcript_messages (session_id, content_session_index)
                    WHERE role = 'user';

CREATE INDEX idx_session_transcript_messages_user_turns
                    ON session_transcript_messages (session_id, turn_id)
                    WHERE role = 'user';

CREATE INDEX idx_sessions_conductor_id ON sessions (conductor_id);

CREATE INDEX idx_sessions_created_by_session_id
                    ON sessions (created_by_session_id);

CREATE INDEX idx_sessions_harness_account_id ON sessions (harness_account_id);

CREATE INDEX idx_sessions_workspace_id ON sessions(workspace_id);

CREATE INDEX idx_settings_secret_id ON settings (secret_id);

CREATE INDEX idx_symlinks_pending_deletion_path
                    ON symlinks_pending_deletion (path);

CREATE INDEX idx_symlinks_pending_deletion_scope_path
                    ON symlinks_pending_deletion (organization_id, path);

CREATE INDEX idx_workspace_checkouts_repository_id ON workspace_checkouts (repository_id);

CREATE INDEX idx_workspace_checkouts_workspace_position ON workspace_checkouts (workspace_id, position);

CREATE INDEX idx_workspace_links_organization_target
                    ON workspace_links (organization_id, target_workspace_id, source_workspace_id);

CREATE INDEX idx_workspace_links_source_kind_position
                    ON workspace_links (source_workspace_id, kind, position, id);

CREATE UNIQUE INDEX idx_workspace_pull_requests_checkout_pull_request ON workspace_pull_requests (workspace_id, repository_id, pull_request_repository, number);

CREATE INDEX idx_workspace_pull_requests_workspace_id ON workspace_pull_requests (workspace_id);

CREATE UNIQUE INDEX idx_workspace_temporary_resources_external_id ON workspace_temporary_resources (environment, kind, external_id);

CREATE INDEX idx_workspace_temporary_resources_workspace_id ON workspace_temporary_resources (workspace_id);

CREATE UNIQUE INDEX idx_workspaces_local_organization_number
                    ON workspaces (organization_id, number)
                    WHERE hosting_server_url IS NULL OR hosting_server_url IN ('', '/');

CREATE INDEX idx_workspaces_organization_id ON workspaces(organization_id);

CREATE INDEX idx_workspaces_organization_revision
                    ON workspaces (organization_id, revision);

CREATE INDEX idx_workspaces_parent_workspace_id ON workspaces (parent_workspace_id);

CREATE INDEX idx_workspaces_project_id ON workspaces (project_id);

CREATE INDEX idx_workspaces_runner_environment_id ON workspaces (runner_environment_id);

CREATE TRIGGER initialize_favorite_models_updated_at AFTER INSERT ON favorite_models
                WHEN NEW.updated_at IS NULL
                BEGIN
                    UPDATE favorite_models SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER initialize_navigation_section_memberships_updated_at AFTER INSERT ON navigation_section_memberships
                WHEN NEW.updated_at IS NULL
                BEGIN
                    UPDATE navigation_section_memberships SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_assets_updated_at AFTER UPDATE ON assets
                BEGIN
                    UPDATE assets SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_commit_checks_updated_at AFTER UPDATE ON commit_checks
                BEGIN
                    UPDATE commit_checks SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_favorite_models_updated_at AFTER UPDATE ON favorite_models
                BEGIN
                    UPDATE favorite_models SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_grants_updated_at AFTER UPDATE ON grants
                BEGIN
                    UPDATE grants SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_harness_accounts_updated_at AFTER UPDATE ON harness_accounts
                BEGIN
                    UPDATE harness_accounts SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_local_conductor_decision_options_updated_at AFTER UPDATE ON local_conductor_decision_options
                BEGIN
                    UPDATE local_conductor_decision_options SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_local_conductor_decision_workers_updated_at AFTER UPDATE ON local_conductor_decision_workers
                BEGIN
                    UPDATE local_conductor_decision_workers SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_local_conductor_decisions_updated_at AFTER UPDATE ON local_conductor_decisions
                BEGIN
                    UPDATE local_conductor_decisions SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_local_conductor_message_workers_updated_at AFTER UPDATE ON local_conductor_message_workers
                BEGIN
                    UPDATE local_conductor_message_workers SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_local_conductor_signals_updated_at AFTER UPDATE ON local_conductor_signals
                BEGIN
                    UPDATE local_conductor_signals SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_local_conductor_worker_loadout_models_updated_at AFTER UPDATE ON local_conductor_worker_loadout_models
                BEGIN
                    UPDATE local_conductor_worker_loadout_models SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_local_conductor_worker_loadouts_updated_at AFTER UPDATE ON local_conductor_worker_loadouts
                BEGIN
                    UPDATE local_conductor_worker_loadouts SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_local_conductors_updated_at AFTER UPDATE ON local_conductors
                BEGIN
                    UPDATE local_conductors SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_local_workspace_number_counters_updated_at
                AFTER UPDATE ON local_workspace_number_counters
                BEGIN
                    UPDATE local_workspace_number_counters
                    SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                    WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_mcp_server_repository_exclusions_updated_at AFTER UPDATE ON mcp_server_repository_exclusions
                BEGIN
                    UPDATE mcp_server_repository_exclusions SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_mcp_servers_updated_at AFTER UPDATE ON mcp_servers
                BEGIN
                    UPDATE mcp_servers SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_navigation_section_memberships_updated_at AFTER UPDATE ON navigation_section_memberships
                BEGIN
                    UPDATE navigation_section_memberships SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_navigation_sections_updated_at AFTER UPDATE ON navigation_sections
                BEGIN
                    UPDATE navigation_sections SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_principal_groups_updated_at AFTER UPDATE ON principal_groups
                BEGIN
                    UPDATE principal_groups SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_project_repositories_updated_at AFTER UPDATE ON project_repositories
                BEGIN
                    UPDATE project_repositories SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_projects_updated_at AFTER UPDATE ON projects
                BEGIN
                    UPDATE projects SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_pull_requests_updated_at AFTER UPDATE ON pull_requests
                BEGIN
                    UPDATE pull_requests SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_repos_updated_at AFTER UPDATE ON repos
                BEGIN
                    UPDATE repos SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_review_comments_updated_at AFTER UPDATE ON review_comments
                BEGIN
                    UPDATE review_comments SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_runner_environments_updated_at AFTER UPDATE ON runner_environments
                BEGIN
                    UPDATE runner_environments SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_secrets_updated_at AFTER UPDATE ON secrets
                BEGIN
                    UPDATE secrets SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_session_message_inbox_state_updated_at AFTER UPDATE ON session_message_inbox_state
                BEGIN
                    UPDATE session_message_inbox_state SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_session_messages_inbox_updated_at AFTER UPDATE ON session_messages_inbox
                BEGIN
                    UPDATE session_messages_inbox SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_sessions_updated_at AFTER UPDATE ON sessions
                BEGIN
                    UPDATE sessions SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_settings_updated_at AFTER UPDATE ON settings
                BEGIN
                    UPDATE settings SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_symlinks_pending_deletion_updated_at AFTER UPDATE ON symlinks_pending_deletion
                BEGIN
                    UPDATE symlinks_pending_deletion SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_workspace_checkouts_updated_at AFTER UPDATE ON workspace_checkouts
                BEGIN
                    UPDATE workspace_checkouts SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_workspace_ios_simulator_device_picks_updated_at AFTER UPDATE ON workspace_ios_simulator_device_picks
                BEGIN
                    UPDATE workspace_ios_simulator_device_picks SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_workspace_links_updated_at AFTER UPDATE ON workspace_links
                BEGIN
                    UPDATE workspace_links SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_workspace_pull_requests_updated_at AFTER UPDATE ON workspace_pull_requests
                BEGIN
                    UPDATE workspace_pull_requests SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_workspace_temporary_resources_updated_at AFTER UPDATE ON workspace_temporary_resources
                BEGIN
                    UPDATE workspace_temporary_resources SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

CREATE TRIGGER update_workspaces_updated_at AFTER UPDATE ON workspaces
                BEGIN
                    UPDATE workspaces SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE rowid = NEW.rowid;
                END;

COMMIT;
