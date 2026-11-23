//! Card EV1. The owner's to-do file of a project for the voice agent, the
//! tools `find_todos` and `read_todo` (`talk_tools.rs`). The file is
//! `docs/TODO.md` as GitHub has it now: the project's clone fetches its base
//! branch, then git reads the file at `origin/<branch>`, never the work
//! tree. Its sections are `## <n>. <title>`, their parts `### <n>.<m> …` and
//! deeper. The text of a project is used again for `VOICE_TODO_CACHE`.
//! No argument and no text of the file goes to the log.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Instant;

use pitwall_core::EngineError;
use pitwall_core::limits::{VOICE_TODO_CACHE, VOICE_TODO_FOUND_MAX, VOICE_TODO_GIT_TIMEOUT, VOICE_TODO_READ_MAX_BYTES};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_store::ProjectRow;

use crate::engine::Engine;
use crate::tools::{Tools, run, run_to_file};
use crate::{git, project_file};

/// The to-do file, from the top of the clone.
const TODO_FILE: &str = "docs/TODO.md";

/// A word of the query in a heading counts this many times a word of the
/// body: a section whose title says it ranks above one that mentions it.
const HEADING_WEIGHT: usize = 10;

/// The hits of one word in a body that count, at most: a long section that
/// says a word often does not outrank one about it.
const BODY_HITS_COUNTED: usize = 5;

/// The words of a query together, as said ("web search"), count this much
/// each time.
const PHRASE_WEIGHT: usize = 20;

/// Words of a query that every section holds: they rank nothing.
const SKIPPED_WORDS: [&str; 14] = [
    "a", "an", "and", "about", "for", "in", "is", "it", "of", "on", "or", "the", "to", "with",
];

/// A text read, by its project ID and branch: when it was read, and the text.
type Kept = HashMap<(String, String), (Instant, Arc<str>)>;

/// The texts read lately.
#[derive(Default)]
pub(crate) struct TodoCache {
    kept: Mutex<Kept>,
}

impl TodoCache {
    /// The text of `project_id` at `branch`, when it was read less than
    /// `VOICE_TODO_CACHE` before `now`.
    fn get(&self, project_id: &str, branch: &str, now: Instant) -> Option<Arc<str>> {
        let kept = self.kept.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        let (at, text) = kept.get(&(project_id.to_string(), branch.to_string()))?;
        (now.saturating_duration_since(*at) < VOICE_TODO_CACHE).then(|| text.clone())
    }

    fn put(&self, project_id: &str, branch: &str, text: Arc<str>, now: Instant) {
        let mut kept = self.kept.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        kept.insert((project_id.to_string(), branch.to_string()), (now, text));
    }
}

/// A file or folder of `state/tmp` that is removed when this drops, also
/// when the task that made it is stopped with its talk.
pub(crate) struct Scratch(pub(crate) PathBuf);

impl Drop for Scratch {
    fn drop(&mut self) {
        let removed = match std::fs::symlink_metadata(&self.0) {
            Ok(meta) if meta.is_dir() => std::fs::remove_dir_all(&self.0),
            Ok(_) => std::fs::remove_file(&self.0),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(error) => Err(error),
        };
        if let Err(error) = removed {
            tracing::warn!(path = %self.0.display(), %error, "a scratch file of the voice agent could not be removed");
        }
    }
}

impl Engine {
    /// The to-do file of the project that `asked` names, else of the one
    /// project that has one. `Err` is what the agent hears: no such project
    /// (with the names), no file, or a failure (its cause in the log).
    pub(crate) async fn todo_text(&self, asked: &str) -> Result<Arc<str>, String> {
        let projects = self
            .stored(|s| s.projects())
            .await
            .map_err(|error| unreadable("the projects could not be read", error))?;
        let projects: Vec<ProjectRow> = projects
            .into_iter()
            .filter(|project| project.kind == pb::ProjectKind::Git)
            .collect();
        if projects.is_empty() {
            return Err("This host has no git project, so there is no to-do file.".to_string());
        }
        let tools = self.tools().map_err(|error| unreadable("git is not found", error))?.clone();
        let project = match asked.trim() {
            "" => {
                let mut with_file = Vec::new();
                for project in &projects {
                    let env = match self.project_env(project) {
                        Ok(env) => env,
                        Err(error) => {
                            tracing::warn!(project = %project.name, %error, "a project is left out of the to-do files: no git environment");
                            continue;
                        }
                    };
                    if has_todo_file(&tools, Path::new(&project.main_path), &todo_rev(project), &env).await {
                        with_file.push(project);
                    }
                }
                only_one(&with_file, &projects)?.clone()
            }
            asked => named(asked, &projects)?.clone(),
        };
        let branch = base_branch(&project);
        project_file::check_branch_name(&branch).map_err(|error| unreadable("the base branch is not a branch name", error))?;
        if let Some(text) = self.todo_cache().get(&project.project_id, &branch, Instant::now()) {
            return Ok(text);
        }
        let env = self
            .project_env(&project)
            .map_err(|error| unreadable("the git environment", error))?;
        let main = Path::new(&project.main_path);
        if !project.origin_url.is_empty() {
            self.fetch_for_todo(&tools, &project, &branch, &env).await;
        }
        let rev = todo_rev(&project);
        let scratch = Scratch(
            self.tmp_folder()
                .map_err(|error| unreadable("state/tmp", error))?
                .join(format!("voice-todo-{}", new_id())),
        );
        match read_todo_file(&tools, main, &rev, &env, &scratch.0).await {
            Ok(Some(text)) => {
                let text: Arc<str> = text.into();
                self.todo_cache().put(&project.project_id, &branch, text.clone(), Instant::now());
                Ok(text)
            }
            Ok(None) => Err(format!("The project {} has no {TODO_FILE} on {rev}.", project.name)),
            Err(error) => Err(unreadable("the to-do file could not be read", error)),
        }
    }

    /// `git fetch origin -- <branch>` in the clone, in the project's turn
    /// (a workspace that is being made reads `FETCH_HEAD`), all within
    /// `VOICE_TODO_GIT_TIMEOUT`. A fetch that fails is a `warn`: the file is
    /// then read as the clone has it.
    async fn fetch_for_todo(&self, tools: &Tools, project: &ProjectRow, branch: &str, env: &[(String, String)]) {
        let deadline = tokio::time::Instant::now() + VOICE_TODO_GIT_TIMEOUT;
        let line = self.line(&project.project_id);
        let Ok(turn) = tokio::time::timeout_at(deadline, line.lock()).await else {
            tracing::warn!(project = %project.name, "no fetch of the to-do file: the project was busy");
            return;
        };
        let left = deadline.saturating_duration_since(tokio::time::Instant::now());
        let main = Path::new(&project.main_path);
        let fetched = run(&tools.git, &["fetch", "origin", "--", branch], main, env, left).await;
        drop(turn);
        // What git printed can hold a remote with a token: the log only.
        match fetched.and_then(|done| done.ok("git fetch origin")) {
            Ok(_) => {}
            Err(error) => tracing::warn!(project = %project.name, %error, "the fetch of the to-do file failed: the clone's copy is read"),
        }
    }
}

/// The cause goes to the log, and the agent hears that the file could not
/// be read.
fn unreadable(what: &str, error: impl std::fmt::Display) -> String {
    tracing::error!(%error, "{what} for the voice agent");
    "The to-do file could not be read.".to_string()
}

/// The branch that GitHub's to-do file is read from: the project's base
/// branch, else `main`.
fn base_branch(project: &ProjectRow) -> String {
    match project.settings.base_branch.trim() {
        "" => "main".to_string(),
        branch => branch.to_string(),
    }
}

/// `origin/<branch>`, or the branch itself for a clone with no origin.
fn todo_rev(project: &ProjectRow) -> String {
    match project.origin_url.is_empty() {
        true => base_branch(project),
        false => format!("origin/{}", base_branch(project)),
    }
}

/// True when the clone has the to-do file at `rev`, as it is now: no fetch.
async fn has_todo_file(tools: &Tools, main: &Path, rev: &str, env: &[(String, String)]) -> bool {
    if project_file::check_branch_name(rev.strip_prefix("origin/").unwrap_or(rev)).is_err() {
        return false;
    }
    let object = format!("{rev}:{TODO_FILE}");
    match run(&tools.git, &["cat-file", "-e", &object], main, env, VOICE_TODO_GIT_TIMEOUT).await {
        Ok(done) => done.success(),
        Err(error) => {
            tracing::warn!(%error, "a clone could not be asked for its to-do file");
            false
        }
    }
}

/// The to-do file of the clone `main` at `rev`, read by git into `out`
/// (it is bigger than what `run` keeps). `None`: no such revision, or no
/// such file in it.
async fn read_todo_file(
    tools: &Tools,
    main: &Path,
    rev: &str,
    env: &[(String, String)],
    out: &Path,
) -> Result<Option<String>, EngineError> {
    if git::commit_of(tools, main, rev, env).await?.is_none() {
        return Ok(None);
    }
    let object = format!("{rev}:{TODO_FILE}");
    if !run(&tools.git, &["cat-file", "-e", &object], main, env, VOICE_TODO_GIT_TIMEOUT)
        .await?
        .success()
    {
        return Ok(None);
    }
    run_to_file(&tools.git, &["cat-file", "blob", &object], main, env, VOICE_TODO_GIT_TIMEOUT, out)
        .await?
        .ok("git cat-file blob")?;
    let bytes = tokio::fs::read(out)
        .await
        .map_err(|error| EngineError::internal("the to-do file read by git", error))?;
    Ok(Some(String::from_utf8_lossy(&bytes).into_owned()))
}

/// A name for the ear: lower case, letters and digits only, so that "fit
/// fight" names `FitFight`.
fn spoken(name: &str) -> String {
    name.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect()
}

/// The project whose name is `asked`, ignoring case, spaces and signs;
/// else the one project whose name holds it. `Err`: what the agent hears,
/// with the names of the projects.
fn named<'a>(asked: &str, projects: &'a [ProjectRow]) -> Result<&'a ProjectRow, String> {
    let want = spoken(asked);
    if let Some(project) = projects.iter().find(|project| spoken(&project.name) == want) {
        return Ok(project);
    }
    let holding: Vec<&ProjectRow> = projects
        .iter()
        .filter(|project| !want.is_empty() && spoken(&project.name).contains(&want))
        .collect();
    match holding.as_slice() {
        [project] => Ok(*project),
        _ => Err(format!(
            "No project is named {}. The projects are: {}.",
            asked.trim(),
            names(projects)
        )),
    }
}

/// When no project is named: the one project that has a to-do file. `Err`:
/// what the agent hears, with the names to choose from.
fn only_one<'a>(with_file: &[&'a ProjectRow], projects: &[ProjectRow]) -> Result<&'a ProjectRow, String> {
    match with_file {
        [project] => Ok(*project),
        [] => Err(format!(
            "No project has a to-do file {TODO_FILE}. The projects are: {}.",
            names(projects)
        )),
        many => Err(format!(
            "Which project? These have a to-do file: {}.",
            many.iter().map(|project| project.name.as_str()).collect::<Vec<_>>().join(", ")
        )),
    }
}

fn names(projects: &[ProjectRow]) -> String {
    projects.iter().map(|project| project.name.as_str()).collect::<Vec<_>>().join(", ")
}

/// One `## <n>. <title>` of the file: its number, its title, and its text
/// from its heading to the next `## ` heading.
#[derive(Debug, PartialEq)]
struct Section<'a> {
    number: &'a str,
    title: &'a str,
    text: &'a str,
}

/// A heading line outside a code block: its level (the number of `#`) and
/// its text. `None` for any other line.
fn heading(line: &str) -> Option<(usize, &str)> {
    let level = line.bytes().take_while(|b| *b == b'#').count();
    let rest = line[level..].strip_prefix(' ')?;
    (level >= 1).then(|| (level, rest.trim()))
}

/// Each line of `text` with its byte offset, and whether it is inside a
/// code block (a fence line counts as inside).
fn lines(text: &str) -> impl Iterator<Item = (usize, &str, bool)> {
    let mut at = 0;
    let mut fenced = false;
    text.split_inclusive('\n').map(move |line| {
        let start = at;
        at += line.len();
        let trimmed = line.trim_start();
        let fence = trimmed.starts_with("```") || trimmed.starts_with("~~~");
        if fence {
            fenced = !fenced;
        }
        (start, line.trim_end_matches(['\n', '\r']), fenced || fence)
    })
}

/// The numbered sections of the file, in its order. What comes before the
/// first one, and a `## ` heading with no number, belong to no section.
fn sections(file: &str) -> Vec<Section<'_>> {
    let mut found: Vec<(usize, &str, &str)> = Vec::new();
    let mut ends: Vec<usize> = Vec::new();
    for (start, line, fenced) in lines(file) {
        let Some((2, text)) = heading(line).filter(|_| !fenced) else {
            continue;
        };
        ends.push(start);
        let Some((number, title)) = text.split_once(". ") else {
            continue;
        };
        if !number.is_empty() && number.bytes().all(|b| b.is_ascii_digit()) {
            found.push((start, number, title.trim()));
        }
    }
    ends.push(file.len());
    found
        .into_iter()
        .map(|(start, number, title)| {
            let end = ends.iter().copied().find(|end| *end > start).unwrap_or(file.len());
            Section {
                number,
                title,
                text: &file[start..end],
            }
        })
        .collect()
}

/// The words of a query: lower case, letters and digits, with the words
/// that rank nothing left out.
fn query_words(query: &str) -> Vec<String> {
    let mut words: Vec<String> = Vec::new();
    for word in query.split(|c: char| !c.is_alphanumeric()).map(str::to_lowercase) {
        if !word.is_empty() && !SKIPPED_WORDS.contains(&word.as_str()) && !words.contains(&word) {
            words.push(word);
        }
    }
    words
}

/// How many times `word` (lower case) starts a word of `lower`.
fn hits(lower: &str, word: &str) -> usize {
    lower
        .match_indices(word)
        .filter(|(at, _)| !lower[..*at].chars().next_back().is_some_and(char::is_alphanumeric))
        .count()
}

/// `find_todos`: the sections that hold the words of `query`, best first,
/// at most `VOICE_TODO_FOUND_MAX`, one line each, `section <n>: <title>
/// (<hits> hits)`. A section with more of the words comes first, then the
/// one with the higher score: a hit in a heading counts `HEADING_WEIGHT`, a
/// hit in the body one (at most `BODY_HITS_COUNTED` for a word), and the
/// words together `PHRASE_WEIGHT`. An empty query gives the last sections
/// of the file.
pub(crate) fn find(file: &str, query: &str) -> String {
    let all = sections(file);
    if all.is_empty() {
        return "The to-do file has no numbered section (## <n>. <title>).".to_string();
    }
    let words = query_words(query);
    let phrase = words.join(" ");
    if words.is_empty() {
        let last: Vec<String> = all
            .iter()
            .skip(all.len().saturating_sub(VOICE_TODO_FOUND_MAX))
            .map(|section| format!("section {}: {}", section.number, spoken_title(section.title)))
            .collect();
        return format!("The to-do file has {} sections. The last ones:\n{}", all.len(), last.join("\n"));
    }
    let mut ranked: Vec<(usize, usize, usize, &Section)> = Vec::new();
    for section in &all {
        let (mut heads, mut body) = (String::new(), String::new());
        for (_, line, fenced) in lines(section.text) {
            match heading(line).filter(|_| !fenced) {
                Some((_, text)) => heads.push_str(&text.to_lowercase()),
                None => body.push_str(&line.to_lowercase()),
            }
            heads.push('\n');
            body.push('\n');
        }
        let (mut matched, mut score, mut total) = (0, 0, 0);
        for word in &words {
            let (in_heads, in_body) = (hits(&heads, word), hits(&body, word));
            if in_heads + in_body > 0 {
                matched += 1;
            }
            score += in_heads * HEADING_WEIGHT + in_body.min(BODY_HITS_COUNTED);
            total += in_heads + in_body;
        }
        if words.len() > 1 {
            score += (hits(&heads, &phrase) + hits(&body, &phrase)) * PHRASE_WEIGHT;
        }
        if matched > 0 {
            ranked.push((matched, score, total, section));
        }
    }
    if ranked.is_empty() {
        return "No to-do matches.".to_string();
    }
    // Stable: equal ones keep the order of the file.
    ranked.sort_by_key(|(matched, score, ..)| std::cmp::Reverse((*matched, *score)));
    ranked
        .iter()
        .take(VOICE_TODO_FOUND_MAX)
        .map(|(_, _, total, section)| {
            let word = if *total == 1 { "hit" } else { "hits" };
            format!("section {}: {} ({total} {word})", section.number, spoken_title(section.title))
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// A title without the marks of Markdown that a voice would read out.
fn spoken_title(title: &str) -> String {
    title.chars().filter(|c| !matches!(c, '`' | '*')).collect()
}

/// The number that `read_todo` was asked for: `19`, `19.6`, also
/// `section 19`, `#19` or `19.`. `None`: not such a number.
fn asked_number(asked: &str) -> Option<String> {
    let trimmed = asked.trim();
    let lower = trimmed.to_lowercase();
    let rest = lower.strip_prefix("section").unwrap_or(&lower);
    let number = rest.trim().trim_start_matches(['#', '§']).trim().trim_end_matches('.');
    let parts: Vec<&str> = number.split('.').collect();
    let good = parts
        .iter()
        .all(|part| !part.is_empty() && part.bytes().all(|b| b.is_ascii_digit()));
    good.then(|| number.to_string())
}

/// `read_todo`: the text of section `asked` (`19`), or of its part
/// (`19.6`, a heading `### 19.6 …` or deeper, to the next heading of its
/// level or above), cut at `VOICE_TODO_READ_MAX_BYTES` with "…cut, ask for
/// a part" and the numbers of its parts. `Err`: what the agent hears.
pub(crate) fn read(file: &str, asked: &str) -> Result<String, String> {
    let number =
        asked_number(asked).ok_or_else(|| format!("Ask for a section by its number, such as 19 or 19.6, not {}.", asked.trim()))?;
    let all = sections(file);
    let top = number.split('.').next().unwrap_or(&number);
    let Some(section) = all.iter().find(|section| section.number == top) else {
        let last = all
            .last()
            .map_or(String::new(), |section| format!(" The last one is {}.", section.number));
        return Err(format!("The to-do file has no section {top}.{last}"));
    };
    let text = match number == top {
        true => section.text,
        false => part(section.text, &number).ok_or_else(|| {
            let parts = parts_of(section.text, top);
            match parts.is_empty() {
                true => format!("Section {top} has no part {number}."),
                false => format!("Section {top} has no part {number}. Its parts are {}.", parts.join(", ")),
            }
        })?,
    };
    Ok(capped(text.trim(), &number))
}

/// The text of the heading numbered `number` inside `text`, to the next
/// heading of its level or above.
fn part<'a>(text: &'a str, number: &str) -> Option<&'a str> {
    let mut start: Option<(usize, usize)> = None;
    for (at, line, fenced) in lines(text) {
        let Some((level, heading_text)) = heading(line).filter(|_| !fenced) else {
            continue;
        };
        match start {
            None if level >= 3 && heading_number(heading_text) == Some(number) => start = Some((at, level)),
            Some((from, own)) if level <= own => return Some(&text[from..at]),
            _ => {}
        }
    }
    start.map(|(from, _)| &text[from..])
}

/// The number at the start of a heading: `19.6` of `19.6 The title`.
fn heading_number(text: &str) -> Option<&str> {
    let first = text.split_whitespace().next()?.trim_end_matches('.');
    let good = first.contains('.')
        && first
            .split('.')
            .all(|part| !part.is_empty() && part.bytes().all(|b| b.is_ascii_digit()));
    good.then_some(first)
}

/// The numbers of the parts just below `number` inside `text`: `19.1` and
/// `19.2` of `19`, not `19.1.1`.
fn parts_of(text: &str, number: &str) -> Vec<String> {
    let depth = number.split('.').count() + 1;
    lines(text)
        .filter(|(_, _, fenced)| !fenced)
        .filter_map(|(_, line, _)| heading_number(heading(line)?.1))
        .filter(|found| found.split('.').count() == depth && found.starts_with(&format!("{number}.")))
        .map(str::to_string)
        .collect()
}

/// `text`, or its start cut at a line end within `VOICE_TODO_READ_MAX_BYTES`
/// (at a character when one line is that long) and "…cut, ask for a part",
/// with the numbers of the parts of `number` when it has some.
fn capped(text: &str, number: &str) -> String {
    if text.len() <= VOICE_TODO_READ_MAX_BYTES {
        return text.to_string();
    }
    let room = &text[..text.floor_char_boundary(VOICE_TODO_READ_MAX_BYTES)];
    // At a line end, unless that throws away more than half.
    let kept = match room.rfind('\n') {
        Some(end) if end > room.len() / 2 => &room[..end],
        _ => room,
    };
    let parts = parts_of(text, number);
    match parts.is_empty() {
        true => format!("{}\n…cut, ask for a part", kept.trim_end()),
        false => format!("{}\n…cut, ask for a part: {}", kept.trim_end(), parts.join(", ")),
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;

    const FILE: &str = "# To do\n\nIntro that is in no section: voice voice.\n\n\
## 1. An MCP page in the settings\n\nServers and tools.\n\n\
## 19. Ideas: drop a thought from the phone\n\nThe phone keeps a voice note.\n\n\
### 19.1 The share sheet\n\nShare from any app.\n\n\
### 19.6 Voice ideas\n\nTalk while walking.\n\n#### 19.6.1 Music\n\nKeep the music on.\n\n\
### 19.7 Later\n\nNothing yet.\n\n\
```\n## 20. Not a heading: inside a code block\n```\n\n\
## 73. Voice agent, version 1\n\nThe `voice` agent: a **brainstorm** partner.\n";

    fn project(name: &str) -> ProjectRow {
        ProjectRow {
            project_id: new_id(),
            name: name.into(),
            organization_id: String::new(),
            kind: pb::ProjectKind::Git,
            origin_url: String::new(),
            main_path: String::new(),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: 0,
        }
    }

    #[test]
    fn ev1_sections_are_the_numbered_level_two_headings_outside_code() {
        let found = sections(FILE);
        let numbers: Vec<&str> = found.iter().map(|section| section.number).collect();
        assert_eq!(numbers, ["1", "19", "73"]);
        assert_eq!(found[1].title, "Ideas: drop a thought from the phone");
        assert!(found[1].text.starts_with("## 19. Ideas"));
        // The code block with its fake heading stays in section 19.
        assert!(found[1].text.contains("## 20. Not a heading"));
        assert!(found[2].text.ends_with("partner.\n"));
    }

    #[test]
    fn ev1_find_ranks_headings_higher_and_says_the_hits() {
        // "voice": in 19 once in a heading (19.6) and once in the body; in
        // 73 the same. Equal ones keep the order of the file.
        let found = find(FILE, "voice");
        let lines: Vec<&str> = found.lines().collect();
        assert_eq!(
            lines,
            [
                "section 19: Ideas: drop a thought from the phone (2 hits)",
                "section 73: Voice agent, version 1 (2 hits)"
            ]
        );
        // Two words beat one: 73 has "brainstorm" and "voice".
        assert!(find(FILE, "the voice brainstorm").starts_with("section 73: Voice agent, version 1 (3 hits)"));
        // A word must start a word: "hone" is not in "phone".
        assert_eq!(find(FILE, "hone"), "No to-do matches.");
        assert_eq!(find(FILE, "settings"), "section 1: An MCP page in the settings (1 hit)");
        // No words: the last sections.
        assert_eq!(
            find(FILE, "  the "),
            "The to-do file has 3 sections. The last ones:\nsection 1: An MCP page in the settings\nsection 19: Ideas: drop a thought from the phone\nsection 73: Voice agent, version 1"
        );
    }

    #[test]
    fn ev1_find_ranks_the_words_said_together_above_a_long_section() {
        let file = format!(
            "## 1. Search everywhere\n\nThe web.\n{}\n## 2. Tools\n\nA web search by voice.\n",
            "Search the code.\n".repeat(30)
        );
        let found = find(&file, "web-search");
        assert_eq!(found, "section 2: Tools (2 hits)\nsection 1: Search everywhere (32 hits)");
    }

    #[test]
    fn ev1_find_gives_at_most_ten_sections() {
        let file: String = (1..=15).map(|n| format!("## {n}. Card {n}\n\nwalk\n\n")).collect();
        let found = find(&file, "walk");
        assert_eq!(found.lines().count(), VOICE_TODO_FOUND_MAX);
        assert!(found.starts_with("section 1: Card 1 (1 hit)\nsection 2:"));
    }

    #[test]
    fn ev1_read_gives_a_section_or_a_part() {
        let whole = read(FILE, "19").expect("section 19");
        assert!(whole.starts_with("## 19. Ideas") && whole.ends_with("```"), "{whole}");
        assert_eq!(
            read(FILE, "section 73.").expect("73"),
            "## 73. Voice agent, version 1\n\nThe `voice` agent: a **brainstorm** partner."
        );
        // A part runs to the next heading of its level, with what is deeper.
        assert_eq!(
            read(FILE, "19.6").expect("19.6"),
            "### 19.6 Voice ideas\n\nTalk while walking.\n\n#### 19.6.1 Music\n\nKeep the music on."
        );
        assert_eq!(read(FILE, "19.6.1").expect("19.6.1"), "#### 19.6.1 Music\n\nKeep the music on.");
        assert!(read(FILE, " #19.7 ").expect("19.7").starts_with("### 19.7 Later\n\nNothing yet."));
        assert_eq!(
            read(FILE, "5"),
            Err("The to-do file has no section 5. The last one is 73.".to_string())
        );
        assert_eq!(
            read(FILE, "19.4"),
            Err("Section 19 has no part 19.4. Its parts are 19.1, 19.6, 19.7.".to_string())
        );
        assert_eq!(read(FILE, "1.1"), Err("Section 1 has no part 1.1.".to_string()));
        assert_eq!(
            read(FILE, "voice"),
            Err("Ask for a section by its number, such as 19 or 19.6, not voice.".to_string())
        );
    }

    #[test]
    fn ev1_a_long_section_is_cut_at_a_line_and_names_its_parts() {
        let line = "é".repeat(99);
        let body: String = (0..40).map(|_| format!("{line}\n")).collect();
        let file = format!("## 7. Long\n\n### 7.1 One\n\n{body}### 7.2 Two\n\n{body}");
        let text = read(&file, "7").expect("7");
        let (kept, tail) = text.rsplit_once('\n').expect("a tail");
        assert_eq!(tail, "…cut, ask for a part: 7.1, 7.2");
        assert!(kept.len() <= VOICE_TODO_READ_MAX_BYTES);
        assert!(kept.ends_with(&line), "cut at a line end");
        // A part with no parts of its own: the plain line.
        assert!(read(&file, "7.2").expect("7.2").ends_with(&format!("{line}\n…cut, ask for a part")));
        // One line longer than the cap is cut at a character.
        let one = format!("## 8. One line\n{}", "é".repeat(VOICE_TODO_READ_MAX_BYTES));
        let cut = read(&one, "8").expect("8");
        assert!(cut.ends_with("é\n…cut, ask for a part"), "{}", &cut[..40]);
        assert!(cut.len() > VOICE_TODO_READ_MAX_BYTES / 2);
    }

    #[test]
    fn ev1_a_project_is_named_ignoring_case_and_spaces_or_listed() {
        let projects = [project("Pitwall"), project("FitFight"), project("FitFight Web")];
        assert_eq!(named("pitwall", &projects).map(|p| p.name.as_str()), Ok("Pitwall"));
        assert_eq!(named(" fit fight ", &projects).map(|p| p.name.as_str()), Ok("FitFight"));
        assert_eq!(named("web", &projects).map(|p| p.name.as_str()), Ok("FitFight Web"));
        assert_eq!(
            named("bastion", &projects).map(|p| p.name.as_str()),
            Err("No project is named bastion. The projects are: Pitwall, FitFight, FitFight Web.".to_string())
        );
        // Held by two names: not a pick.
        assert!(named("fit", &projects).is_err());
    }

    #[test]
    fn ev1_with_no_name_the_one_project_with_the_file_is_taken() {
        let projects = [project("Pitwall"), project("FitFight")];
        assert_eq!(only_one(&[&projects[1]], &projects).map(|p| p.name.as_str()), Ok("FitFight"));
        assert_eq!(
            only_one(&[], &projects).map(|p| p.name.as_str()),
            Err("No project has a to-do file docs/TODO.md. The projects are: Pitwall, FitFight.".to_string())
        );
        assert_eq!(
            only_one(&[&projects[0], &projects[1]], &projects).map(|p| p.name.as_str()),
            Err("Which project? These have a to-do file: Pitwall, FitFight.".to_string())
        );
    }

    #[test]
    fn ev1_the_cache_keeps_a_text_for_its_time_by_project_and_branch() {
        let cache = TodoCache::default();
        let at = Instant::now();
        cache.put("p1", "develop", Arc::from("old"), at);
        assert_eq!(cache.get("p1", "develop", at + Duration::from_secs(59)).as_deref(), Some("old"));
        assert_eq!(cache.get("p1", "develop", at + VOICE_TODO_CACHE), None);
        assert_eq!(cache.get("p1", "main", at), None);
        assert_eq!(cache.get("p2", "develop", at), None);
        cache.put("p1", "develop", Arc::from("new"), at + VOICE_TODO_CACHE);
        assert_eq!(cache.get("p1", "develop", at + VOICE_TODO_CACHE).as_deref(), Some("new"));
    }
}
