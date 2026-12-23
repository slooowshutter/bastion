//! What `read_log_file` hides in a Claude debug file (CONTRACTS-12.md 10.2).
//! The file can hold MCP HTTP headers and tokens (section 3), in layouts
//! that change with Claude's versions, so the rule fails closed: a line that
//! holds one of the words of 10.2, in any case, `basic` followed by white
//! space, a URL with a user part, or a bare token (`secrets`), keeps only
//! its time and level. The caller gives whole lines only, so no line is
//! judged in halves.
//!
//! A log of the engine is sent to paired devices too: there `mask` hides
//! each bare token in place, with as many `*`, so its offsets stay those of
//! the file. The engine's own lines about git use `hide`.

use std::borrow::Cow;
use std::ops::Range;

const REDACTED: &[u8] = b"[redacted]";

/// The words of 10.2, in lower case. `auth` holds `authorization` and
/// `oauth`, `key` holds `api-key` and `?key=`, `pass` holds `password`.
const WORDS: [&[u8]; 10] = [
    b"header", b"auth", b"bearer", b"key", b"cookie", b"token", b"secret", b"pass", b"sk-", b"sk_",
];

/// One whole line, its line end included, as it is sent.
pub(crate) fn line(input: &[u8]) -> Cow<'_, [u8]> {
    if !holds_a_secret(input) && secrets(input).next().is_none() {
        return Cow::Borrowed(input);
    }
    let mut out = prefix(input).to_vec();
    out.extend_from_slice(REDACTED);
    if input.ends_with(b"\n") {
        out.push(b'\n');
    }
    Cow::Owned(out)
}

fn holds_a_secret(input: &[u8]) -> bool {
    let starts = |at: &[u8], word: &[u8]| at.get(..word.len()).is_some_and(|start| start.eq_ignore_ascii_case(word));
    // The first byte first: a file of many megabytes is judged at each read.
    (0..input.len()).any(|i| {
        let at = &input[i..];
        let first = at[0].to_ascii_lowercase();
        WORDS.iter().any(|word| word[0] == first && starts(at, word))
            || (first == b'b' && starts(at, b"basic") && white_space_first(&at[b"basic".len()..]))
            || (first == b':' && at.starts_with(b"://") && at[3..].iter().take_while(|&&b| b != b'/').any(|&b| b == b'@'))
    })
}

/// Each bare token of `bytes` becomes as many `*`: what is before and
/// after it stays, and so does the length.
pub(crate) fn mask(bytes: &mut [u8]) {
    let found: Vec<Range<usize>> = secrets(bytes).collect();
    for range in found {
        bytes[range].fill(b'*');
    }
}

/// `text` with each bare token masked, for a log line of the engine.
pub(crate) fn hide(text: &str) -> String {
    let mut bytes = text.as_bytes().to_vec();
    mask(&mut bytes);
    // Only ASCII bytes are masked, so the text stays UTF-8.
    String::from_utf8(bytes).unwrap_or_else(|error| String::from_utf8_lossy(error.as_bytes()).into_owned())
}

/// A GitHub token is its prefix and at least this many letters and digits;
/// so is an API key after `sk-` or `sk_`, and the user part of a URL that
/// has no password (a GitLab or hex token).
const GITHUB_MIN: usize = 20;
/// The shortest token after `Bearer` that is masked outside a header.
const BEARER_MIN: usize = 8;
/// The starts of an API key; its body follows their 3 bytes.
const KEY_STARTS: [&[u8]; 3] = [b"sk-", b"sk_", b"rk_"];
/// Prefixes of keys that are masked whatever the length of their body.
const KNOWN_KEYS: [&[u8]; 6] = [b"sk-ant-", b"sk-proj-", b"sk_live_", b"sk_test_", b"rk_live_", b"rk_test_"];
const GITHUB: [&[u8]; 5] = [b"ghp_", b"gho_", b"ghu_", b"ghs_", b"ghr_"];
const AMZ_SIGNATURE: &[u8] = b"x-amz-signature=";

/// The secret part of each bare token of `input`, wherever it is: after
/// `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_` or `github_pat_`, after a Slack
/// `xox<letter>-`, a JWT after its `eyJ` (two dots), the value of
/// `X-Amz-Signature=`, a key after `sk-` or `sk_` (`sk-ant-`, `sk_live_`),
/// the token after `Bearer`, and the user part of a URL up to its last `@`
/// (`user:password`, or a long token with no password).
fn secrets(input: &[u8]) -> impl Iterator<Item = Range<usize>> + '_ {
    let (mut at, mut no_jwt_before) = (0, 0);
    std::iter::from_fn(move || {
        while at < input.len() {
            if let Some(found) = secret_at(input, at, &mut no_jwt_before) {
                at = found.end.max(at + 1);
                return Some(found);
            }
            at += 1;
        }
        None
    })
}

/// The token that starts at `at`, if any. A JWT that fails at `at` fails at
/// each later `eyJ` of the same run too (its header ends at the same byte):
/// `no_jwt_before` skips those, so a run of `eyJeyJ…` is read once, not
/// once per `eyJ`.
fn secret_at(input: &[u8], at: usize, no_jwt_before: &mut usize) -> Option<Range<usize>> {
    let here = &input[at..];
    // The end of the run of `ok` bytes from `from`.
    let run = |from: usize, ok: fn(&u8) -> bool| from + input.get(from..).map_or(0, |rest| rest.iter().take_while(|b| ok(b)).count());
    let long = |from: usize, ok: fn(&u8) -> bool, min: usize| Some(from..run(from, ok)).filter(|range| range.len() >= min);
    let base64 = |b: &u8| b.is_ascii_alphanumeric() || *b == b'-' || *b == b'_';
    // The start of a word: no letter, digit, `-` or `_` before it. A key
    // after `/` or `.` is still a key.
    let word_start = at == 0 || !base64(&input[at - 1]);
    match here[0] {
        b'g' if GITHUB.iter().any(|prefix| here.starts_with(prefix)) => long(at + 4, u8::is_ascii_alphanumeric, GITHUB_MIN),
        b'g' if here.starts_with(b"github_pat_") => long(at + 11, |b| b.is_ascii_alphanumeric() || *b == b'_', GITHUB_MIN),
        b'x' if here.len() > 5 && here.starts_with(b"xox") && here[3].is_ascii_lowercase() && here[4] == b'-' => {
            long(at + 5, |b| b.is_ascii_alphanumeric() || *b == b'-', 10)
        }
        b'x' | b'X'
            if here
                .get(..AMZ_SIGNATURE.len())
                .is_some_and(|name| name.eq_ignore_ascii_case(AMZ_SIGNATURE)) =>
        {
            long(at + AMZ_SIGNATURE.len(), u8::is_ascii_alphanumeric, 1)
        }
        b'e' if at >= *no_jwt_before && here.starts_with(b"eyJ") => {
            let jwt = || {
                let header = long(at + 3, base64, 8)?;
                let payload = long(header.end + 1, base64, 8).filter(|_| input.get(header.end) == Some(&b'.'))?;
                (input.get(payload.end) == Some(&b'.')).then(|| at + 3..run(payload.end + 1, base64))
            };
            let found = jwt();
            if found.is_none() {
                *no_jwt_before = run(at + 3, base64);
            }
            found
        }
        b's' | b'r' if word_start && KEY_STARTS.iter().any(|start| here.starts_with(start)) => {
            // A key: a known prefix, or a long body. After `/` or `.` the
            // long body also needs a digit, so a word in a path
            // (`/repo/sk-learn-experiments`) stays; elsewhere it does not,
            // as a random key can have none. Too much masked only hides a
            // few characters; too little leaks a key.
            let body = long(at + 3, base64, 1)?;
            let known = KNOWN_KEYS.iter().any(|known| here.starts_with(known));
            let in_path = at > 0 && b"/.".contains(&input[at - 1]);
            let digit = || input[body.clone()].iter().any(u8::is_ascii_digit);
            (known || (body.len() >= GITHUB_MIN && (!in_path || digit()))).then_some(body)
        }
        b'b' | b'B' if here.get(..6).is_some_and(|word| word.eq_ignore_ascii_case(b"bearer")) => {
            // Spaces or tabs only: a line end ends the header.
            let token = run(at + 6, |b| *b == b' ' || *b == b'\t');
            // In a header (`Authorization:`, `"Bearer …"`) any token; in
            // other text one of `BEARER_MIN` or more, so "the bearer of
            // news" stays.
            let before = input[..at]
                .iter()
                .rposition(|b| *b != b' ' && *b != b'\t')
                .map(|place| input[place]);
            let min = if matches!(before, Some(b':' | b'"')) { 1 } else { BEARER_MIN };
            // RFC 6750: the characters of a bearer token.
            long(token, |b| b.is_ascii_alphanumeric() || b"-._~+/=".contains(b), min).filter(|_| token > at + 6)
        }
        b':' if here.starts_with(b"://") => {
            // The user part runs to the last `@` before the host's end: a
            // password can hold an `@` (`u:p@ss@host`).
            let authority = run(at + 3, |b| b.is_ascii_graphic() && !b"/\"'<>".contains(b));
            let user = at + 3..at + 3 + input[at + 3..authority].iter().rposition(|&b| b == b'@')?;
            (input[user.clone()].contains(&b':') || user.len() >= GITHUB_MIN).then_some(user)
        }
        _ => None,
    }
}

/// The marks that start a token of `secrets`, in lower case.
const TOKEN_STARTS: [&[u8]; 14] = [
    b"ghp_",
    b"gho_",
    b"ghu_",
    b"ghs_",
    b"ghr_",
    b"github_pat_",
    b"xox",
    b"eyj",
    b"x-amz-signature=",
    b"sk-",
    b"sk_",
    b"rk_",
    b"bearer",
    b"://",
];

/// Where the end of `bytes`, the last bytes of a log that is being
/// written, could still grow into a token that `mask` does not see yet
/// (`ghp_aBcD` before the rest is written): the start of its last word, or
/// of the two last words (`Bearer ab`), when it holds a mark of
/// `TOKEN_STARTS` or ends with its first bytes. `None`: the end can be
/// sent as it is.
pub(crate) fn open_end(bytes: &[u8]) -> Option<usize> {
    if bytes.last().is_none_or(u8::is_ascii_whitespace) {
        return None;
    }
    let word_start = |end: usize| bytes[..end].iter().rposition(u8::is_ascii_whitespace).map_or(0, |space| space + 1);
    let opens = |from: usize| {
        let tail = bytes[from..].to_ascii_lowercase();
        TOKEN_STARTS
            .iter()
            .any(|mark| tail.windows(mark.len()).any(|seen| seen == *mark) || (1..mark.len()).any(|cut| tail.ends_with(&mark[..cut])))
    };
    let last = word_start(bytes.len());
    if opens(last) {
        return Some(last);
    }
    let before = word_start(bytes[..last].iter().rposition(|b| !b.is_ascii_whitespace())? + 1);
    opens(before).then_some(before)
}

/// True when `text` starts with a white space, in ASCII or not.
fn white_space_first(text: &[u8]) -> bool {
    text.utf8_chunks()
        .next()
        .and_then(|chunk| chunk.valid().chars().next())
        .is_some_and(char::is_whitespace)
}

/// The `<ISO time> [<LEVEL>] ` that starts a line, else nothing. Strict, so
/// the part kept can hold no secret: the time is digits and `-:.TZ+` with a
/// `T` and a `:`, the level upper case letters.
fn prefix(input: &[u8]) -> &[u8] {
    let is_time =
        |time: &[u8]| time.contains(&b'T') && time.contains(&b':') && time.iter().all(|b| b.is_ascii_digit() || b"-:.TZ+".contains(b));
    let Some(time) = input.iter().position(|&b| b == b' ').filter(|&n| is_time(&input[..n])) else {
        return &[];
    };
    let level = &input[time + 1..];
    let Some(close) = level.iter().position(|&b| b == b']') else {
        return &[];
    };
    let named = level.first() == Some(&b'[') && close > 1 && level[1..close].iter().all(u8::is_ascii_uppercase);
    if !named || level.get(close + 1) != Some(&b' ') {
        return &[];
    }
    &input[..time + 1 + close + 2]
}

#[cfg(test)]
mod tests {
    use super::{WORDS, hide, line, mask, open_end};

    fn sent(input: &str) -> String {
        String::from_utf8(line(input.as_bytes()).into_owned()).expect("UTF-8")
    }

    #[test]
    fn e1204_a_line_with_a_word_of_10_2_keeps_only_its_time_and_level() {
        let input = "2026-11-22T18:43:07.773Z [DEBUG] MCP server \"notion\": HTTP transport options: {\"url\":\"https://mcp.notion.com/mcp\",\"headers\":{\"Authorization\":\"Bearer sk-live-123\"}}\n";
        assert_eq!(sent(input), "2026-11-22T18:43:07.773Z [DEBUG] [redacted]\n");
        // Every word, in any case, and the line end stays as it was.
        for word in WORDS {
            let word = String::from_utf8(word.to_ascii_uppercase()).expect("word");
            assert_eq!(
                sent(&format!("2026-11-22T18:43:07.773Z [WARN] a {word}x")),
                "2026-11-22T18:43:07.773Z [WARN] [redacted]"
            );
        }
        // Not a word of 10.2: as it is.
        let plain = "2026-11-22T18:43:07.773Z [DEBUG] MCP server \"x\": Successfully connected in 412ms\n";
        assert_eq!(sent(plain), plain);
        assert_eq!(sent("basically fine\n"), "basically fine\n");
    }

    #[test]
    fn e1204_a_bearer_after_a_tab_or_a_header_split_over_two_lines_is_redacted() {
        assert_eq!(
            sent("2026-11-22T18:43:07.773Z [DEBUG] Bearer\tabc\n"),
            "2026-11-22T18:43:07.773Z [DEBUG] [redacted]\n"
        );
        // A headers object that Claude wrote over two lines: each line is judged on its own.
        assert_eq!(
            sent("2026-11-22T18:43:07.773Z [DEBUG] options: {\"headers\": {\n"),
            "2026-11-22T18:43:07.773Z [DEBUG] [redacted]\n"
        );
        assert_eq!(sent("  \"X-Api-Key\": \"s3cret-value\"}}\n"), "[redacted]\n");
        assert_eq!(sent("  \"Cookie\": \"sid=1\"}}\n"), "[redacted]\n");
    }

    #[test]
    fn e1204_only_a_real_time_and_level_are_kept() {
        for input in [
            "sk-live-123 [DEBUG] token\n",
            "2026-11-22T18:43:07.773Z sk-live-123 [DEBUG] token\n",
            "2026-11-22T18:43:07.773Z [Debug sk] token\n",
            "2026-11-22T18:43:07.773Z [] token\n",
            "2026-11-22T18:43:07.773Z [DEBUG]token\n",
            " [DEBUG] token\n",
            "839201 [DEBUG] password\n",
        ] {
            assert_eq!(sent(input), "[redacted]\n", "{input}");
        }
    }

    #[test]
    fn e1204_the_wider_words_of_10_2_a_basic_after_any_white_space_and_a_url_with_a_user_are_redacted() {
        let red = "2026-11-22T18:43:07.773Z [DEBUG] [redacted]\n";
        for input in [
            "  \"X-Notion-Key\": \"ntn_123\"",
            "GET https://api.example.com/v1/items?key=abc",
            "connecting to https://u:p@h/x",
            "connecting to HTTPS://user@host",
            "the scheme Basic\tabc",
            "the scheme BASIC abc",
            "basic\u{a0}abc",
            "stripe sk_live_x",
            "anthropic SK-ant-1",
            "an OAuth flow",
            "a passwd file",
        ] {
            assert_eq!(sent(&format!("2026-11-22T18:43:07.773Z [DEBUG] {input}\n")), red, "{input}");
        }
        // No word of 10.2, no user before the next `/`, `basic` with no white space after it: as it is.
        for input in [
            "2026-11-22T18:43:07.773Z [DEBUG] fetched https://h/x@y in 3ms\n",
            "2026-11-22T18:43:07.773Z [DEBUG] a basically fine start\n",
            "2026-11-22T18:43:07.773Z [DEBUG] mail a@b about it\n",
        ] {
            assert_eq!(sent(input), input);
        }
    }

    #[test]
    fn e1204_no_header_or_token_of_the_recorded_debug_file_is_sent() {
        let fixture = concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../tests/fixtures/claude-debug/start-unfiltered.txt"
        );
        let text = std::fs::read(fixture).expect("the fixture");
        let mut redacted = 0;
        for raw in text.split_inclusive(|&b| b == b'\n') {
            let out = line(raw);
            let shown = String::from_utf8_lossy(&out).to_lowercase();
            for word in ["header", "token", "authorization", "bearer", "claude-code/2.1.322 (sdk-cli"] {
                assert!(!shown.contains(word), "{word} was sent: {shown}");
            }
            if out != raw {
                redacted += 1;
                assert!(shown.ends_with("] [redacted]\n"), "the time and level stay: {shown}");
            }
            assert_eq!(out.ends_with(b"\n"), raw.ends_with(b"\n"));
        }
        assert!(redacted >= 28, "{redacted} lines redacted");
    }

    /// Fix wave "work", item 4: a token with no word of 10.2 beside it, in
    /// a debug line or in a log of the engine: GitHub, Slack, a JWT, an S3
    /// signature, and the user and password of a URL.
    const BARE: [(&str, &str); 9] = [
        ("cloned with ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789", "ghp_"),
        ("gho_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789 used", "gho_"),
        ("ghs_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789", "ghs_"),
        ("github_pat_11ABCDEFG0123456789_abcdefghijklmnopqrstuvwxyz", "github_pat_"),
        ("posted with xoxb-1234567890-0987654321-AbCdEfGhIjKlMnOp", "xoxb-"),
        ("xoxp-1234567890-0987654321-AbCdEfGh", "xoxp-"),
        (
            "jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U done",
            "eyJ",
        ),
        (
            "GET https://b.s3.amazonaws.com/o?X-Amz-Date=20261125&X-Amz-Signature=fe5f80f77d5fa3beca038a248ff027d0445342fe2855ddc963176630326f1024",
            "X-Amz-Signature=",
        ),
        ("fatal: unable to access 'https://bob:hunter2hunter2@git.example.com/a.git/'", "://"),
    ];

    #[test]
    fn fix_work_a_debug_line_with_a_bare_token_is_redacted() {
        for (input, _) in BARE {
            let input = format!("2026-11-22T18:43:07.773Z [DEBUG] {input}\n");
            assert_eq!(sent(&input), "2026-11-22T18:43:07.773Z [DEBUG] [redacted]\n", "{input}");
        }
    }

    #[test]
    fn fix_work_a_bare_token_is_masked_in_place_with_the_same_length() {
        for (input, kept) in BARE {
            let mut bytes = input.as_bytes().to_vec();
            mask(&mut bytes);
            let masked = String::from_utf8(bytes).expect("UTF-8");
            assert_eq!(masked.len(), input.len(), "{input}");
            assert!(masked.contains(&format!("{kept}****")), "{masked}");
            for secret in ["0123456789", "1234567890", "IUzI1NiJ9", "fe5f80f77d", "hunter2", "bob:"] {
                assert!(!masked.contains(secret), "{secret} in {masked}");
            }
            assert_eq!(hide(input), masked);
        }
        // What is around a token stays, and text with no token is as it is.
        assert_eq!(
            hide("token ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789 ok"),
            format!("token ghp_{} ok", "*".repeat(36))
        );
        for plain in [
            "fetched https://github.com/a/b.git in 3ms",
            "ssh://git@github.com/a/b.git",
            "the branch ghp_short stays",
            "eyJ is not a token without two dots",
            "https://host:8080/path@x",
            "a café ✓",
        ] {
            assert_eq!(hide(plain), plain);
        }
    }
    /// The lead's finding 2: a long run of `eyJ` is read once. The old scan
    /// read the rest of the run at each `eyJ`: 1 MiB took minutes.
    #[test]
    fn fix_agents_engine_a_long_run_of_jwt_starts_is_read_in_linear_time() {
        // The time that the thread runs, not the time that passes: on a busy
        // Mac it waits for a processor most of the time.
        let ran = || rustix::time::clock_gettime(rustix::time::ClockId::ThreadCPUTime);
        for piece in ["eyJ", "eyJ-", "eyJ_x"] {
            let text = piece.repeat((1 << 20) / piece.len());
            let started = ran();
            let mut bytes = text.clone().into_bytes();
            mask(&mut bytes);
            assert_eq!(line(text.as_bytes()).len(), text.len(), "{piece}: no token, no word: as it is");
            let took = std::time::Duration::try_from(ran() - started).expect("a clock that goes on");
            assert!(took < std::time::Duration::from_secs(1), "{piece}: {took:?}");
        }
        // A JWT after a run of `eyJ` that is none is still found.
        let mut bytes = format!("{}eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.sig", "eyJ".repeat(100)).into_bytes();
        mask(&mut bytes);
        assert!(!String::from_utf8(bytes).expect("UTF-8").contains("IUzI1NiJ9"));
    }

    /// The lead's finding 3: tokens that `mask` let through.
    /// The security review of wave 2: the Bearer and key rules err toward
    /// masking. A header masks any token, prose a long one only; a key
    /// after `/` or `.` is masked by its body, a word there is not.
    #[test]
    fn fix_agents_engine_bearer_and_keys_err_toward_masking() {
        for (input, masked) in [
            // The header form, in any case and spacing.
            ("Authorization: Bearer ab", "Authorization: Bearer **".to_string()),
            ("authorization :bearer\tx", "authorization :bearer\t*".to_string()),
            // The quoted form.
            (r#"{"auth":"Bearer xyz"}"#, r#"{"auth":"Bearer ***"}"#.to_string()),
            // The prose form: 8 or more, with no digit too.
            ("the bearer abcdefgh came", "the bearer ******** came".to_string()),
            // A key after `/` or `.`: a known prefix at any length, or a
            // long body with a digit.
            ("/keys/sk-proj-ab", "/keys/sk-*******".to_string()),
            ("cfg.sk_live_x", "cfg.sk_******".to_string()),
            ("/x/rk_test_1", "/x/rk_******".to_string()),
            ("/x/sk-AbCdEf0123456789ghijkl", format!("/x/sk-{}", "*".repeat(22))),
            // A long key with no digit, at a word start.
            ("key sk-AbCdEfGhIjKlMnOpQrStUvWx", format!("key sk-{}", "*".repeat(24))),
        ] {
            assert_eq!(hide(input), masked, "{input}");
        }
        // Prose with a short word, and a short word after `/`.
        for plain in ["the bearer of news", "/repo/sk-learn-x", "Bearer\nab"] {
            assert_eq!(hide(plain), plain);
        }
    }

    #[test]
    fn fix_agents_engine_more_bare_tokens_are_masked() {
        for (input, masked) in [
            (
                "https://0123456789abcdef0123456789abcdef01234567@github.com/a.git",
                format!("https://{}@github.com/a.git", "*".repeat(40)),
            ),
            (
                "https://glpat-AbCdEfGhIjKlMnOpQrSt@gitlab.com/a.git",
                format!("https://{}@gitlab.com/a.git", "*".repeat(26)),
            ),
            ("https://u:p@ss@host/x", "https://******@host/x".to_string()),
            (
                "key sk-ant-api03-AbCdEfGhIjKlMnOpQrStUv done",
                format!("key sk-{} done", "*".repeat(32)),
            ),
            ("sk_live_51HAbCdEfGhIjKlMnOpQr", format!("sk_{}", "*".repeat(26))),
            ("sk_test_51HAbCdEfGhIjKlMnOpQr", format!("sk_{}", "*".repeat(26))),
            (
                "Authorization: Bearer abc.def-ghi_jk1",
                format!("Authorization: Bearer {}", "*".repeat(15)),
            ),
            ("BEARER\tabc12345", format!("BEARER\t{}", "*".repeat(8))),
        ] {
            assert_eq!(hide(input), masked, "{input}");
        }
        // Not tokens: a short user with no password, `sk-` inside a word,
        // a short key, `bearer` with nothing after it.
        for plain in [
            "ssh://git@github.com/a/b.git",
            "the task-runner-and-its-very-long-name",
            "a disk_image_of_the_build_machine",
            "sk-short",
            "the bearer",
        ] {
            assert_eq!(hide(plain), plain);
        }
        // The check of wave 2: prose with `bearer`, a token on the next
        // line, and a word with `sk-` or `sk_` after `/` or a dot.
        for plain in [
            "the bearer of news came at 10am",
            "Bearer\nabc123456789",
            "/repo/sk-learn-x",
            "/repo/sk-learn-experiments-and-their-results",
            "pkg.sk_learn_experiments_and_their_results",
        ] {
            assert_eq!(hide(plain), plain);
        }
    }

    /// The end of a log that is being written is held back while it could
    /// still grow into a token.
    #[test]
    fn fix_agents_engine_an_open_end_is_found() {
        assert_eq!(open_end(b"pushed ghp_aBcD"), Some(7));
        assert_eq!(open_end(b"Authorization: Bearer 12"), Some(15));
        assert_eq!(open_end(b"Authorization: Bearer"), Some(15));
        assert_eq!(open_end(b"to https://bob:hu"), Some(3));
        assert_eq!(open_end(b"half a mark g"), Some(12));
        assert_eq!(open_end(b"jwt eyJhbGciOiJIUzI1NiJ9.eyJz"), Some(4));
        for done in [&b"0123456789"[..], b"progress 50%", b"ends with a line end\n", b""] {
            assert_eq!(open_end(done), None, "{}", String::from_utf8_lossy(done));
        }
    }
}
