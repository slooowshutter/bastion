//! Card E1401. The handoff of CONTRACTS-14.md 4.2 and 4.3: the text of a chat
//! that an agent gets when it comes into the chat, written from the stored
//! events, with no model call.
//!
//! The writer is fed one event at a time, so the events of a chat are never
//! all in memory at once. It never fails and never panics.
//!
//! What it keeps (4.2): the whole turns that fit in the file, newest last
//! (the oldest go first); the user part of the first turn, cut for the
//! prompt; the turn that is open; the lines that wait for the next turn. A
//! turn is written out when it ends, so what it keeps is text, not events.
//!
//! What the contract leaves open, and how this file reads it:
//! - A tool call gets its line at its last `item_completed` (a status that
//!   is none of pending, awaiting approval, running), once.
//! - The lines of `agent_changed`, of a restore and of an `account` notice
//!   that come with no open turn wait for the next turn and go before it;
//!   at the end of the range they go last.
//! - A count of one is written "1 turn" in every line, as section 7 says for
//!   its texts, with the verb that goes with it.
//! - A turn that is larger than the whole file alone keeps its start lines
//!   and the end of its agent part, after the line "(The start of this turn
//!   is cut.)".

use std::collections::{HashMap, HashSet, VecDeque};

use pitwall_core::limits::{HANDOFF_FILE_MAX_BYTES, HANDOFF_FIRST_PROMPT_MAX_BYTES, HANDOFF_PROMPT_MAX_BYTES};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use pitwall_protocol::pb::prompt_block::Block;

/// What the writer needs besides the events.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct HandoffInput {
    /// The agent comes back with its own session.
    pub returning: bool,
    /// The path of the file, relative to the folder of the workspace.
    pub file: String,
    /// The number in the chat of the first turn of the range, from 1.
    pub first_turn_no: u32,
    /// The name of the agent of the first turn of the range.
    pub first_name: String,
    /// `turn_id` -> the name of the agent of that turn, from `chat_turn`.
    pub names: HashMap<String, String>,
}

/// The texts of a handoff.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Handoff {
    /// The whole text, at most `HANDOFF_FILE_MAX_BYTES`.
    pub file_text: String,
    /// The text of the first prompt, at most `HANDOFF_PROMPT_MAX_BYTES`.
    pub prompt_text: String,
    /// The count of `turn_started` events of the range.
    pub turns: u32,
}

/// Writes a handoff from the stored events of its range, in order.
#[derive(Debug)]
pub struct HandoffWriter {
    input: HandoffInput,
    /// The `turn_started` events so far.
    turns: u32,
    /// The name of the newest turn: a turn that started by itself takes it.
    last_name: String,
    /// The user part of the first turn, cut to `HANDOFF_FIRST_PROMPT_MAX_BYTES`.
    first_user: String,
    /// The newest whole turns, oldest first, at most `budget` bytes together.
    done: VecDeque<Done>,
    done_bytes: usize,
    /// The turns that `done` left out, the oldest ones.
    dropped: u32,
    open: Option<Open>,
    /// The lines that wait for the next turn.
    pending: Pieces,
    /// What the turns of the file may take: the file less its head and the
    /// line of the turns left out, at their largest.
    budget: usize,
}

/// A part of the text that grows at its end and, past its limit, loses
/// whole pieces at its start. A piece is one or more whole lines.
#[derive(Debug, Default)]
struct Pieces {
    list: VecDeque<String>,
    bytes: usize,
    /// Pieces were left out at the start.
    cut: bool,
}

impl Pieces {
    fn push(&mut self, piece: String, max: usize) {
        self.bytes += piece.len();
        self.list.push_back(piece);
        while self.bytes > max {
            self.pop_front();
        }
    }

    fn pop_front(&mut self) {
        if let Some(piece) = self.list.pop_front() {
            self.bytes -= piece.len();
            self.cut = true;
        }
        // What is left does not start with the line between two texts.
        if self.list.front().is_some_and(|piece| piece == TEXT_GAP)
            && let Some(gap) = self.list.pop_front()
        {
            self.bytes -= gap.len();
        }
    }

    fn text(&self) -> String {
        let mut text = String::with_capacity(self.bytes);
        self.list.iter().for_each(|piece| text.push_str(piece));
        text
    }
}

/// The turn that is open.
#[derive(Debug)]
struct Open {
    number: u32,
    name: String,
    /// The lines that waited for this turn.
    pre: String,
    /// The quoted prompt and its "Attached:" line; `None` before the user
    /// message of the turn, and for a turn that started by itself.
    user: Option<String>,
    /// The model of the first `assistant_text` of the turn.
    model: Option<String>,
    body: Pieces,
    /// The newest piece of `body` is an assistant text.
    after_text: bool,
    /// request ID -> the title of its `approval_requested`.
    asked: HashMap<String, String>,
    /// The tool calls that have their line.
    lined: HashSet<String>,
}

/// A turn as it is written: `text[..user_at]` the lines before it,
/// `[user_at..agent_at]` its user part, `[agent_at..body_at]` the heading of
/// its agent part, `[body_at..]` the lines of its agent part. Every offset is
/// at a character border.
#[derive(Debug)]
struct Done {
    text: String,
    user_at: usize,
    agent_at: usize,
    body_at: usize,
}

impl Done {
    fn part(&self, from: usize, to: usize) -> &str {
        self.text.get(from..to).unwrap_or("")
    }

    fn user(&self) -> &str {
        self.part(self.user_at, self.agent_at)
    }

    /// The heading line of the agent part, with no cut line.
    fn heading(&self) -> &str {
        let heading = self.part(self.agent_at, self.body_at);
        match heading.find('\n') {
            Some(end) => heading.get(..=end).unwrap_or(heading),
            None => heading,
        }
    }

    fn body(&self) -> &str {
        self.part(self.body_at, self.text.len())
    }
}

impl HandoffWriter {
    pub fn new(input: HandoffInput) -> HandoffWriter {
        let reserve = head(&input, u32::MAX).len() + older_line(u32::MAX).len();
        HandoffWriter {
            last_name: input.first_name.clone(),
            input,
            turns: 0,
            first_user: String::new(),
            done: VecDeque::new(),
            done_bytes: 0,
            dropped: 0,
            open: None,
            pending: Pieces::default(),
            budget: HANDOFF_FILE_MAX_BYTES.saturating_sub(reserve),
        }
    }

    /// Takes the next stored event of the range.
    pub fn push(&mut self, event: &pb::AgentEvent) {
        match &event.body {
            Some(Body::TurnStarted(_)) => self.start_turn(&event.turn_id),
            Some(Body::ItemCompleted(pb::ItemCompleted { item: Some(item) })) => self.item(item),
            Some(Body::ApprovalRequested(requested)) => {
                if let Some(open) = self.open.as_mut() {
                    let title = match requested.title.is_empty() {
                        true => &requested.tool_name,
                        false => &requested.title,
                    };
                    open.asked.insert(requested.request_id.clone(), one_line(title));
                }
            }
            Some(Body::ApprovalResolved(resolved)) => {
                let denied = resolved.by() == pb::ApprovalBy::User
                    && matches!(resolved.outcome(), pb::ApprovalOutcome::Deny | pb::ApprovalOutcome::DenyAndStop);
                if let Some(open) = self.open.as_mut() {
                    // An agent can call a request off before the owner's answer:
                    // the title stays for the whole turn.
                    let title = open.asked.get(&resolved.request_id).cloned().unwrap_or_default();
                    if denied {
                        let line = match title.is_empty() {
                            true => "- The user denied\n".to_string(),
                            false => format!("- The user denied: {title}\n"),
                        };
                        open.line(line, self.budget);
                    }
                }
            }
            Some(Body::NestedRun(run)) => {
                let model = match run.model.is_empty() {
                    true => String::new(),
                    false => format!(" ({})", one_line(&run.model)),
                };
                let line = format!("- Ran another agent: {}{model}: {}\n", one_line(&run.agent), one_line(&run.title));
                if let Some(open) = self.open.as_mut() {
                    open.line(line, self.budget);
                }
            }
            Some(Body::TurnCompleted(completed)) => {
                let line = match completed.status() {
                    pb::TurnStatus::Interrupted => Some("(The user stopped this turn.)\n".to_string()),
                    pb::TurnStatus::Failed if completed.limit => Some("(This turn stopped at a usage limit.)\n".to_string()),
                    pb::TurnStatus::Failed => Some(failed_line(&completed.error_message)),
                    _ => None,
                };
                if let Some(open) = self.open.as_mut() {
                    if let Some(line) = line {
                        open.line(line, self.budget);
                    }
                    self.close();
                }
            }
            Some(Body::Notice(notice)) if notice.action == "agent_changed" => {
                // Before the turn that follows it.
                self.pending.push(format!("({})\n", one_line(&notice.text)), self.budget / 4);
            }
            Some(Body::Notice(notice)) if is_account_notice(notice) => self.note_line(format!("({})\n", one_line(&notice.text))),
            Some(Body::Checkpoint(checkpoint)) if checkpoint.restored => {
                self.note_line(format!("(The files were restored to checkpoint {}.)\n", checkpoint.n));
            }
            _ => {}
        }
    }

    /// The texts, by 4.3.
    pub fn finish(mut self) -> Handoff {
        self.close();
        let post = match self.pending.list.is_empty() {
            true => String::new(),
            false => self.pending.text(),
        };
        // The lines after the last turn are the newest: older turns make room.
        while self.done_bytes + post.len() > self.budget && !self.done.is_empty() {
            self.drop_oldest();
        }
        let head = head(&self.input, self.turns);

        let mut file = String::with_capacity(head.len() + self.done_bytes + post.len() + 64);
        file.push_str(&head);
        if self.dropped > 0 {
            file.push_str(&older_line(self.dropped));
        }
        self.done.iter().for_each(|turn| file.push_str(&turn.text));
        file.push_str(&post);
        let file_text = ended(file, HANDOFF_FILE_MAX_BYTES);

        let prompt_text = match self.dropped == 0 && file_text.len() <= HANDOFF_PROMPT_MAX_BYTES {
            true => file_text.clone(),
            false => self.cut_prompt(&head, &post),
        };
        Handoff {
            file_text,
            prompt_text,
            turns: self.turns,
        }
    }

    // ------------------------------------------------------------ turns

    fn start_turn(&mut self, turn_id: &str) {
        self.close();
        let name = match self.input.names.get(turn_id) {
            Some(name) => name.clone(),
            None => self.last_name.clone(),
        };
        self.last_name = name.clone();
        let number = self.input.first_turn_no.saturating_add(self.turns);
        self.turns = self.turns.saturating_add(1);
        let pre = match self.pending.list.is_empty() {
            true => String::new(),
            false => format!("{}\n", std::mem::take(&mut self.pending).text()),
        };
        self.open = Some(Open {
            number,
            name: one_line(&name),
            pre,
            user: None,
            model: None,
            body: Pieces::default(),
            after_text: false,
            asked: HashMap::new(),
            lined: HashSet::new(),
        });
    }

    fn item(&mut self, item: &pb::Item) {
        let budget = self.budget;
        let first = self.turns == 1;
        let Some(open) = self.open.as_mut() else {
            return;
        };
        match item.kind() {
            pb::ItemKind::UserMessage if !item.synthetic && open.user.is_none() => {
                let user = user_part(&item.blocks);
                if first {
                    let mut section = format!("## Turn {}: the user\n{user}", open.number);
                    cut(&mut section, HANDOFF_FIRST_PROMPT_MAX_BYTES.saturating_sub(2));
                    if !section.ends_with('\n') {
                        section.push('\n');
                    }
                    section.push('\n');
                    self.first_user = section;
                }
                open.user = Some(user);
            }
            pb::ItemKind::AssistantText => {
                if open.model.is_none() {
                    open.model = Some(one_line(&item.model));
                }
                let text = quoted(&item.text);
                if text.is_empty() {
                    return;
                }
                if open.after_text {
                    open.body.push(TEXT_GAP.to_string(), budget);
                }
                open.body.push(text, budget);
                open.after_text = true;
            }
            pb::ItemKind::ToolCall if item.parent_item_id.is_empty() && is_last_status(item.status()) => {
                if !open.lined.insert(item.item_id.clone()) {
                    return;
                }
                let title = match item.title.is_empty() {
                    true => one_line(&item.name),
                    false => one_line(&item.title),
                };
                let status = match item.status() {
                    pb::ToolStatus::Failed => " (failed)",
                    pb::ToolStatus::Declined => " (declined)",
                    _ => "",
                };
                let line = match title.is_empty() {
                    true => format!("- {}{status}\n", verb(item.tool_kind())),
                    false => format!("- {}: {title}{status}\n", verb(item.tool_kind())),
                };
                open.line(line, budget);
            }
            _ => {}
        }
    }

    /// A line of a note: in the open turn, else before the next one.
    fn note_line(&mut self, line: String) {
        match self.open.as_mut() {
            Some(open) => open.line(line, self.budget),
            None => self.pending.push(line, self.budget / 4),
        }
    }

    /// Writes the open turn out and keeps it with the newest turns.
    fn close(&mut self) {
        let Some(open) = self.open.take() else {
            return;
        };
        let Open {
            number,
            name,
            pre,
            user,
            model,
            mut body,
            ..
        } = open;
        let user = match user {
            Some(user) => format!("## Turn {number}: the user\n{user}\n"),
            None => String::new(),
        };
        let heading = match model.as_deref() {
            Some(model) if !model.is_empty() => format!("## Turn {number}: {name} ({model})\n"),
            _ => format!("## Turn {number}: {name}\n"),
        };
        // A turn larger than the whole file keeps the end of its agent part.
        let fixed = pre.len() + user.len() + heading.len() + FILE_CUT_LINE.len() + 1;
        while fixed + body.bytes > self.budget && !body.list.is_empty() {
            body.pop_front();
        }
        let mut text = String::with_capacity(fixed + body.bytes);
        text.push_str(&pre);
        let user_at = text.len();
        text.push_str(&user);
        let agent_at = text.len();
        text.push_str(&heading);
        if body.cut {
            text.push_str(FILE_CUT_LINE);
        }
        let body_at = text.len();
        body.list.iter().for_each(|piece| text.push_str(piece));
        text.push('\n');
        // Its lines before it and its prompt alone can still pass the file:
        // then its end goes.
        cut(&mut text, self.budget);
        let len = text.len();
        let turn = Done {
            text,
            user_at: user_at.min(len),
            agent_at: agent_at.min(len),
            body_at: body_at.min(len),
        };
        while self.done_bytes + turn.text.len() > self.budget && !self.done.is_empty() {
            self.drop_oldest();
        }
        self.done_bytes += turn.text.len();
        self.done.push_back(turn);
    }

    fn drop_oldest(&mut self) {
        if let Some(turn) = self.done.pop_front() {
            self.done_bytes -= turn.text.len();
            self.dropped = self.dropped.saturating_add(1);
        }
    }

    // ------------------------------------------------------------ the prompt

    /// The prompt when the whole text does not fit (4.3): the head, the user
    /// part of the first turn, the line of the turns left out, the newest
    /// turns that fit whole, and the lines after the last turn.
    fn cut_prompt(&self, head: &str, post: &str) -> String {
        let max = HANDOFF_PROMPT_MAX_BYTES;
        let kept = u32::try_from(self.done.len()).unwrap_or(u32::MAX);
        let total = self.dropped.saturating_add(kept);
        // The first turn is in `done`: it never comes whole, its user part is there already.
        let first_kept = self.dropped == 0;
        let left_max = self.left_line(u32::MAX).len();
        let mut room = max.saturating_sub(head.len() + self.first_user.len() + left_max);
        let post = tail_lines(post, room);
        room -= post.len();
        let mut from = self.done.len();
        while from > usize::from(first_kept) {
            let Some(turn) = self.done.get(from - 1) else {
                break;
            };
            if turn.text.len() > room {
                break;
            }
            room -= turn.text.len();
            from -= 1;
        }

        let mut out = String::with_capacity(max);
        out.push_str(head);
        if from < self.done.len() {
            let whole = u32::try_from(self.done.len() - from).unwrap_or(u32::MAX);
            out.push_str(&self.first_user);
            out.push_str(&self.left_line(total.saturating_sub(whole)));
            self.done.range(from..).for_each(|turn| out.push_str(&turn.text));
        } else if let Some(newest) = self.done.back() {
            // Not even the newest turn fits: its user part, then the end of
            // its agent part, from the start of a line.
            let cut_line = self.prompt_cut_line();
            let user = match first_kept && self.done.len() == 1 {
                true => self.first_user.clone(),
                false => {
                    out.push_str(&self.first_user);
                    out.push_str(&self.left_line(total.saturating_sub(1)));
                    let room = max.saturating_sub(out.len() + newest.heading().len() + cut_line.len() + post.len() + 2);
                    let mut user = newest.user().to_string();
                    if user.len() > room {
                        cut(&mut user, room);
                        user.push_str("\n\n");
                    }
                    user
                }
            };
            out.push_str(&user);
            out.push_str(newest.heading());
            out.push_str(&cut_line);
            let room = max.saturating_sub(out.len() + post.len());
            out.push_str(tail_lines(newest.body(), room));
        }
        out.push_str(post);
        ended(out, max)
    }

    /// "(<k> turns are left out here. They are in <file>.)"
    fn left_line(&self, k: u32) -> String {
        let file = one_line(&self.input.file);
        match (k, file.is_empty()) {
            (1, true) => "(1 turn is left out here.)\n\n".to_string(),
            (1, false) => format!("(1 turn is left out here. It is in {file}.)\n\n"),
            (k, true) => format!("({k} turns are left out here.)\n\n"),
            (k, false) => format!("({k} turns are left out here. They are in {file}.)\n\n"),
        }
    }

    /// "(The start of this turn is cut. It is in <file>.)"
    fn prompt_cut_line(&self) -> String {
        match self.input.file.is_empty() {
            true => FILE_CUT_LINE.to_string(),
            false => format!("(The start of this turn is cut. It is in {}.)\n", one_line(&self.input.file)),
        }
    }
}

impl Open {
    /// A line that is not an assistant text.
    fn line(&mut self, line: String, budget: usize) {
        self.body.push(line, budget);
        self.after_text = false;
    }
}

/// The cut line of a turn larger than the whole file.
const FILE_CUT_LINE: &str = "(The start of this turn is cut.)\n";

/// The line between two texts of one quote.
const TEXT_GAP: &str = "> \n";

/// The head of 4.3, with its blank line.
fn head(input: &HandoffInput, turns: u32) -> String {
    let start = match input.returning {
        true => format!(
            "You were away from this chat for {}, and other coding agents worked in it. Below is what was said and done meanwhile, oldest first.",
            count(turns)
        ),
        false => {
            "You continue a chat that the user had with other coding agents in Bastion. Below is what was said and done, oldest first."
                .to_string()
        }
    };
    let file = match input.file.is_empty() {
        true => String::new(),
        false => format!(" The whole text is in {}.", one_line(&input.file)),
    };
    format!(
        "# The chat so far\n\n{start} Thinking and the output of tools are left out. Every text of the user and of the agents is quoted with \"> \". The user's new message comes after this text, and only it is new. The files in this folder are as the last turn left them: run `git status` and `git diff` to see the changes.{file}\n\n"
    )
}

/// "(<k> older turns are left out.)", the line after the head of a file that
/// left turns out.
fn older_line(k: u32) -> String {
    match k {
        1 => "(1 older turn is left out.)\n\n".to_string(),
        k => format!("({k} older turns are left out.)\n\n"),
    }
}

/// "1 turn", "3 turns" (section 7).
fn count(turns: u32) -> String {
    match turns {
        1 => "1 turn".to_string(),
        n => format!("{n} turns"),
    }
}

fn failed_line(message: &str) -> String {
    let message = one_line(message);
    let message = message.trim();
    match (message.is_empty(), message.ends_with('.')) {
        (true, _) => "(This turn failed.)\n".to_string(),
        (false, true) => format!("(This turn failed: {message})\n"),
        (false, false) => format!("(This turn failed: {message}.)\n"),
    }
}

/// The notice of a note `account` (`notes_events::note_account`). A notice
/// of a frame is never `INFO` with this text and no action.
fn is_account_notice(notice: &pb::Notice) -> bool {
    notice.level() == pb::NoticeLevel::Info
        && notice.action.is_empty()
        && notice.subject.is_empty()
        && notice.text.starts_with("Now on account ")
}

/// The last status of a tool call: it gets its line.
fn is_last_status(status: pb::ToolStatus) -> bool {
    matches!(
        status,
        pb::ToolStatus::Completed | pb::ToolStatus::Failed | pb::ToolStatus::Declined | pb::ToolStatus::Cancelled
    )
}

fn verb(kind: pb::ToolKind) -> &'static str {
    match kind {
        pb::ToolKind::Read => "Read",
        pb::ToolKind::Edit => "Edited",
        pb::ToolKind::Search => "Searched",
        pb::ToolKind::Execute => "Ran",
        pb::ToolKind::Fetch => "Fetched",
        pb::ToolKind::Agent => "Asked a sub-agent",
        pb::ToolKind::Question => "Asked the user",
        pb::ToolKind::PlanExit => "Proposed a plan",
        pb::ToolKind::Mcp => "Called",
        pb::ToolKind::Other | pb::ToolKind::Unspecified => "Used",
    }
}

/// The text blocks of a prompt, quoted, a line "> " between them, then the
/// line "Attached:" when it has attachments.
fn user_part(blocks: &[pb::PromptBlock]) -> String {
    let mut out = String::new();
    let mut paths = Vec::new();
    for block in blocks {
        match &block.block {
            Some(Block::Text(text)) => {
                let text = quoted(text);
                if text.is_empty() {
                    continue;
                }
                if !out.is_empty() {
                    out.push_str(TEXT_GAP);
                }
                out.push_str(&text);
            }
            Some(Block::Attachment(attachment)) => paths.push(one_line(&attachment.path)),
            None => {}
        }
    }
    if !paths.is_empty() {
        out.push_str("Attached: ");
        out.push_str(&paths.join(", "));
        out.push('\n');
    }
    out
}

/// Every line of a text with `> ` before it, so no text can make a heading.
/// `\n`, `\r\n` and a lone `\r` each end a line, as in Markdown. The line
/// ends at the end are left out; a text of white space only gives nothing.
fn quoted(text: &str) -> String {
    if text.trim().is_empty() {
        return String::new();
    }
    let mut rest = text.trim_end_matches(['\n', '\r']);
    let mut out = String::with_capacity(rest.len() + 16);
    loop {
        out.push_str("> ");
        match rest.find(['\n', '\r']) {
            Some(end) => {
                out.push_str(rest.get(..end).unwrap_or(""));
                out.push('\n');
                let next = match rest.get(end..).is_some_and(|line_end| line_end.starts_with("\r\n")) {
                    true => end + 2,
                    false => end + 1,
                };
                rest = rest.get(next..).unwrap_or("");
            }
            None => {
                out.push_str(rest);
                out.push('\n');
                return out;
            }
        }
    }
}

/// A name, a title, an error message or a path on one line: its line ends
/// become spaces.
fn one_line(text: &str) -> String {
    text.replace("\r\n", " ").replace(['\r', '\n'], " ")
}

/// Cuts a text at a character border at or below `max` bytes.
fn cut(text: &mut String, max: usize) {
    if text.len() <= max {
        return;
    }
    let mut end = max;
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    text.truncate(end);
}

/// The end of a text that starts at the start of a line and has at most
/// `max` bytes. Empty when not even its last line fits.
fn tail_lines(text: &str, max: usize) -> &str {
    if text.len() <= max {
        return text;
    }
    let from = text.len() - max;
    let bytes = text.as_bytes();
    if bytes.get(from.wrapping_sub(1)) == Some(&b'\n') {
        return text.get(from..).unwrap_or("");
    }
    match bytes.get(from..).and_then(|rest| rest.iter().position(|byte| *byte == b'\n')) {
        Some(end) => text.get(from + end + 1..).unwrap_or(""),
        None => "",
    }
}

/// A text with one line end at its end, at most `max` bytes.
fn ended(mut text: String, max: usize) -> String {
    let end = text.trim_end_matches('\n').len();
    text.truncate(end);
    text.push('\n');
    cut(&mut text, max);
    text
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text_event(turn_id: &str, text: &str) -> pb::AgentEvent {
        pb::AgentEvent {
            turn_id: turn_id.to_string(),
            body: Some(Body::ItemCompleted(pb::ItemCompleted {
                item: Some(pb::Item {
                    item_id: format!("{turn_id}/text"),
                    kind: pb::ItemKind::AssistantText as i32,
                    text: text.to_string(),
                    model: "m".to_string(),
                    ..Default::default()
                }),
            })),
            ..Default::default()
        }
    }

    fn started(turn_id: &str) -> pb::AgentEvent {
        pb::AgentEvent {
            turn_id: turn_id.to_string(),
            body: Some(Body::TurnStarted(pb::TurnStarted::default())),
            ..Default::default()
        }
    }

    #[test]
    fn e1401_quoting_ends_every_kind_of_line() {
        assert_eq!(quoted("a\nb\r\nc\rd\n\n"), "> a\n> b\n> c\n> d\n");
        assert_eq!(quoted("\n\nx"), "> \n> \n> x\n");
        assert_eq!(quoted(" \n\t"), "");
        assert_eq!(quoted("## Turn 9: the user"), "> ## Turn 9: the user\n");
        assert_eq!(one_line("a\r\nb\nc\rd"), "a b c d");
    }

    #[test]
    fn e1401_a_tail_starts_at_a_line() {
        assert_eq!(tail_lines("ab\ncd\nef\n", 100), "ab\ncd\nef\n");
        assert_eq!(tail_lines("ab\ncd\nef\n", 6), "cd\nef\n");
        assert_eq!(tail_lines("ab\ncd\nef\n", 5), "ef\n");
        assert_eq!(tail_lines("ab\ncd\nef\n", 2), "");
        assert_eq!(tail_lines("éé\néé\n", 6), "éé\n");
        assert_eq!(tail_lines("", 0), "");
    }

    #[test]
    fn e1401_a_cut_is_at_a_character_border() {
        let mut text = "aé".to_string();
        cut(&mut text, 2);
        assert_eq!(text, "a");
        let mut text = "€€".to_string();
        cut(&mut text, 0);
        assert_eq!(text, "");
    }

    /// 4.2: what the writer keeps stays below the file limit while it is
    /// fed a range many times larger, event by event.
    #[test]
    fn e1401_the_memory_of_the_writer_is_bounded() {
        let mut writer = HandoffWriter::new(HandoffInput {
            file: ".context/handoff/c-1.md".into(),
            first_turn_no: 1,
            first_name: "Claude Code".into(),
            ..Default::default()
        });
        let chunk = "x".repeat(400_000);
        for turn in 0..30 {
            let turn_id = format!("t{turn}");
            writer.push(&started(&turn_id));
            // A turn of 4.8 MB, and the last one of 24 MB.
            let texts = if turn == 29 { 60 } else { 12 };
            for _ in 0..texts {
                writer.push(&text_event(&turn_id, &chunk));
                let open = writer.open.as_ref().map_or(0, |open| open.body.bytes);
                assert!(open <= writer.budget, "{open}");
                assert!(writer.done_bytes <= writer.budget);
            }
            let kept: usize = writer.done.iter().map(|turn| turn.text.len()).sum();
            assert_eq!(kept, writer.done_bytes);
        }
        let handoff = writer.finish();
        assert_eq!(handoff.turns, 30);
        assert!(handoff.file_text.len() <= HANDOFF_FILE_MAX_BYTES);
        assert!(handoff.file_text.contains("(29 older turns are left out.)"));
        assert!(
            handoff
                .file_text
                .contains("## Turn 30: Claude Code (m)\n(The start of this turn is cut.)\n> xxx")
        );
        assert!(handoff.prompt_text.len() <= HANDOFF_PROMPT_MAX_BYTES);
    }
}
