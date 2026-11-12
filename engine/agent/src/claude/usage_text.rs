//! Card E41. The text of `/usage`: the limit windows that `claude` prints
//! for an account, with the reset time in milliseconds (CONTRACTS-3.md
//! section 17.2).
//!
//! The limit probe (the lead) runs `claude` with `/usage`, takes the text of
//! its `result` frame, and calls `parse_usage`. The text names a reset time
//! as a local time of a zone, for example `Nov 15 at 10:59pm (Europe/Paris)`.
//! The offset of that zone comes from its zone file, in the TZif format
//! (RFC 9636). No crate for time or zones: this file reads the format.
//!
//! Pure: no clock (`now_ms` is an argument), no file (`zone_file` is an
//! argument), no log. Nothing here panics, for any text and any bytes.
//!
//! The calendar is the Gregorian one, with no leap second: a day has 86,400
//! seconds. The private helpers that turn a date into days since
//! 1970-01-01 and back are part of this card.

// The stubs do not use their arguments. Card E41 removes this line.
#![allow(unused_variables)]

use pitwall_core::not_built;

/// One limit window of the text of `/usage`.
#[derive(Debug, Clone, PartialEq)]
pub struct ProbeWindow {
    /// As printed, for example "Current week (all models)".
    pub name: String,
    pub used_percent: f64,
    /// When the window starts again, in milliseconds since 1970 UTC. `None`
    /// when the line names no time, or one that cannot be read.
    pub resets_at_ms: Option<u64>,
    /// "allowed" below 100, "limited" at 100 or more.
    pub status: &'static str,
}

/// Reads the windows out of the text of `/usage` (section 17.2). One
/// `ProbeWindow` for each line that is a window, in the order of the text.
/// A text with no such line gives an empty list. `now_ms` is the time of
/// the probe, in milliseconds since 1970 UTC. `zone_file` gives the bytes
/// of `/usr/share/zoneinfo/<zone>`, or `None` when there is no such file.
///
/// **A window line.** Each line of `text` (`str::lines`) is read after
/// `str::trim`. It is a window when it is exactly
///
/// ```text
/// <name>: <percent>% used
/// <name>: <percent>% used · resets <when>
/// ```
///
/// - `<name>` is the text before the first `:` of the line. It is not
///   empty. It is kept as printed.
/// - After that `:` comes one space, then `<percent>`: one or more ASCII
///   digits, then optionally a `.` and one or more ASCII digits. No sign.
///   It becomes `used_percent` (`7.5` is 7.5).
/// - Then `% used`, exactly.
/// - Then the end of the line, or ` · resets ` (a space, the middle dot
///   U+00B7, a space, `resets`, a space) and `<when>`: the rest of the
///   line.
///
/// Every other line is ignored: a line with no `:`, a line with another
/// text after the `:` (`Top subagents: general-purpose 26%, fork 1%`), and
/// a line with another text after `% used` (`Week: 14% used up`).
///
/// **The status** is `allowed` for a percent below 100, and `limited` for
/// 100 or more.
///
/// **`<when>`** has exactly one of these three forms. One space where a
/// space is shown, and nothing before or after:
///
/// ```text
/// <hour>[:<minute>](am|pm) (<zone>)
/// <Mon> <day> at <hour>[:<minute>](am|pm) (<zone>)
/// <Mon> <day>, <year> at <hour>[:<minute>](am|pm) (<zone>)
/// ```
///
/// - `<Mon>` is one of `Jan` `Feb` `Mar` `Apr` `May` `Jun` `Jul` `Aug`
///   `Sep` `Oct` `Nov` `Dec`, in exactly this case.
/// - `<day>` is 1 or 2 digits, and a day that the month has in that year.
/// - `<year>` is 4 digits.
/// - `<hour>` is 1 or 2 digits, 1 to 12. `<minute>` is exactly 2 digits, 00
///   to 59, and 0 when it is not there. `am` and `pm` are in lower case and
///   follow with no space. `12am` is hour 0 of the day, `12pm` is hour 12,
///   `1pm` is hour 13.
/// - `<zone>` is an IANA name between `(` and `)`. It is not empty, every
///   character is an ASCII letter, an ASCII digit, `_`, `+`, `-` or `/`,
///   and it does not hold `..`. A name that breaks this gives no time, and
///   `zone_file` is **not called** for it.
///
/// A `<when>` that does not fit, a zone that `zone_file` does not give, a
/// zone file that `utc_offset_seconds` cannot read, and a time before 1970:
/// `resets_at_ms` is `None`. The window is still in the list, with its
/// name, percent and status.
///
/// **From a local time to UTC.** `zone_file(<zone>)` is called once for a
/// window. For a date and a time of the zone:
///
/// 1. `local_ms` is that date and time counted as if it were UTC, in
///    milliseconds since 1970.
/// 2. `first` = `utc_offset_seconds(file, local_ms)`.
/// 3. `second` = `utc_offset_seconds(file, local_ms - first * 1000)`.
/// 4. The time is `local_ms - second * 1000`.
///
/// So a local time that a change to summer time skips still gives a time.
///
/// **Which date.**
/// - With a year: that date.
/// - With no date: "today" is the date in the zone at `now_ms`: the date of
///   `now_ms + utc_offset_seconds(file, now_ms) * 1000` counted as UTC. The
///   time is that of today. When it is below `now_ms` (it has passed), the
///   time is that of the next calendar day, by the four steps again. A time
///   that equals `now_ms` is today.
/// - With a month and a day and no year: the year of "today" (as above),
///   the year before and the year after are tried. A year in which the
///   month does not have that day (`Feb 29`) is left out. The time is the
///   one of the three that is closest to `now_ms`, before or after it. With
///   two at the same distance, the later one. With none left, no time.
pub fn parse_usage(text: &str, now_ms: u64, zone_file: &dyn Fn(&str) -> Option<Vec<u8>>) -> Vec<ProbeWindow> {
    not_built("E41")
}

/// The offset from UTC, in seconds, of the zone of a TZif file at the UTC
/// instant `utc_ms` (milliseconds since 1970, can be negative). East of
/// Greenwich is positive: 3600 for `Europe/Paris` in winter. `None` for a
/// file that is not TZif.
///
/// **The format** (RFC 9636). Every number is big-endian.
///
/// 1. A head of 44 bytes: the four bytes `TZif`, one version byte (0 for
///    version 1, else the character `2`, `3` or `4`), 15 bytes that are not
///    read, then six counts of 4 bytes each, unsigned, in this order:
///    `isutcnt`, `isstdcnt`, `leapcnt`, `timecnt`, `typecnt`, `charcnt`.
/// 2. Then the data of the first part, with times of 4 bytes:
///    - `timecnt` transition times, 4 bytes each, signed, in seconds since
///      1970 UTC, in rising order,
///    - `timecnt` type numbers, 1 byte each: the type that holds from that
///      transition on,
///    - `typecnt` types, 6 bytes each: the offset in seconds (4 bytes,
///      signed), then 2 bytes that are not read,
///    - `charcnt` bytes, then `leapcnt` × 8 bytes, then `isstdcnt` bytes,
///      then `isutcnt` bytes. None of them is read.
/// 3. When the version byte is not 0, a second part follows at once: a
///    head of the same 44 bytes with its own counts, then the same data
///    with transition times of 8 bytes (signed) and `leapcnt` × 12 bytes.
///    A text line follows it (the footer). It is not read.
///
/// **Which part.** A file of version 1 (version byte 0) is read from its
/// first part. Every other file is read from its second part.
///
/// **The offset.** With `t` = `utc_ms` in whole seconds, rounded down
/// (`div_euclid(1000)`): the type of the last transition whose time is at
/// most `t` gives the offset. With no such transition (`t` is before the
/// first one, or the part has no transition), the type number 0 gives it.
/// After the last transition, its type holds for ever: the footer is not
/// used. (The files of macOS and of Debian hold every transition up to
/// 2037.)
///
/// **`None`**: the bytes do not start with `TZif`; the file is shorter
/// than its counts say, at any place (also a second part that is missing
/// when the version byte is not 0, or a second head that does not start
/// with `TZif`); the part that is read has no type (`typecnt` 0); the type
/// number that gives the offset is not below `typecnt`. A count that is
/// huge is a short file: no sum overflows, and nothing is allocated from a
/// count.
pub fn utc_offset_seconds(tzif: &[u8], utc_ms: i64) -> Option<i32> {
    not_built("E41")
}
