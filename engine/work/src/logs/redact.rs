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
pub(super) fn line(input: &[u8]) -> Cow<'_, [u8]> {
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

/// A GitHub token is its prefix and at least this many letters and digits.
const GITHUB_MIN: usize = 20;
const GITHUB: [&[u8]; 5] = [b"ghp_", b"gho_", b"ghu_", b"ghs_", b"ghr_"];
const AMZ_SIGNATURE: &[u8] = b"x-amz-signature=";

/// The secret part of each bare token of `input`, wherever it is: after
/// `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_` or `github_pat_`, after a Slack
/// `xox<letter>-`, a JWT after its `eyJ` (two dots), the value of
/// `X-Amz-Signature=`, and the `user:password` of a URL.
fn secrets(input: &[u8]) -> impl Iterator<Item = Range<usize>> + '_ {
    let mut at = 0;
    std::iter::from_fn(move || {
        while at < input.len() {
            if let Some(found) = secret_at(input, at) {
                at = found.end.max(at + 1);
                return Some(found);
            }
            at += 1;
        }
        None
    })
}

fn secret_at(input: &[u8], at: usize) -> Option<Range<usize>> {
    let here = &input[at..];
    // The end of the run of `ok` bytes from `from`.
    let run = |from: usize, ok: fn(&u8) -> bool| from + input.get(from..).map_or(0, |rest| rest.iter().take_while(|b| ok(b)).count());
    let long = |from: usize, ok: fn(&u8) -> bool, min: usize| Some(from..run(from, ok)).filter(|range| range.len() >= min);
    let base64 = |b: &u8| b.is_ascii_alphanumeric() || *b == b'-' || *b == b'_';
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
        b'e' if here.starts_with(b"eyJ") => {
            let header = long(at + 3, base64, 8)?;
            let payload = long(header.end + 1, base64, 8).filter(|_| input.get(header.end) == Some(&b'.'))?;
            (input.get(payload.end) == Some(&b'.')).then(|| at + 3..run(payload.end + 1, base64))
        }
        b':' if here.starts_with(b"://") => {
            let user = long(at + 3, |b| b.is_ascii_graphic() && !b"/@\"'<>".contains(b), 1)?;
            (input.get(user.end) == Some(&b'@') && input[user.clone()].contains(&b':')).then_some(user)
        }
        _ => None,
    }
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
    use super::{WORDS, hide, line, mask};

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
}
