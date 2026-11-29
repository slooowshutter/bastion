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

/// The separator between the percent and the reset time: a space, the middle
/// dot U+00B7, a space, `resets`, a space.
const RESETS_SEP: &str = " \u{b7} resets ";

const MS_PER_SECOND: i64 = 1_000;
const SECONDS_PER_DAY: i64 = 86_400;
const MS_PER_DAY: i64 = SECONDS_PER_DAY * MS_PER_SECOND;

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
    let mut windows = Vec::new();
    for raw in text.lines() {
        if let Some(window) = parse_window_line(raw.trim(), now_ms, zone_file) {
            windows.push(window);
        }
    }
    windows
}

/// A line after `str::trim`, or `None` when it is not a window line.
fn parse_window_line(line: &str, now_ms: u64, zone_file: &dyn Fn(&str) -> Option<Vec<u8>>) -> Option<ProbeWindow> {
    let colon = line.find(':')?;
    let name = &line[..colon];
    if name.is_empty() {
        return None;
    }
    // After the `:` comes one space, then the percent.
    let rest = line[colon + 1..].strip_prefix(' ')?;
    let (used_percent, rest) = parse_percent(rest)?;
    let rest = rest.strip_prefix("% used")?;

    let resets_at_ms = if rest.is_empty() {
        None
    } else {
        // Another text after `% used` is not a window line at all.
        let when = rest.strip_prefix(RESETS_SEP)?;
        parse_when(when, now_ms, zone_file)
    };

    let status = if used_percent < 100.0 { "allowed" } else { "limited" };
    Some(ProbeWindow {
        name: name.to_string(),
        used_percent,
        resets_at_ms,
        status,
    })
}

/// One or more digits, then optionally `.` and one or more digits. Gives the
/// number and the text that follows it.
fn parse_percent(text: &str) -> Option<(f64, &str)> {
    let int_end = text.find(|c: char| !c.is_ascii_digit()).unwrap_or(text.len());
    if int_end == 0 {
        return None;
    }
    let int_part = &text[..int_end];
    let after = &text[int_end..];
    if let Some(frac) = after.strip_prefix('.') {
        let frac_end = frac.find(|c: char| !c.is_ascii_digit()).unwrap_or(frac.len());
        if frac_end == 0 {
            return None;
        }
        let value: f64 = format!("{int_part}.{}", &frac[..frac_end]).parse().ok()?;
        return Some((value, &frac[frac_end..]));
    }
    let value: f64 = int_part.parse().ok()?;
    Some((value, after))
}

/// The date parts of a `<when>`, with the clock in 24 hours.
enum WhenParts {
    /// `<hour>[:<minute>](am|pm)`: today (or tomorrow) in the zone.
    Time { hour: u8, minute: u8 },
    /// `<Mon> <day> at ...`: the closest year that holds the day.
    MonthDay { month: u8, day: u8, hour: u8, minute: u8 },
    /// `<Mon> <day>, <year> at ...`.
    FullDate {
        year: i64,
        month: u8,
        day: u8,
        hour: u8,
        minute: u8,
    },
}

/// The time in milliseconds since 1970 UTC of `<when>` in its zone, or
/// `None` when it does not fit, its zone is bad, or its file cannot be read.
fn parse_when(when: &str, now_ms: u64, zone_file: &dyn Fn(&str) -> Option<Vec<u8>>) -> Option<u64> {
    let open = when.rfind(" (")?;
    if !when.ends_with(')') || open + 2 > when.len() - 1 {
        return None;
    }
    let zone = &when[open + 2..when.len() - 1];
    if !valid_zone(zone) {
        return None;
    }
    let parts = parse_when_head(&when[..open])?;

    // `zone_file` is called once for the window, and only for a good head.
    let file = zone_file(zone)?;
    let now = now_ms as i64;

    match parts {
        WhenParts::Time { hour, minute } => {
            let offset = utc_offset_seconds(&file, now)?;
            let local_days = (now + offset as i64 * MS_PER_SECOND).div_euclid(MS_PER_DAY);
            let (year, month, day) = civil_from_days(local_days);
            let mut candidate = local_to_utc(&file, year, month, day, hour, minute)?;
            if candidate < now {
                let (year, month, day) = civil_from_days(local_days + 1);
                candidate = local_to_utc(&file, year, month, day, hour, minute)?;
            }
            to_reset(candidate)
        }
        WhenParts::MonthDay { month, day, hour, minute } => {
            let offset = utc_offset_seconds(&file, now)?;
            let local_days = (now + offset as i64 * MS_PER_SECOND).div_euclid(MS_PER_DAY);
            let (year, _, _) = civil_from_days(local_days);
            let mut best: Option<i64> = None;
            for candidate_year in [year - 1, year, year + 1] {
                if !month_has_day(candidate_year, month, day) {
                    continue;
                }
                let Some(candidate) = local_to_utc(&file, candidate_year, month, day, hour, minute) else {
                    continue;
                };
                best = Some(match best {
                    None => candidate,
                    Some(current) => {
                        let current_gap = (current - now).abs();
                        let candidate_gap = (candidate - now).abs();
                        // Closest; with two at the same distance, the later one.
                        if candidate_gap < current_gap || (candidate_gap == current_gap && candidate > current) {
                            candidate
                        } else {
                            current
                        }
                    }
                });
            }
            to_reset(best?)
        }
        WhenParts::FullDate {
            year,
            month,
            day,
            hour,
            minute,
        } => {
            if !month_has_day(year, month, day) {
                return None;
            }
            let candidate = local_to_utc(&file, year, month, day, hour, minute)?;
            to_reset(candidate)
        }
    }
}

/// A time before 1970 gives no reset time.
fn to_reset(candidate: i64) -> Option<u64> {
    if candidate < 0 { None } else { Some(candidate as u64) }
}

/// The date and time of the zone as if it were UTC, then moved to UTC by the
/// offset around that local time (two steps, so a skipped hour still works).
fn local_to_utc(file: &[u8], year: i64, month: u8, day: u8, hour: u8, minute: u8) -> Option<i64> {
    let days = days_from_civil(year, month as i64, day as i64);
    let local_ms = days * MS_PER_DAY + (hour as i64 * 3_600 + minute as i64 * 60) * MS_PER_SECOND;
    let first = utc_offset_seconds(file, local_ms)?;
    let second = utc_offset_seconds(file, local_ms - first as i64 * MS_PER_SECOND)?;
    Some(local_ms - second as i64 * MS_PER_SECOND)
}

/// The head of a `<when>`, without the zone.
fn parse_when_head(head: &str) -> Option<WhenParts> {
    let (date, time) = match head.split_once(" at ") {
        Some((date, time)) => (Some(date), time),
        None => (None, head),
    };
    let (hour, minute) = parse_clock(time)?;
    let Some(date) = date else {
        return Some(WhenParts::Time { hour, minute });
    };
    if let Some((month_day, year)) = date.split_once(", ") {
        let year = parse_year(year)?;
        let (month, day) = parse_month_day(month_day)?;
        Some(WhenParts::FullDate {
            year,
            month,
            day,
            hour,
            minute,
        })
    } else {
        let (month, day) = parse_month_day(date)?;
        Some(WhenParts::MonthDay { month, day, hour, minute })
    }
}

/// `<hour>[:<minute>](am|pm)` to a clock in 24 hours.
fn parse_clock(text: &str) -> Option<(u8, u8)> {
    let (bare, pm) = if let Some(bare) = text.strip_suffix("am") {
        (bare, false)
    } else {
        let bare = text.strip_suffix("pm")?;
        (bare, true)
    };

    let (hour_text, minute_text) = match bare.split_once(':') {
        Some((hour, minute)) => (hour, Some(minute)),
        None => (bare, None),
    };
    if hour_text.is_empty() || hour_text.len() > 2 || !hour_text.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let hour: u32 = hour_text.parse().ok()?;
    if !(1..=12).contains(&hour) {
        return None;
    }

    let minute = match minute_text {
        None => 0,
        Some(minute) => {
            if minute.len() != 2 || !minute.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            let minute: u32 = minute.parse().ok()?;
            if minute > 59 {
                return None;
            }
            minute
        }
    };

    let hour = match (pm, hour) {
        (false, 12) => 0,
        (false, hour) => hour,
        (true, 12) => 12,
        (true, hour) => hour + 12,
    };
    Some((hour as u8, minute as u8))
}

/// `<Mon> <day>` to a month and a day of 1 to 31.
fn parse_month_day(text: &str) -> Option<(u8, u8)> {
    let (month, day) = text.split_once(' ')?;
    let month = month_number(month)?;
    if day.is_empty() || day.len() > 2 || !day.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let day: u32 = day.parse().ok()?;
    if !(1..=31).contains(&day) {
        return None;
    }
    Some((month, day as u8))
}

fn parse_year(text: &str) -> Option<i64> {
    if text.len() != 4 || !text.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    text.parse().ok()
}

fn month_number(name: &str) -> Option<u8> {
    Some(match name {
        "Jan" => 1,
        "Feb" => 2,
        "Mar" => 3,
        "Apr" => 4,
        "May" => 5,
        "Jun" => 6,
        "Jul" => 7,
        "Aug" => 8,
        "Sep" => 9,
        "Oct" => 10,
        "Nov" => 11,
        "Dec" => 12,
        _ => return None,
    })
}

/// An IANA zone name: not empty, only letters, digits, `_`, `+`, `-` and `/`,
/// no `..`, and no leading `/`.
fn valid_zone(zone: &str) -> bool {
    if zone.is_empty() || zone.starts_with('/') || zone.contains("..") {
        return false;
    }
    zone.bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'+' | b'-' | b'/'))
}

fn is_leap_year(year: i64) -> bool {
    year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
}

fn days_in_month(year: i64, month: u8) -> u8 {
    match month {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 => {
            if is_leap_year(year) {
                29
            } else {
                28
            }
        }
        _ => 0,
    }
}

fn month_has_day(year: i64, month: u8, day: u8) -> bool {
    !(1..=12).contains(&month) || day >= 1 && day <= days_in_month(year, month)
}

/// Days since 1970-01-01 of a civil date (Howard Hinnant's algorithm).
fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let year = if month <= 2 { year - 1 } else { year };
    let era = if year >= 0 { year } else { year - 399 } / 400;
    let year_of_era = year - era * 400;
    let day_of_year = (153 * (if month > 2 { month - 3 } else { month + 9 }) + 2) / 5 + day - 1;
    let day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year;
    era * 146_097 + day_of_era - 719_468
}

/// The civil date of days since 1970-01-01. Also the local time of
/// `bastion chat raw` (CONTRACTS-12.md section 6).
pub fn civil_from_days(days: i64) -> (i64, u8, u8) {
    let days = days + 719_468;
    let era = if days >= 0 { days } else { days - 146_096 } / 146_097;
    let day_of_era = days - era * 146_097;
    let year_of_era = (day_of_era - day_of_era / 1_460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let year = year_of_era + era * 400;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let month_prime = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * month_prime + 2) / 5 + 1;
    let month = if month_prime < 10 { month_prime + 3 } else { month_prime - 9 };
    let year = if month <= 2 { year + 1 } else { year };
    (year, month as u8, day as u8)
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
    let part = read_part(tzif)?;

    let at_second = utc_ms.div_euclid(1_000);
    let mut type_index: usize = 0;
    if part.timecnt > 0 {
        let mut chosen: Option<usize> = None;
        for index in 0..part.timecnt {
            let at = part.transitions_at + index * part.time_size;
            let transition = if part.time_size == 4 {
                be_i32(&tzif[at..at + 4]) as i64
            } else {
                be_i64(&tzif[at..at + 8])
            };
            if transition <= at_second {
                chosen = Some(index);
            } else {
                break;
            }
        }
        if let Some(index) = chosen {
            type_index = tzif[part.typeidx_at + index] as usize;
        }
    }

    if type_index >= part.typecnt {
        return None;
    }
    let at = part.types_at + type_index * 6;
    Some(be_i32(&tzif[at..at + 4]))
}

/// The part of a TZif file that holds the offset, as positions into the
/// bytes. No data is copied from a count.
struct TzifPart {
    timecnt: usize,
    transitions_at: usize,
    /// 4 for the first part, 8 for the second part.
    time_size: usize,
    typeidx_at: usize,
    typecnt: usize,
    types_at: usize,
}

/// The part of the file that is read: the first for version 1, the second
/// for every other version.
fn read_part(tzif: &[u8]) -> Option<TzifPart> {
    if tzif.len() < 44 || &tzif[..4] != b"TZif" {
        return None;
    }
    let version = tzif[4];
    if !matches!(version, 0 | b'2' | b'3' | b'4') {
        return None;
    }

    let (first, first_end) = parse_part(tzif, 0, 4, 8)?;
    if version == 0 {
        return if first.typecnt == 0 { None } else { Some(first) };
    }

    let (second, _) = parse_part(tzif, first_end, 8, 12)?;
    if second.typecnt == 0 {
        return None;
    }
    Some(second)
}

/// Reads one part at `at` with its counts, checking that the bytes hold it.
/// Gives the part and the position just after it.
fn parse_part(tzif: &[u8], at: usize, time_size: usize, leap_size: usize) -> Option<(TzifPart, usize)> {
    let head_end = at.checked_add(44)?;
    if tzif.len() < head_end {
        return None;
    }
    let head = &tzif[at..head_end];
    if &head[..4] != b"TZif" {
        return None;
    }

    let isutcnt = be_u32(&head[20..24]) as u64;
    let isstdcnt = be_u32(&head[24..28]) as u64;
    let leapcnt = be_u32(&head[28..32]) as u64;
    let timecnt = be_u32(&head[32..36]) as u64;
    let typecnt = be_u32(&head[36..40]) as u64;
    let charcnt = be_u32(&head[40..44]) as u64;

    let mut end = head_end as u64;
    let transitions_at = end;
    end = end.checked_add(timecnt.checked_mul(time_size as u64)?)?;
    let typeidx_at = end;
    end = end.checked_add(timecnt)?;
    let types_at = end;
    end = end.checked_add(typecnt.checked_mul(6)?)?;
    end = end.checked_add(charcnt)?;
    end = end.checked_add(leapcnt.checked_mul(leap_size as u64)?)?;
    end = end.checked_add(isstdcnt)?;
    end = end.checked_add(isutcnt)?;
    if end > tzif.len() as u64 {
        return None;
    }

    Some((
        TzifPart {
            timecnt: timecnt as usize,
            transitions_at: transitions_at as usize,
            time_size,
            typeidx_at: typeidx_at as usize,
            typecnt: typecnt as usize,
            types_at: types_at as usize,
        },
        end as usize,
    ))
}

fn be_u32(bytes: &[u8]) -> u32 {
    u32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]])
}

fn be_i32(bytes: &[u8]) -> i32 {
    i32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]])
}

fn be_i64(bytes: &[u8]) -> i64 {
    i64::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7]])
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    /// 12 Nov 2026, 10:00 UTC: 11:00 in `Europe/Paris`.
    const NOW: u64 = 1_794_477_600_000;
    const MINUTE: u64 = 60_000;
    const HOUR: u64 = 60 * MINUTE;

    fn zone(name: &str) -> Option<Vec<u8>> {
        std::fs::read(format!("/usr/share/zoneinfo/{name}")).ok()
    }

    fn windows(text: &str, now_ms: u64) -> Vec<ProbeWindow> {
        parse_usage(text, now_ms, &zone)
    }

    fn reset_at(when: &str, now_ms: u64) -> Option<u64> {
        let text = format!("Current week (all models): 14% used \u{b7} resets {when}");
        let windows = windows(&text, now_ms);
        assert_eq!(windows.len(), 1, "{when:?} is still a window");
        windows[0].resets_at_ms
    }

    fn reset(when: &str) -> Option<u64> {
        reset_at(when, NOW)
    }

    #[test]
    fn e41_a_skipped_hour_of_summer_time_still_gives_a_time() {
        // 29 Mar 2026: Paris jumps from 02:00 to 03:00 local, so 2:30am
        // does not exist as a clock time. It still gives a time, no panic.
        assert!(reset("Mar 29 at 2:30am (Europe/Paris)").is_some());
    }

    #[test]
    fn e41_a_time_that_passed_is_tomorrow() {
        // 12:00 UTC is 13:00 in Paris. 12:39pm has passed, so it is the
        // next day: 13 Nov 2026 12:39 local is 11:39 UTC.
        assert_eq!(reset_at("12:39pm (Europe/Paris)", NOW + 2 * HOUR), Some(1_794_569_940_000));
    }

    #[test]
    fn e41_a_winter_day_read_in_january_is_the_last_year() {
        // 2 Jan 2027 12:00 UTC. 31 Dec 2026 23:00 is closer than 31 Dec 2027.
        let now = 1_798_848_000_000;
        assert_eq!(reset_at("Dec 31 at 11pm (UTC)", now), Some(1_798_758_000_000));
    }

    #[test]
    fn e41_a_bad_zone_name_reads_no_file() {
        let calls = Cell::new(0);
        let read = |_: &str| {
            calls.set(calls.get() + 1);
            zone("Europe/Paris")
        };
        let windows = parse_usage("W: 1% used \u{b7} resets Nov 15 at 11pm (../../etc/passwd)", NOW, &read);
        assert_eq!(windows[0].resets_at_ms, None);
        assert_eq!(calls.get(), 0);
    }

    #[test]
    fn e41_a_fractional_percent_is_kept() {
        let windows = windows("E: 7.5% used", NOW);
        assert_eq!(windows.len(), 1);
        assert_eq!(windows[0].used_percent, 7.5);
    }

    #[test]
    fn e41_a_version_one_zone_file_works() {
        // A version 1 TZif: the first part only, one type at UTC+1, no
        // transitions.
        let mut file = Vec::new();
        file.extend_from_slice(b"TZif");
        file.push(0); // version 1
        file.extend_from_slice(&[0; 15]);
        file.extend_from_slice(&0u32.to_be_bytes()); // isutcnt
        file.extend_from_slice(&0u32.to_be_bytes()); // isstdcnt
        file.extend_from_slice(&0u32.to_be_bytes()); // leapcnt
        file.extend_from_slice(&0u32.to_be_bytes()); // timecnt
        file.extend_from_slice(&1u32.to_be_bytes()); // typecnt
        file.extend_from_slice(&0u32.to_be_bytes()); // charcnt
        file.extend_from_slice(&3_600i32.to_be_bytes()); // offset
        file.extend_from_slice(&[0; 2]); // two bytes not read
        assert_eq!(file.len(), 50);
        assert_eq!(utc_offset_seconds(&file, 0), Some(3_600));
        assert_eq!(utc_offset_seconds(&file, -1), Some(3_600));
    }
}
