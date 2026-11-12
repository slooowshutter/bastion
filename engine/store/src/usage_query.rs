//! Card E47. The two reads of the usage dashboard: `usage_query` and
//! `limit_history` (CONTRACTS-6.md section 10), over the three usage tables
//! of `usage.rs` (CONTRACTS-3.md section 9).
//!
//! **Read only.** Nothing here writes a row. The tables hold no content of
//! a chat, and so does every answer.
//!
//! **Who calls.** The engine (`engine.rs`, the lead) calls the two methods
//! with the message of the client and sends the answer. A value of the
//! client that the contract does not allow is `StoreError::Invalid`, which
//! the engine answers as `INVALID_ARGUMENT`.
//!
//! **How.** Read the rows of the range with one `SELECT` (the index on
//! `ts_ms` finds them), then group and sum them in Rust. No SQL is built
//! from a value of the client: a value is always a parameter (`?1`).
//!
//! `local_time` is the lead's and is written. `standard_window` and the two
//! methods are stubs of card E47.

// The stubs do not use their arguments. Card E47 removes this line.
#![allow(unused_variables)]

use pitwall_core::not_built;
use pitwall_protocol::pb;

use crate::{Result, Store};

/// The value of the key `WORKSPACE` for a tool call whose chat has no row
/// any more (10.1).
pub const UNKNOWN_WORKSPACE: &str = "unknown";

/// A moment in the time zone of a client.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LocalTime {
    pub year: i64,
    /// 1 to 12.
    pub month: u32,
    /// 1 to 31.
    pub day: u32,
    /// 0 to 23.
    pub hour: u32,
    /// 1 (Monday) to 7 (Sunday).
    pub weekday: u32,
}

/// The date, the hour and the weekday of `ts_ms` (milliseconds since 1970
/// in UTC) for a clock that is `utc_offset_minutes` ahead of UTC (10.1:
/// one offset for the whole query). Pure, and it never fails.
///
/// The keys of 10.1 are made from it: `DAY` is `YYYY-MM-DD`
/// (`{year:04}-{month:02}-{day:02}`), `DAY_HOUR` is `YYYY-MM-DD HH`, `HOUR`
/// is `HH` (`00` to `23`), `WEEKDAY` is the one digit `1` to `7`.
pub fn local_time(ts_ms: u64, utc_offset_minutes: i32) -> LocalTime {
    let local_ms = i64::try_from(ts_ms)
        .unwrap_or(i64::MAX)
        .saturating_add(i64::from(utc_offset_minutes) * 60_000);
    let days = local_ms.div_euclid(86_400_000);
    let hour = (local_ms.rem_euclid(86_400_000) / 3_600_000) as u32;
    // The civil date of a day number (days since 1970-01-01), by the
    // algorithm of Howard Hinnant: years start in March, in eras of 400 years.
    let shifted = days + 719_468;
    let era = shifted.div_euclid(146_097);
    let day_of_era = shifted.rem_euclid(146_097);
    let year_of_era = (day_of_era - day_of_era / 1_460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let month_from_march = (5 * day_of_year + 2) / 153;
    let day = (day_of_year - (153 * month_from_march + 2) / 5 + 1) as u32;
    let month = if month_from_march < 10 {
        month_from_march + 3
    } else {
        month_from_march - 9
    } as u32;
    let year = year_of_era + era * 400 + i64::from(month <= 2);
    LocalTime {
        year,
        month,
        day,
        hour,
        // 1 January 1970 was a Thursday.
        weekday: ((days + 3).rem_euclid(7) + 1) as u32,
    }
}

/// The standard window of a native window name (the table of 10.2). Pure.
/// The native names are compared exactly, with their case. The rules,
/// tried in this order:
///
/// 1. `five_hour` and `Current session` give `session`.
/// 2. `seven_day` and `Current week (all models)` give `weekly_all`.
/// 3. `seven_day_<x>` with an `<x>` that is not empty gives `weekly_<x>`,
///    and `Current week (<X>)` with an `<X>` that is not empty gives
///    `weekly_<X>`; in both the part after `weekly_` is in lower case
///    (`str::to_lowercase`). So `seven_day_opus` gives `weekly_opus`, and
///    `Current week (Fable)` gives `weekly_fable`.
/// 4. Any other name is given back as it is: `Current week`, `seven_day_`,
///    `opus_daily`, an empty name.
pub fn standard_window(native: &str) -> String {
    not_built("E47")
}

impl Store {
    /// `usage_query` (10.1): sums of the usage rows of a time range, in
    /// groups.
    ///
    /// # What is refused (`StoreError::Invalid`), before any read
    ///
    /// - A number in `query.group_by`, or the `key` of an entry of
    ///   `query.filter`, that is no value of `pb::UsageKey`, or that is
    ///   `USAGE_KEY_UNSPECIFIED`.
    /// - A query of the family tools (below) with one of the keys `AGENT`,
    ///   `ACCOUNT`, `MODEL`, `ORGANIZATION` or `TURN` in `group_by` or in a
    ///   filter.
    ///
    /// # The family of the query
    ///
    /// **Tools** when `group_by` holds `TOOL` or `SOURCE`, or a filter has
    /// one of them as its key. Else **turns**. A query of turns reads the
    /// table `usage_turn` only, a query of tools the table `tool_call`
    /// (and `chat`, for the workspace).
    ///
    /// # The rows
    ///
    /// The rows of the table with `query.from_ms <= ts_ms < query.to_ms`.
    /// A bound above `i64::MAX` is read as `i64::MAX`. `from_ms` at or
    /// above `to_ms` gives no row, and is no error.
    ///
    /// # The value of a key, for one row
    ///
    /// - `DAY`, `DAY_HOUR`, `HOUR`, `WEEKDAY`: from
    ///   `local_time(ts_ms of the row, query.utc_offset_minutes)`, in the
    ///   formats that `local_time` names: `2026-11-12`, `2026-11-12 09`,
    ///   `09`, `4`.
    /// - A row of `usage_turn`: `AGENT` is `agent`, `ACCOUNT` is `account`,
    ///   `MODEL` is `model`, `ORGANIZATION` is `organization_id`,
    ///   `WORKSPACE` is `workspace_id`, `CHAT` is `chat_id`, `TURN` is
    ///   `<chat_id>/<turn_id>`.
    /// - A row of `tool_call`: `TOOL` is `tool`, `SOURCE` is `source`,
    ///   `CHAT` is `chat_id`, `WORKSPACE` is the `workspace_id` of the row
    ///   of the table `chat` with that `chat_id`, and `UNKNOWN_WORKSPACE`
    ///   when the chat has no row.
    ///
    /// # Filters
    ///
    /// A row passes when, for **each** entry of `query.filter`, the value
    /// of the row for the key of the entry equals one of its `values`
    /// (and between the entries, or inside one). An entry with no value
    /// lets no row pass. No filter: every row passes.
    ///
    /// # Groups
    ///
    /// The rows that pass are put in groups by their values for the keys
    /// of `group_by`, in its order: those values are `keys` of the answer
    /// row. An empty `group_by` gives one group with no key, and no row at
    /// all when no row passes.
    ///
    /// # A row of the answer, family turns
    ///
    /// A **turn** is one `(chat_id, turn_id)`. The table has one row for
    /// each model of a turn, so one turn can have several rows in a group.
    ///
    /// - `turns`: how many distinct turns the group has.
    /// - `duration_ms`: for each distinct turn of the group, the highest
    ///   `duration_ms` of its rows in the group that is not NULL (0 when
    ///   all are NULL), counted one time; the sum of those.
    /// - `input_new`, `cache_read`, `cache_write`, `output`, `reasoning`:
    ///   each is set (`Some`), with `value` the sum of the column over the
    ///   rows where it is not NULL, and `reported` the count of those
    ///   rows. All NULL: `value` 0 and `reported` 0.
    /// - `cost_reported_usd`: the sum of the column over the rows where it
    ///   is not NULL, added in the order `ts_ms`, `chat_id`, `turn_id`,
    ///   `model`.
    /// - `shared_turns`: how many distinct turns of the group are
    ///   **shared**. The time of a turn is from `end - duration` to `end`,
    ///   both included: `end` is the highest `ts_ms` of its rows in the
    ///   group, and `duration` the highest `duration_ms` of its rows in
    ///   the group that is not NULL (0 when all are NULL). A start below 0
    ///   is 0. A turn is shared when the table `usage_turn` holds a row of
    ///   **another** `chat_id` (a second turn of the same chat does not
    ///   count), with the `account` and the `agent` of one of its rows in
    ///   the group, whose time (`ts_ms - duration_ms` to `ts_ms`, NULL as
    ///   0) has a moment in common with it:
    ///   `other.start <= turn.end` and `turn.start <= other.end`. The
    ///   other row is looked for in the whole table: the range and the
    ///   filters of the query do not apply to it.
    /// - `ts_ms`, `chat_id`, `turn_id`: only when `group_by` holds `TURN`:
    ///   the highest `ts_ms` of the rows of the group (the end of the
    ///   turn), and the chat and the turn. Else 0 and empty.
    /// - `calls`, `failures`, `output_bytes`: 0.
    ///
    /// # A row of the answer, family tools
    ///
    /// - `calls`: the count of the rows of the group. `failures`: those
    ///   whose `status` is `failed`. `duration_ms`: the sum of the column
    ///   over the rows where it is not NULL. `output_bytes`: the sum of
    ///   the column.
    /// - `turns` and `shared_turns` are 0, the five sums of tokens are not
    ///   set (`None`), `cost_reported_usd` is 0, `ts_ms` is 0, `chat_id`
    ///   and `turn_id` are empty.
    ///
    /// # The order and the cut
    ///
    /// The rows of the answer are sorted by `keys`, compared one key after
    /// the other as bytes (the order of `Vec<String>`). `rows` holds the
    /// first ones: at most `USAGE_ROWS_MAX`, and as long as the sum of
    /// `prost::Message::encoded_len` of the rows stays at or below
    /// `USAGE_REPORT_BYTES`. The first row is always taken. `cut` is true
    /// when a row was left out.
    ///
    /// A sum that does not fit a `u64` stays at `u64::MAX`
    /// (`saturating_add`).
    ///
    /// A number of a row that was read and that does not fit (a negative
    /// `duration_ms`, count of tokens or `output_bytes`) is
    /// `StoreError::Corrupt`. (A negative `ts_ms` is below every range: its
    /// row is never read.)
    pub fn usage_query(&self, query: &pb::UsageQuery) -> Result<pb::UsageReport> {
        not_built("E47")
    }

    /// `limit_history` (10.2): the limit samples of a time range, oldest
    /// first.
    ///
    /// 1. **The rows** of `limit_sample` with
    ///    `query.from_ms <= ts_ms < query.to_ms` (a bound above `i64::MAX`
    ///    is read as `i64::MAX`), and, when `query.account` is not empty,
    ///    with exactly that `account`.
    /// 2. **Buckets**, when `query.bucket_ms` is above 0: the bucket of a
    ///    row is `ts_ms / bucket_ms` (whole division). Of the rows with the
    ///    same `account`, `agent`, `window` and bucket, only the one with
    ///    the highest `ts_ms` stays; of several with that `ts_ms`, the one
    ///    whose `source` is last in byte order.
    /// 3. **The order**: `ts_ms`, then `account`, `agent`, `window` and
    ///    `source`, each as bytes.
    /// 4. **One sample** of the answer has the columns of its row:
    ///    `window` is the native name, `standard_window` is
    ///    `standard_window(window)`; `used_percent` is not set when the
    ///    column is NULL; `resets_at_ms` is 0 when it is NULL; `chat_id`
    ///    and `turn_id` are empty when they are NULL.
    /// 5. **The cut.** The samples are taken from the first, one `ts_ms`
    ///    after the other: all samples of a `ts_ms` are taken when the sum
    ///    of `prost::Message::encoded_len` of the samples taken so far plus
    ///    theirs stays at or below `LIMIT_REPORT_BYTES`; else none of them
    ///    is taken, the reading ends, and `cut` is true. The samples of the
    ///    first `ts_ms` are always taken. So an answer never ends inside
    ///    one `ts_ms`, and the client asks again with `from_ms` = the last
    ///    `ts_ms` plus 1.
    ///
    /// A number of a row that was read and that does not fit (a negative
    /// `resets_at_ms`) is `StoreError::Corrupt`.
    pub fn limit_history(&self, query: &pb::LimitHistory) -> Result<pb::LimitSamples> {
        not_built("E47")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The lead's: the clock of the keys of 10.1.
    #[test]
    fn p60_local_time_gives_the_date_the_hour_and_the_weekday() {
        let at = |ts_ms, offset| {
            let t = local_time(ts_ms, offset);
            (t.year, t.month, t.day, t.hour, t.weekday)
        };
        // The first moment: Thursday 1 January 1970.
        assert_eq!(at(0, 0), (1970, 1, 1, 0, 4));
        // One hour west of it is the day before, a Wednesday.
        assert_eq!(at(0, -60), (1969, 12, 31, 23, 3));
        // 12 November 2026, 09:30 UTC, a Thursday.
        let nov_12 = 1_794_475_800_000;
        assert_eq!(at(nov_12, 0), (2026, 11, 12, 9, 4));
        assert_eq!(at(nov_12, 60), (2026, 11, 12, 10, 4));
        // 15 hours ahead it is the next day.
        assert_eq!(at(nov_12, 15 * 60), (2026, 11, 13, 0, 5));
        // Half-hour zones: 09:30 UTC is 15:00 in India.
        assert_eq!(at(nov_12, 330), (2026, 11, 12, 15, 4));
        // 29 February of a leap year, and the day after: a Thursday and a Friday.
        let feb_29_2024 = 1_709_164_800_000;
        assert_eq!(at(feb_29_2024, 0), (2024, 2, 29, 0, 4));
        assert_eq!(at(feb_29_2024 + 86_400_000, 0), (2024, 3, 1, 0, 5));
        // 2000 was a leap year, 2100 is not: 1 March 2100 follows 28 February.
        let feb_28_2100 = 4_107_456_000_000;
        assert_eq!(at(feb_28_2100, 0), (2100, 2, 28, 0, 7));
        assert_eq!(at(feb_28_2100 + 86_400_000, 0), (2100, 3, 1, 0, 1));
        // The last second of a year, and a Monday.
        assert_eq!(at(1_798_761_599_000, 0), (2026, 12, 31, 23, 4));
        assert_eq!(at(1_794_182_400_000, 0), (2026, 11, 9, 0, 1));
        // A value above the range of the database does not panic.
        let _ = local_time(u64::MAX, i32::MAX);
        let _ = local_time(0, i32::MIN);
    }
}
