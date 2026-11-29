//! Card E1301. The reader of an env file (CONTRACTS-13.md 2.2): the subset
//! of dotenv that real files use. Pure: bytes in, keys and values out.
//!
//! **Secrets.** Every value here can be a secret. Nothing in this file logs,
//! and its callers never log a value: a path and a key's name only.

use std::collections::HashMap;

use bastion_core::limits::FILE_READ_MAX_BYTES;

/// One env file, read by the rules of 2.2. Reading is linear in the size of
/// the file: a hostile file of a cloned project costs one pass.
pub(crate) struct EnvFile(Values);

impl EnvFile {
    /// Reads the bytes of an env file. `beside` is the file `.env` of the
    /// same folder, read before, for `${NAME}` (rule 5): `None` for `.env`
    /// itself, and when the folder has none. The finder reads each folder's
    /// `.env` once and gives it to every `.env.*` of that folder. Bytes that
    /// are not UTF-8 read as U+FFFD.
    pub(crate) fn read(bytes: &[u8], beside: Option<&EnvFile>) -> EnvFile {
        let none = Values::default();
        EnvFile(Values::read(bytes, beside.map_or(&none, |beside| &beside.0)))
    }

    /// The keys and values, in the order in which each key first appears; a
    /// key given twice has its later value (rule 6).
    pub(crate) fn values(&self) -> &[(String, String)] {
        &self.0.list
    }
}

/// `EnvFile::read` with the bytes of the `.env` beside, as the tests below
/// write it.
#[cfg(test)]
fn parse(bytes: &[u8], beside: Option<&[u8]>) -> Vec<(String, String)> {
    let beside = beside.map(|beside| EnvFile::read(beside, None));
    EnvFile::read(bytes, beside.as_ref()).0.list
}

#[cfg(test)]
thread_local! {
    /// The files that `Values::read` read on this thread: a test of the
    /// finder counts the reads of a folder's `.env`.
    pub(super) static READS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// The keys and values read so far, each key once.
#[derive(Default)]
struct Values {
    list: Vec<(String, String)>,
    index: HashMap<String, usize>,
    /// The bytes of every value held, for the cap of `expand`.
    total: usize,
}

impl Values {
    fn get(&self, key: &str) -> Option<&str> {
        self.index.get(key).map(|&at| self.list[at].1.as_str())
    }

    fn set(&mut self, key: &str, value: String) {
        self.total += value.len();
        match self.index.get(key) {
            Some(&at) => {
                self.total -= self.list[at].1.len();
                self.list[at].1 = value;
            }
            None => {
                self.index.insert(key.to_string(), self.list.len());
                self.list.push((key.to_string(), value));
            }
        }
    }

    /// Reads a whole file. Lines end at `\n`, and a `\r` before it is
    /// removed; a quoted value can go on over several lines.
    fn read(bytes: &[u8], beside: &Values) -> Values {
        #[cfg(test)]
        READS.with(|reads| reads.set(reads.get() + 1));
        let text = String::from_utf8_lossy(bytes).replace("\r\n", "\n");
        let mut values = Values::default();
        let mut at = 0;
        while at < text.len() {
            let end = line_end(&text, at);
            let line = &text[at..end];
            let Some((key, offset)) = entry(line) else {
                at = end + 1;
                continue;
            };
            let start = at + offset;
            let rest = &text[start..];
            let read = if let Some(inside) = rest.strip_prefix('\'') {
                // Rule 4: as it is, up to the next `'`.
                inside
                    .find('\'')
                    .map(|close| (Some(inside[..close].to_string()), start + 1 + close))
            } else if let Some(inside) = rest.strip_prefix('"') {
                double_quoted(inside).map(|(value, close)| (values.expand(&value, beside), start + 1 + close))
            } else {
                let value = &line[offset..];
                let value = value.find(" #").map_or(value, |comment| &value[..comment]);
                Some((values.expand(value.trim(), beside), start))
            };
            match read {
                Some((value, last)) => {
                    // `None`: the expansion passed the cap, and the key is
                    // left out.
                    if let Some(value) = value {
                        values.set(key, value);
                    }
                    // The rest of the line of the closing quote is not read.
                    at = line_end(&text, last) + 1;
                }
                // A quote that never closes: this line is skipped.
                None => at = end + 1,
            }
        }
        values
    }

    /// `${NAME}` in `value`: the value of `NAME` given earlier in this file,
    /// else in `beside`, else empty (rule 5). Nothing else is expanded.
    /// `None` when the values of the file would pass `FILE_READ_MAX_BYTES`
    /// in all: `B=${A}${A}`, `C=${B}${B}`… doubles at each line, and a file
    /// of a cloned project must not fill the host's memory (rule 5's cap).
    fn expand(&self, value: &str, beside: &Values) -> Option<String> {
        let room = (FILE_READ_MAX_BYTES as usize).saturating_sub(self.total);
        let mut out = String::with_capacity(value.len().min(room));
        let mut rest = value;
        while let Some(open) = rest.find("${") {
            out.push_str(&rest[..open]);
            let after = &rest[open + 2..];
            // The name runs over the characters of a key only, so a `${`
            // that holds none is passed in one step: a search for the next
            // `}` from each `${` of a long value would cost its length again
            // for each one.
            let length = after
                .bytes()
                .take_while(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'-'))
                .count();
            let name = &after[..length];
            if after[length..].starts_with('}') && is_key(name) {
                out.push_str(self.get(name).or_else(|| beside.get(name)).unwrap_or_default());
                if out.len() > room {
                    return None;
                }
                rest = &after[length + 1..];
            } else {
                out.push_str("${");
                rest = after;
            }
        }
        out.push_str(rest);
        (out.len() <= room).then_some(out)
    }
}

/// The byte of the `\n` that ends the line at `at`, or the end of `text`.
fn line_end(text: &str, at: usize) -> usize {
    text[at..].find('\n').map_or(text.len(), |n| at + n)
}

/// The key of a line and the byte where its value starts (rules 1 to 3).
/// `None` for a blank line, a comment, and a line without `KEY =`.
fn entry(line: &str) -> Option<(&str, usize)> {
    let blanks = |text: &str| text.len() - text.trim_start_matches([' ', '\t']).len();
    let mut at = blanks(line);
    let body = &line[at..];
    if body.is_empty() || body.starts_with('#') {
        return None;
    }
    if let Some(after) = body.strip_prefix("export")
        && after.starts_with([' ', '\t'])
    {
        at += "export".len() + blanks(after);
    }
    let body = &line[at..];
    let length = body
        .bytes()
        .enumerate()
        .take_while(|&(i, b)| b.is_ascii_alphabetic() || b == b'_' || (i > 0 && (b.is_ascii_digit() || matches!(b, b'.' | b'-'))))
        .count();
    if length == 0 {
        return None;
    }
    let key = &body[..length];
    let after = &body[length..];
    let equals = after.trim_start_matches([' ', '\t']).strip_prefix('=')?;
    let value = equals.trim_start_matches([' ', '\t']);
    Some((key, line.len() - value.len()))
}

/// `[A-Za-z_][A-Za-z0-9_.-]*`, the rule of a key and of a `${NAME}`.
fn is_key(name: &str) -> bool {
    let mut bytes = name.bytes();
    bytes.next().is_some_and(|b| b.is_ascii_alphabetic() || b == b'_')
        && bytes.all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'-'))
}

/// A value after its opening `"`: up to the next `"` not after a `\`, with
/// `\n`, `\r`, `\t`, `\"` and `\\` made their character (rule 4). Gives the
/// value and the byte of the closing quote, or `None` when it never closes.
fn double_quoted(text: &str) -> Option<(String, usize)> {
    let mut out = String::new();
    let mut chars = text.char_indices();
    while let Some((at, c)) = chars.next() {
        match c {
            '"' => return Some((out, at)),
            '\\' => match chars.next() {
                Some((_, 'n')) => out.push('\n'),
                Some((_, 'r')) => out.push('\r'),
                Some((_, 't')) => out.push('\t'),
                Some((_, '"')) => out.push('"'),
                Some((_, '\\')) => out.push('\\'),
                Some((_, other)) => {
                    out.push('\\');
                    out.push(other);
                }
                None => return None,
            },
            c => out.push(c),
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(text: &str) -> Vec<(String, String)> {
        parse(text.as_bytes(), None)
    }

    fn pairs(list: &[(&str, &str)]) -> Vec<(String, String)> {
        list.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect()
    }

    /// Reads `file` and says how long it took.
    fn timed(file: &str) -> (Vec<(String, String)>, std::time::Duration) {
        let started = std::time::Instant::now();
        let values = parse(file.as_bytes(), None);
        (values, started.elapsed())
    }

    // A linear read takes about 0.25 s in a debug build; the quadratic ones
    // these tests guard against took 5 s to minutes. 15 s leaves room for a
    // gate that runs at a load of several hundred (25 Nov: 1 s failed there).
    const LINEAR: std::time::Duration = std::time::Duration::from_secs(15);

    #[test]
    fn e1301_unit_a_file_of_unclosed_quotes_reads_in_linear_time() {
        // The largest file the finder reads. By rule 4 each opening quote
        // closes at the quote of the next line (an opener can find no
        // closing quote only when no quote of its kind follows, so at most
        // once for each kind in a file): one key, `A`.
        let n = FILE_READ_MAX_BYTES as usize;
        for line in ["A=\"\n", "A='\n"] {
            let (values, took) = timed(&line.repeat(n / line.len()));
            assert!(took < LINEAR, "{line:?}: {took:?}");
            assert_eq!(values, pairs(&[("A", "\nA=")]), "{line:?}");
        }
        let (both, took) = timed(&"A=\"\nB='\n".repeat(n / 8));
        assert!(took < LINEAR, "both kinds: {took:?}");
        assert_eq!(both, pairs(&[("A", "\nB='\nA="), ("B", "\nA=\"\nB=")]));
        // One quote of each kind that never closes, at the end of a big file.
        let (last, took) = timed(&format!("{}A=\"x\nB='y\n", "C=1\n".repeat(n / 4 - 4)));
        assert!(took < LINEAR, "unclosed at the end: {took:?}");
        assert_eq!(last, pairs(&[("C", "1")]));
    }

    #[test]
    fn e1301_unit_a_value_full_of_dollar_braces_expands_in_linear_time() {
        // Each `${` holds no name: the value stays as it is.
        let n = FILE_READ_MAX_BYTES as usize;
        let braces = |count: usize| "${".repeat(count);
        for (what, file, value) in [
            ("no }", format!("A={}\n", braces((n - 3) / 2)), braces((n - 3) / 2)),
            (
                "a } at the end",
                format!("A={}}}\n", braces((n - 4) / 2)),
                format!("{}}}", braces((n - 4) / 2)),
            ),
            ("in quotes", format!("A=\"{}\"\n", braces((n - 5) / 2)), braces((n - 5) / 2)),
        ] {
            let (values, took) = timed(&file);
            assert!(took < LINEAR, "{what}: {took:?}");
            assert_eq!(values.len(), 1, "{what}");
            assert!(values[0].1 == value, "{what}: the value changed");
        }
    }

    #[test]
    fn e1301_unit_what_a_name_in_braces_is() {
        let text = "A=1\nB=${A}|${A }|${ A}|${}|${1A}|${_A}|${A.b-c}|${A|${${A}}|$${A}|${A}}\n";
        assert_eq!(read(text)[1].1, "1|${A }|${ A}|${}|${1A}|||${A|${1}|$1|1}");
    }

    #[test]
    fn e1301_unit_an_expansion_that_doubles_stops_at_the_cap() {
        let mut file = format!("A={}\n", "x".repeat(1000));
        let mut previous = 'A';
        for name in 'B'..='Z' {
            file.push_str(&format!("{name}=${{{previous}}}${{{previous}}}\n"));
            previous = name;
        }
        file.push_str("LAST=kept\n");
        let values = parse(file.as_bytes(), None);
        let total: usize = values.iter().map(|(_, value)| value.len()).sum();
        assert!(total <= FILE_READ_MAX_BYTES as usize, "{total} bytes");
        // I holds 256,000 bytes and the file 511,000 in all; J would pass the
        // cap and is left out, so K to Z expand an unknown name to nothing.
        assert!(values.iter().any(|(key, value)| key == "I" && value.len() == 256_000));
        assert!(!values.iter().any(|(key, _)| key == "J"));
        assert!(values.iter().any(|(key, value)| key == "Z" && value.is_empty()));
        assert!(values.iter().any(|(key, value)| key == "LAST" && value == "kept"));
    }

    #[test]
    fn e1301_unit_blank_lines_comments_export_and_keys() {
        let text = "\n   \n# a comment\n   # an indented one\nexport A=1\nexport\tB=2\nexport=3\nexportC=4\n  D = 5  \n\
                    a.b-c_d=6\n1BAD=7\nNO_EQUALS\nE : 8\n-F=9\n_G=10\nH=\n";
        assert_eq!(
            read(text),
            pairs(&[
                ("A", "1"),
                ("B", "2"),
                ("export", "3"),
                ("exportC", "4"),
                ("D", "5"),
                ("a.b-c_d", "6"),
                ("_G", "10"),
                ("H", ""),
            ])
        );
    }

    #[test]
    fn e1301_unit_single_quotes_keep_the_text_as_it_is_over_several_lines() {
        let text = "KEY='-----BEGIN KEY-----\nline \\n two ${A} \"x\"\n-----END KEY-----' # after\nNEXT=1\n";
        assert_eq!(
            read(text),
            pairs(&[
                ("KEY", "-----BEGIN KEY-----\nline \\n two ${A} \"x\"\n-----END KEY-----"),
                ("NEXT", "1"),
            ])
        );
    }

    #[test]
    fn e1301_unit_double_quotes_escapes_and_several_lines() {
        let text = "A=one\nB=\"x\\ny\\tz\\r \\\"q\\\" back\\\\slash \\d ${A}\"\nC=\"first\nsecond ${A}\" trailing\nD=2\n";
        assert_eq!(
            read(text),
            pairs(&[
                ("A", "one"),
                ("B", "x\ny\tz\r \"q\" back\\slash \\d one"),
                ("C", "first\nsecond one"),
                ("D", "2"),
            ])
        );
    }

    #[test]
    fn e1301_unit_an_unquoted_value_ends_at_a_space_and_a_hash() {
        let text = "A=value # a comment\nB=http://x/#frag\nC=  spaced out  \nD=#not a comment\nE=\"a #b\"\nF='c # d'\n";
        assert_eq!(
            read(text),
            pairs(&[
                ("A", "value"),
                ("B", "http://x/#frag"),
                ("C", "spaced out"),
                ("D", "#not a comment"),
                ("E", "a #b"),
                ("F", "c # d"),
            ])
        );
    }

    #[test]
    fn e1301_unit_a_quote_that_never_closes_skips_its_line_only() {
        assert_eq!(read("A=\"open\nB=2\n"), pairs(&[("B", "2")]));
        assert_eq!(read("A='open\nB=2\n"), pairs(&[("B", "2")]));
        assert_eq!(read("A=\"ends in a backslash\\"), pairs(&[]));
        // A quote on a later line closes the value, which holds the lines
        // between.
        assert_eq!(read("A=\"x\nB=\"y\"\nC=3\n"), pairs(&[("A", "x\nB="), ("C", "3")]));
    }

    #[test]
    fn e1301_unit_names_expand_from_this_file_then_from_dot_env_beside() {
        let beside = b"HOST=beside.example\nUSER=app\nLATE=from-beside\n";
        let text = "HOST=db.example\nURL=postgres://${USER}@${HOST}/${MISSING}\nRAW=$HOST and $(whoami) and ${ and ${bad name}\n\
                    EARLY=${LATE}\nLATE=from-file\n";
        assert_eq!(
            parse(text.as_bytes(), Some(beside)),
            pairs(&[
                ("HOST", "db.example"),
                ("URL", "postgres://app@db.example/"),
                ("RAW", "$HOST and $(whoami) and ${ and ${bad name}"),
                ("EARLY", "from-beside"),
                ("LATE", "from-file"),
            ])
        );
        // Without the file beside: empty.
        assert_eq!(read("A=${NOPE}x")[0].1, "x");
        // The file beside expands its own names.
        assert_eq!(parse(b"B=${A}", Some(b"X=1\nA=${X}2")), pairs(&[("B", "12")]));
    }

    #[test]
    fn e1301_unit_a_later_key_wins_in_the_place_of_the_first() {
        assert_eq!(read("A=1\nB=2\nA=3\n"), pairs(&[("A", "3"), ("B", "2")]));
        // The value of a name is the one given before it.
        assert_eq!(read("A=1\nB=${A}\nA=2\n"), pairs(&[("A", "2"), ("B", "1")]));
    }

    #[test]
    fn e1301_unit_crlf_line_ends() {
        let text = "A=1\r\nB=\"two\r\nlines\"\r\n# c\r\nC='x'\r\nD=lone\rcr\n";
        assert_eq!(read(text), pairs(&[("A", "1"), ("B", "two\nlines"), ("C", "x"), ("D", "lone\rcr")]));
        // Bytes that are not UTF-8.
        assert_eq!(parse(b"A=\xff1\n", None), pairs(&[("A", "\u{fffd}1")]));
    }
}
