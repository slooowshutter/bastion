//! Acceptance tests of card E41: the text of `/usage`
//! (CONTRACTS-3.md section 17.2).
//!
//! The zone files are the real ones of this machine, under
//! `/usr/share/zoneinfo/`. The clock is an argument: every test names its
//! own "now".

use std::cell::Cell;

use bastion_agent::claude::usage_text::{ProbeWindow, parse_usage, utc_offset_seconds};

/// 12 Nov 2026, 10:00 UTC: 11:00 in `Europe/Paris`.
const NOW: u64 = 1_794_477_600_000;

const MINUTE: u64 = 60_000;
const HOUR: u64 = 60 * MINUTE;

fn fixture(name: &str) -> String {
    let path = format!("{}/../../tests/fixtures/limit-probe/{name}", env!("CARGO_MANIFEST_DIR"));
    std::fs::read_to_string(&path).unwrap_or_else(|error| panic!("{path}: {error}"))
}

/// The real zone file of this machine.
fn zone(name: &str) -> Option<Vec<u8>> {
    std::fs::read(format!("/usr/share/zoneinfo/{name}")).ok()
}

fn window(name: &str, used_percent: f64, resets_at_ms: Option<u64>, status: &'static str) -> ProbeWindow {
    ProbeWindow {
        name: name.into(),
        used_percent,
        resets_at_ms,
        status,
    }
}

fn none() -> Vec<ProbeWindow> {
    Vec::new()
}

/// The windows of one line, read at `NOW` with the real zone files.
fn line(text: &str) -> Vec<ProbeWindow> {
    parse_usage(text, NOW, &zone)
}

/// The reset time of a text that is one window line.
fn reset_of(when: &str) -> Option<u64> {
    let windows = line(&format!("Current week (all models): 14% used · resets {when}"));
    assert_eq!(windows.len(), 1, "{when:?} is still a window");
    assert_eq!(windows[0].used_percent, 14.0, "{when:?} keeps the percent");
    windows[0].resets_at_ms
}

#[test]
fn e41_the_text_of_account_b_gives_its_two_windows() {
    let windows = parse_usage(&fixture("usage-b.txt"), NOW, &zone);
    assert_eq!(
        windows,
        [
            // Nov 15 at 10:59pm (Europe/Paris) is 2026-11-15 21:59 UTC.
            window("Current week (all models)", 14.0, Some(1_794_779_940_000), "allowed"),
            // Nov 15 at 11pm (Europe/Paris) is 2026-11-15 22:00 UTC.
            window("Current week (Fable)", 15.0, Some(1_794_780_000_000), "allowed"),
        ]
    );
}

#[test]
fn e41_a_text_with_no_window_gives_none() {
    assert_eq!(parse_usage(&fixture("usage-a-no-windows.txt"), NOW, &zone), none());
    assert_eq!(line(""), none());
    assert_eq!(
        line("You are currently using your subscription to power your Claude Code usage"),
        none()
    );
}

#[test]
fn e41_a_time_with_no_date_is_today_or_tomorrow() {
    // It is 11:00 in Paris. 12:39pm is today: 11:39 UTC.
    let windows = line("Current session: 3% used · resets 12:39pm (Europe/Paris)");
    assert_eq!(windows, [window("Current session", 3.0, Some(NOW + HOUR + 39 * MINUTE), "allowed")]);

    // 9:05am has passed: tomorrow, 13 Nov 08:05 UTC.
    assert_eq!(reset_of("9:05am (Europe/Paris)"), Some(1_794_557_100_000));
    // Exactly now is today.
    assert_eq!(reset_of("11am (Europe/Paris)"), Some(NOW));
    // The same clock time in another zone is another day: it is 05:00 in
    // New York, so 9:05am there is today, 14:05 UTC.
    assert_eq!(reset_of("9:05am (America/New_York)"), Some(NOW + 4 * HOUR + 5 * MINUTE));
}

#[test]
fn e41_a_date_with_no_year_takes_the_closest_year() {
    assert_eq!(reset_of("Nov 15 at 11pm (UTC)"), Some(1_794_783_600_000));
    assert_eq!(reset_of("Nov 15 at 11pm (America/New_York)"), Some(1_794_801_600_000));
    // 1 Jul 2026 is closer to 12 Nov 2026 than 1 Jul 2027. It is summer
    // time there: 18:00 in Paris is 16:00 UTC.
    assert_eq!(reset_of("Jul 1 at 6pm (Europe/Paris)"), Some(1_782_921_600_000));
    // 2 Jan is closest in the next year.
    assert_eq!(reset_of("Jan 2 at 9am (Europe/Paris)"), Some(1_798_876_800_000));
}

#[test]
fn e41_a_date_with_a_year_and_the_twelve_hour_clock() {
    assert_eq!(reset_of("Jan 2, 2027 at 9am (Europe/Paris)"), Some(1_798_876_800_000));
    // 12am is the start of the day, 12pm is noon.
    assert_eq!(reset_of("Nov 15 at 12am (Europe/Paris)"), Some(1_794_697_200_000));
    assert_eq!(reset_of("Nov 15 at 12pm (Europe/Paris)"), Some(1_794_740_400_000));
    assert_eq!(reset_of("Nov 15 at 12:00pm (Europe/Paris)"), Some(1_794_740_400_000));
}

#[test]
fn e41_the_status_is_limited_from_100_percent() {
    let text = "A: 99.9% used\nB: 100% used · resets Nov 15 at 11pm (Europe/Paris)\nC: 100.5% used\nD: 0% used\nE: 7.5% used";
    assert_eq!(
        line(text),
        [
            window("A", 99.9, None, "allowed"),
            window("B", 100.0, Some(1_794_780_000_000), "limited"),
            window("C", 100.5, None, "limited"),
            window("D", 0.0, None, "allowed"),
            window("E", 7.5, None, "allowed"),
        ]
    );
}

#[test]
fn e41_a_when_that_does_not_fit_keeps_the_percent_with_no_time() {
    for when in [
        "soon",
        "Nov 15",
        "Nov 15 at 11pm",
        "Nov 15 at 11pm Europe/Paris",
        "Nov 15 at 11 pm (Europe/Paris)",
        "Nov 15 at 11PM (Europe/Paris)",
        "Nov 15 at 23:00 (Europe/Paris)",
        "Nov 15 at 13pm (Europe/Paris)",
        "Nov 15 at 0am (Europe/Paris)",
        "Nov 15 at 11:60pm (Europe/Paris)",
        "Nov 15 at 11:5pm (Europe/Paris)",
        "Nov 31 at 11pm (Europe/Paris)",
        "Feb 29, 2027 at 11pm (Europe/Paris)",
        "November 15 at 11pm (Europe/Paris)",
        "nov 15 at 11pm (Europe/Paris)",
        "Nov 15, 26 at 11pm (Europe/Paris)",
        "Nov 15 at 11pm (Europe/Paris) or later",
        "Nov 15 at 11pm (Europe/Nowhere)",
        "Nov 15 at 11pm ()",
    ] {
        assert_eq!(reset_of(when), None, "{when:?}");
    }
}

#[test]
fn e41_a_zone_file_that_cannot_be_read_gives_no_time() {
    let text = "Current week (Fable): 15% used · resets Nov 15 at 11pm (Europe/Paris)";
    let expected = [window("Current week (Fable)", 15.0, None, "allowed")];
    assert_eq!(parse_usage(text, NOW, &|_| None), expected);
    assert_eq!(parse_usage(text, NOW, &|_| Some(b"not a zone file".to_vec())), expected);
    assert_eq!(parse_usage(text, NOW, &|_| Some(Vec::new())), expected);
}

#[test]
fn e41_the_zone_file_is_asked_by_the_name_of_the_text() {
    let asked = Cell::new(String::new());
    let read = |name: &str| {
        asked.set(name.to_string());
        zone("Europe/Paris")
    };
    let windows = parse_usage("W: 1% used · resets Nov 15 at 11pm (Etc/GMT+5)", NOW, &read);
    assert_eq!(asked.take(), "Etc/GMT+5");
    // The bytes that the caller gives are the ones that count.
    assert_eq!(windows, [window("W", 1.0, Some(1_794_780_000_000), "allowed")]);
}

#[test]
fn e41_a_bad_zone_name_is_not_asked_for() {
    for name in [
        "../../etc/passwd",
        "Europe/..",
        "Europe Paris",
        "Europe/Paris;x",
        "Europe.Paris",
        "Eur\u{f6}pe/Paris",
    ] {
        let calls = Cell::new(0);
        let read = |_: &str| {
            calls.set(calls.get() + 1);
            zone("Europe/Paris")
        };
        let windows = parse_usage(&format!("W: 1% used · resets Nov 15 at 11pm ({name})"), NOW, &read);
        assert_eq!(windows, [window("W", 1.0, None, "allowed")], "{name:?}");
        assert_eq!(calls.get(), 0, "{name:?} must not reach the file system");
    }
}

#[test]
fn e41_a_line_of_another_form_is_ignored() {
    let text = "\
Last 24h · 3320 requests · 40 sessions
  94%  Give \"general-purpose\" subagents a cheaper model
  Top subagents: general-purpose 26%, ui-variant-explorer 4%, fork 1%
Week: 14% used up
Week: 14 % used
Week: 14% Used
Week:14% used
Week: -14% used
Week: .5% used
Week: 14.% used
Week: 14% used, resets Nov 15 at 11pm (Europe/Paris)
: 14% used
14% used";
    assert_eq!(line(text), none());
    // `resets` with nothing after it is not the form either.
    assert_eq!(line("Week: 14% used · resets"), none());
    assert_eq!(line("Week: 14% used ·"), none());

    // Spaces around a window line, and a Windows line end, do not hide it.
    assert_eq!(
        line("  Week (all): 14% used  \r\nnoise\r\n\tDay: 2% used\r\n"),
        [window("Week (all)", 14.0, None, "allowed"), window("Day", 2.0, None, "allowed")]
    );
}

#[test]
fn e41_the_offset_of_a_zone_at_an_instant() {
    // 15 Jan 2026 and 15 Jul 2026, 12:00 UTC.
    const JANUARY: i64 = 1_768_478_400_000;
    const JULY: i64 = 1_784_116_800_000;

    let paris = zone("Europe/Paris").expect("the zone file of Europe/Paris");
    assert_eq!(utc_offset_seconds(&paris, JANUARY), Some(3_600));
    assert_eq!(utc_offset_seconds(&paris, JULY), Some(7_200));
    // Summer time of 2026 starts on 29 Mar at 01:00 UTC, to the second.
    const SPRING: i64 = 1_774_746_000_000;
    assert_eq!(utc_offset_seconds(&paris, SPRING - 1), Some(3_600));
    assert_eq!(utc_offset_seconds(&paris, SPRING), Some(7_200));

    let new_york = zone("America/New_York").expect("the zone file of America/New_York");
    assert_eq!(utc_offset_seconds(&new_york, JANUARY), Some(-18_000));
    assert_eq!(utc_offset_seconds(&new_york, JULY), Some(-14_400));

    // A zone with no change for a long time, and one with no change at all.
    let kolkata = zone("Asia/Kolkata").expect("the zone file of Asia/Kolkata");
    assert_eq!(utc_offset_seconds(&kolkata, JULY), Some(19_800));
    let utc = zone("UTC").expect("the zone file of UTC");
    assert_eq!(utc_offset_seconds(&utc, JULY), Some(0));
    assert_eq!(utc_offset_seconds(&utc, -1), Some(0));
}

#[test]
fn e41_bytes_that_are_not_a_zone_file_give_no_offset() {
    let paris = zone("Europe/Paris").expect("the zone file of Europe/Paris");
    assert_eq!(utc_offset_seconds(b"", 0), None);
    assert_eq!(utc_offset_seconds(b"TZif", 0), None);
    assert_eq!(utc_offset_seconds(b"not a zone file, but longer than a head of 44 bytes", 0), None);
    // A file that stops early, at each of a few places.
    for length in [43, 44, 100, paris.len() / 2] {
        assert_eq!(utc_offset_seconds(&paris[..length], 0), None, "the first {length} bytes");
    }
    // Counts that no file can hold.
    let mut huge = paris.clone();
    huge[20..44].fill(0xff);
    assert_eq!(utc_offset_seconds(&huge, 0), None);
}
