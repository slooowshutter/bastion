# Project prompt

An owner on Mac can set an optional plain text instruction for the project's chats, stored on the project's Mac. This extends CONTRACTS-3 §13 and preserves the fixed start instruction. It is not a chat message or a secret store. Never accept a repository-provided setting or read such text from a workspace file.

## Protocol 2

Only an app approver other than CLI, on the ordered lane. ReadProjectPrompt (391, read_project_prompt) returns a private ProjectPrompt (244, project_prompt). No replay, sharing, command result storage, observer event, logging or fallback for this read. SetProjectPrompt (392, set_project_prompt) returns Done only, with normal stored result deduplication, no text or revision in that result. Reject mismatched targets and unauthorized clients before reading the preference. Redact the setting, response and all containing messages in diagnostic output. Report fixed errors without paths or instructions.

```proto
message ReadProjectPrompt {
  string project_id = 1;
  uint64 project_created_ms = 2;
  string organization_id = 3;
  uint64 organization_created_ms = 4;
  bytes origin_sha256 = 5;
}

message ProjectPrompt {
  ReadProjectPrompt target = 1;
  string revision = 2;
  string text = 3;
}

message SetProjectPrompt {
  ReadProjectPrompt target = 1;
  string expected_revision = 2;
  string text = 3;
}
```

Check the current non-Chief Git or folder project and organization together by their valid IDs, positive matching creation times, the actual ownership and the exact SHA-256 of the stored origin URL's UTF-8 bytes (including empty). Bind the Mac UI to a verified unique paired Mac, current project, organization, displayed name and visit, and the live connection generation. Refuse stale, malformed or unsupported replies. Check all fields, exact bytes and absence of unknown fields in the projected messages.

## Private setting

Removing a project removes its private preference in the same transaction. Refusing removal preserves the preference. Other engine values and other projects' prompts are independent.

The same UTF-8 budget as a subagent prompt applies (SUBAGENT_PROMPT_MAX_BYTES and Limits.subagentPromptMaxBytes). Accept nonempty text only with a non-whitespace character, no control characters except LF and horizontal tab, no direction marks or overrides (U+061C, U+200E–200F, U+202A–202E, U+2066–2069). Do not trim, normalize or truncate text. An empty string clears. No change is an invalid write.

Under one store lock validate ownership and compare the expected revision to the exact current revision. A missing setting reads as empty text and empty revision. Every change, including clearing, generates a fresh Bastion ID as revision. Persist one base64 encoded ProjectPrompt using engine_value for this project ID, as for habits, with target and revision. A verified stored row belonging to an earlier creation, organization or origin is not this project's preference. Never show it, apply it, or allow an edit reviewed under another identity. Treat it as absent for the current identity. Fail closed on corruption, including invalid stored IDs, revision and text. Store operations from async code use existing blocking helpers. No database migration.

## Applying the preference

On any launch path that journals outbound agent frames, retain the preexisting instruction and all earlier redactions in that copy. Include the extra project suffix only in the intended live agent payload. No journal parsing, additional events or change to user content. In plain ACP the new Conversation.prompt_with_project method supplies the extra text during fresh setup while the existing prompt entry point behaves as before.

Use the current setting when constructing the existing start instruction at Claude, Codex and ACP process or session setup, including their ordinary resume paths when they already supply the instruction. Append exactly two LF, then “Project instructions:” followed by LF and the exact nonempty saved text, once per start instruction. With no preference leave it byte-exact. Preserve existing agent-specific delivery, file permissions, and fixed instructions. Never change the Chief workspace or its thread instruction. Do not inject extra user turns, modify replay or transcript, change subprocess choice, restart a running agent, or launch anything as a side effect of saving. Never apply a setting from another project on a move or from a stale lookup.

## Mac Settings

Offer explicit Load, review before a confirmed Save or Clear, and authoritative readback on the selected project only. Clearly identify the project and Mac. Explain that agents receive these instructions, they are not for secrets, and already running sessions keep their current instructions. Keep unsaved text in this visit only. No optimistic success, hidden reapply, replay or automatic retry. After an uncertain result direct the owner to check again. Earlier hosts cannot serve this preference.
