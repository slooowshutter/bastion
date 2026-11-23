//! What `read_log_file` hides in a Claude debug file (CONTRACTS-12.md 10.2).
//! The file can hold MCP HTTP headers and tokens (section 3), in layouts
//! that change with Claude's versions, so the rule fails closed: a line that
//! holds one of the words of 10.2, in any case, `basic` followed by white
//! space, or a URL with a user part, keeps only its time and level. The
//! caller gives whole lines only, so no line is judged in halves.

use std::borrow::Cow;

const REDACTED: &[u8] = b"[redacted]";

/// The words of 10.2, in lower case. `auth` holds `authorization` and
/// `oauth`, `key` holds `api-key` and `?key=`, `pass` holds `password`.
const WORDS: [&[u8]; 10] = [
    b"header", b"auth", b"bearer", b"key", b"cookie", b"token", b"secret", b"pass", b"sk-", b"sk_",
];

/// One whole line, its line end included, as it is sent.
pub(super) fn line(input: &[u8]) -> Cow<'_, [u8]> {
    if !holds_a_secret(input) {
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
    use super::{WORDS, line};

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
}
