//! Card E706 (builder). The tool for devices and pairing: `bastion token
//! list` and `bastion pair new | list | allow | deny | end`.
//! CONTRACTS-7.md sections 8.2, 4.5 and 3.4. `push_key` and `push_off`
//! (7.5) are card E717's.
//!
//! Each function returns what the tool prints, line by line, or the text
//! of its error: `bin/bastion.rs` prints the lines on stdout, and an error
//! as one line "bastion: <text>" on stderr with status 1. The code and the
//! link go to stdout only, never to a log. Minutes are counted on the clock
//! of this machine up to `expires_ms`, rounded up.

use std::path::Path;

use bastion_core::Paths;
use bastion_net::client::Client;
use bastion_net::devices::DeviceStore;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;

use crate::tool;

/// The error of `pair allow` and `pair deny` when no asker has the named
/// device ID (4.5). The prefix "bastion: " is added by the binary.
const NO_ASKER: &str = "no phone with this device ID asks now";

/// `bastion token list` (8.2), with no engine: one line for each device of
/// `devices.json`, in the order of the file (`DeviceStore::list`):
/// `<device id>  <name>  token|key  <kind>  <paired date>`, and `  revoked`
/// at the end of a revoked device. Two spaces between the fields. `<kind>`
/// is `phone` or `mac`, and `-` for a token device; `<paired date>` is the
/// date and the time of `paired_ms` in UTC as `YYYY-MM-DD HH:MM`, and `-`
/// for a token device or a keyed device with no time (CONTRACTS-7.md 13
/// keeps the time, so two entries of one name on one day are told apart).
/// No file: no line. A file that does not parse: its error, with the file.
/// 8.2 says only `<paired date>`: the `-` forms and the UTC `YYYY-MM-DD
/// HH:MM` form are the choices of S7b, asserted by `e706_token_list`.
pub fn token_list(paths: &Paths) -> Result<Vec<String>, String> {
    let file = paths.devices_file();
    let with_file = |message: String| format!("{}: {message}", file.display());
    let devices = DeviceStore::open(&file).map_err(|error| with_file(error.message))?;
    let mut lines = Vec::new();
    for entry in devices.list().map_err(|error| with_file(error.message))? {
        let (token_or_key, kind, date) = if entry.keyed {
            ("key", kind_word(entry.kind), date_of(entry.paired_ms))
        } else {
            ("token", "-".to_string(), "-".to_string())
        };
        let mut line = format!(
            "{}  {}  {}  {}  {}",
            clean(&entry.device_id),
            clean(&entry.name),
            token_or_key,
            kind,
            date
        );
        if entry.revoked {
            line.push_str("  revoked");
        }
        lines.push(line);
    }
    Ok(lines)
}

/// `bastion pair new` (4.5): sends `begin_pairing` and prints two lines: the
/// link, then `Code: K7QD-M2XR-9FTP (works once, for <m> minutes)`, the code
/// in three groups of four with a dash. An error answer is the error, with
/// its message as it is ("Add a phone from a Mac.", "<host> does not listen
/// on the tailnet, so a phone cannot reach it.").
pub async fn pair_new(client: &mut Client) -> Result<Vec<String>, String> {
    let outcome = tool::command(client, Body::BeginPairing(pb::BeginPairing {})).await?;
    let offer = match outcome {
        Outcome::PairingOffer(offer) => offer,
        other => return Err(format!("the engine answered {other:?}")),
    };
    let minutes = minutes_left(offer.expires_ms, now_ms());
    Ok(vec![
        offer.link,
        format!("Code: {} (works once, for {minutes} minutes)", grouped(&offer.code)),
    ])
}

/// `bastion pair list` (4.5): reads `pair_offer` of the snapshot of the
/// `host` stream and gives one line: `No pairing offer.`, or `Offer <offer
/// id>: no phone asks yet, <m> min left`, or `Offer <offer id>: <name>
/// (<kind>, <machine>) asks, device <device id>, connected` (or `not
/// connected`), where `<kind>` is `phone` or `mac`, and `(<kind>)` alone when
/// the machine is empty. `<m>` is the minutes up to `expires_ms` on the
/// clock of this machine, rounded up. The contract fixes none of these
/// forms: they are the choices of S7b, asserted by `e706_pair_list`.
pub async fn pair_list(client: &mut Client) -> Result<String, String> {
    let snapshot = tool::host_snapshot(client).await?;
    let Some(offer) = snapshot.pair_offer else {
        return Ok("No pairing offer.".to_string());
    };
    Ok(offer_line(&offer, now_ms()))
}

/// The one line of `pair_list` for a live offer, at `now_ms`. A private
/// function so a unit test can fix the cleaning of a name and a machine.
fn offer_line(offer: &pb::PairOfferInfo, now_ms: u64) -> String {
    match &offer.asker {
        None => {
            let minutes = minutes_left(offer.expires_ms, now_ms);
            format!("Offer {}: no phone asks yet, {minutes} min left", offer.offer_id)
        }
        Some(asker) => {
            let kind = kind_word(pb::DeviceKind::try_from(asker.kind).unwrap_or(pb::DeviceKind::Unspecified));
            let who = if asker.machine.is_empty() {
                format!("({kind})")
            } else {
                format!("({kind}, {})", clean(&asker.machine))
            };
            let connected = if asker.connected { "connected" } else { "not connected" };
            format!(
                "Offer {}: {} {who} asks, device {}, {connected}",
                offer.offer_id,
                clean(&asker.name),
                clean(&asker.device_id)
            )
        }
    }
}

/// `bastion pair allow <device id>` (4.5): reads the offer from the
/// snapshot; `device` must be the device ID of its asker, or its first 8
/// characters. No offer, no asker, or another device ID: the error "no phone
/// with this device ID asks now", and no command is sent. Else it sends
/// `answer_pair { offer_id, device_id, ALLOW }`; an error answer is the
/// error, with its message as it is.
pub async fn pair_allow(client: &mut Client, device: &str) -> Result<(), String> {
    answer(client, device, pb::PairDecision::Allow).await
}

/// `bastion pair deny <device id>`: as `pair_allow`, with `DENY`.
pub async fn pair_deny(client: &mut Client, device: &str) -> Result<(), String> {
    answer(client, device, pb::PairDecision::Deny).await
}

/// `bastion pair end`: `end_pairing` of the live offer of the snapshot. No
/// offer: nothing is sent, and it succeeds.
pub async fn pair_end(client: &mut Client) -> Result<(), String> {
    let snapshot = tool::host_snapshot(client).await?;
    if let Some(offer) = snapshot.pair_offer {
        tool::command(client, Body::EndPairing(pb::EndPairing { offer_id: offer.offer_id })).await?;
    }
    Ok(())
}

/// `bastion push key <file> --team <id> [--key-id <id>]` (7.5, 8.2), card
/// E717: reads the whole file (a file that cannot be read: the error
/// "<file>: <cause>", and nothing is sent), and sends `set_push_key {
/// key_pem: <its text>, key_id, team_id: team }`. The key ID is `key_id`
/// when given, else the `<KEY_ID>` of a file name `AuthKey_<KEY_ID>.p8`;
/// with neither, the error "the file name is not AuthKey_<KEY_ID>.p8: give
/// --key-id", and nothing is sent. No check of the IDs or of the key here:
/// the engine checks them, and its error is the error, with its message as
/// it is. Prints nothing. The key never goes to a log, an argument or an
/// error text. A file that is not a regular file, or larger than one frame,
/// is refused before it is read whole (`read_key_file`).
pub async fn push_key(client: &mut Client, file: &Path, team: &str, key_id: Option<&str>) -> Result<(), String> {
    let key_pem = read_key_file(file).await?;
    let key_id = match key_id {
        Some(id) => id.to_string(),
        None => key_id_from_name(file).ok_or_else(|| "the file name is not AuthKey_<KEY_ID>.p8: give --key-id".to_string())?,
    };
    tool::command(
        client,
        Body::SetPushKey(pb::SetPushKey {
            key_pem,
            key_id,
            team_id: team.to_string(),
        }),
    )
    .await?;
    Ok(())
}

/// `bastion push off` (7.5, 8.2), card E717: sends `set_push_key` with an
/// empty `key_pem` (and empty IDs): the engine removes both files. Prints
/// nothing.
pub async fn push_off(client: &mut Client) -> Result<(), String> {
    tool::command(
        client,
        Body::SetPushKey(pb::SetPushKey {
            key_pem: String::new(),
            key_id: String::new(),
            team_id: String::new(),
        }),
    )
    .await?;
    Ok(())
}

/// The `<KEY_ID>` of a file name `AuthKey_<KEY_ID>.p8` (7.5), or `None` for
/// another name.
fn key_id_from_name(file: &Path) -> Option<String> {
    let name = file.file_name()?.to_str()?;
    let key_id = name.strip_prefix("AuthKey_")?.strip_suffix(".p8")?;
    (!key_id.is_empty()).then(|| key_id.to_string())
}

/// The text of the key file `file` for `push_key`. Only a regular file is
/// read (a pipe or a device would never end), and at most one byte more than
/// `MAX_MESSAGE_FRAME`: a larger file could not go in one frame, so it is
/// "<file> is too large to be a push key". Any other error is "<file>:
/// <cause>". No error holds a byte of the file.
async fn read_key_file(file: &Path) -> Result<String, String> {
    use tokio::io::AsyncReadExt;
    let with_file = |error: std::io::Error| format!("{}: {error}", file.display());
    let not_a_file = || format!("{} is not a regular file", file.display());
    if !tokio::fs::metadata(file).await.map_err(with_file)?.is_file() {
        return Err(not_a_file());
    }
    let opened = tokio::fs::File::open(file).await.map_err(with_file)?;
    if !opened.metadata().await.map_err(with_file)?.is_file() {
        return Err(not_a_file());
    }
    let limit = bastion_core::limits::MAX_MESSAGE_FRAME;
    let mut bytes = Vec::new();
    opened
        .take(u64::try_from(limit).unwrap_or(u64::MAX).saturating_add(1))
        .read_to_end(&mut bytes)
        .await
        .map_err(with_file)?;
    if bytes.len() > limit {
        return Err(format!("{} is too large to be a push key", file.display()));
    }
    String::from_utf8(bytes).map_err(|error| format!("{}: {error}", file.display()))
}

/// The `answer_pair` of `pair_allow` and `pair_deny` (4.5): the live offer
/// of the snapshot must have an asker whose device ID is `device`, or whose
/// first 8 characters are `device`; else `NO_ASKER` and nothing is sent.
async fn answer(client: &mut Client, device: &str, decision: pb::PairDecision) -> Result<(), String> {
    let snapshot = tool::host_snapshot(client).await?;
    let offer = snapshot.pair_offer.ok_or_else(|| NO_ASKER.to_string())?;
    let asker = offer.asker.ok_or_else(|| NO_ASKER.to_string())?;
    if !names_asker(&asker.device_id, device) {
        return Err(NO_ASKER.to_string());
    }
    tool::command(
        client,
        Body::AnswerPair(pb::AnswerPair {
            offer_id: offer.offer_id,
            device_id: asker.device_id,
            decision: decision as i32,
        }),
    )
    .await?;
    Ok(())
}

/// True when `device` is the device ID of the asker, or its first 8
/// characters (4.5). A prefix of another length is refused.
fn names_asker(asker: &str, device: &str) -> bool {
    device == asker || (device.len() == 8 && asker.starts_with(device))
}

/// `phone`, `mac`, or `-` for an unknown kind.
fn kind_word(kind: pb::DeviceKind) -> String {
    match kind {
        pb::DeviceKind::Phone => "phone".to_string(),
        pb::DeviceKind::Mac => "mac".to_string(),
        _ => "-".to_string(),
    }
}

/// A name from a peer with the scalars that the name rule forbids taken out
/// (CONTRACTS-7.md section 1, via `bastion_net::pairing::clean_host_name`):
/// the terminal of the owner must not be driven by a name. Every other
/// scalar stays.
fn clean(name: &str) -> String {
    bastion_net::pairing::clean_host_name(name)
}

/// The clock of this machine, milliseconds since 1970.
fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|since| since.as_millis() as u64)
        .unwrap_or(0)
}

/// The minutes from `now_ms` up to `expires_ms` (8.2), rounded up. An
/// `expires_ms` already past is 0 minutes.
fn minutes_left(expires_ms: u64, now_ms: u64) -> u64 {
    expires_ms.saturating_sub(now_ms).saturating_add(59_999) / 60_000
}

/// The code in groups of four with a dash: `K7QD-M2XR-9FTP` (4.2). The whole
/// code is `PAIR_CODE_CHARS` characters (4.2); no length is written here.
fn grouped(code: &str) -> String {
    let groups: Vec<String> = code
        .chars()
        .collect::<Vec<char>>()
        .chunks(4)
        .map(|group| group.iter().collect())
        .collect();
    groups.join("-")
}

/// The date and the time of `ms` in UTC as `YYYY-MM-DD HH:MM` (8.2, 13), and
/// `-` for a zero time (a hand-edited keyed entry with no pairing).
fn date_of(ms: u64) -> String {
    if ms == 0 {
        return "-".to_string();
    }
    let seconds = ms / 1_000;
    let days = (seconds / 86_400) as i64;
    let (year, month, day) = civil_from_days(days);
    let since_midnight = seconds % 86_400;
    let (hour, minute) = (since_midnight / 3_600, (since_midnight % 3_600) / 60);
    format!("{year:04}-{month:02}-{day:02} {hour:02}:{minute:02}")
}

/// The civil date of days since 1970-01-01 (Howard Hinnant's algorithm), as
/// `days_from_civil` in `bastion-agent` does.
fn civil_from_days(days: i64) -> (i64, u8, u8) {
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

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_protocol::ids::new_id;

    #[test]
    fn e706_minutes_are_rounded_up() {
        assert_eq!(minutes_left(0, 0), 0);
        assert_eq!(minutes_left(1, 0), 1);
        assert_eq!(minutes_left(60_000, 0), 1);
        assert_eq!(minutes_left(60_001, 0), 2);
        assert_eq!(minutes_left(600_000, 0), 10);
        assert_eq!(minutes_left(599_999, 0), 10);
        assert_eq!(minutes_left(0, 1_000), 0, "a past end is 0 minutes");
    }

    #[test]
    fn e706_the_code_is_in_three_groups_of_four() {
        assert_eq!(grouped("K7QDM2XR9FTP"), "K7QD-M2XR-9FTP");
    }

    #[test]
    fn e706_a_date_is_written_in_utc() {
        assert_eq!(date_of(1_794_400_000_000), "2026-11-11 12:26");
        assert_eq!(date_of(0), "-", "a keyed entry with no time has no date");
        assert_eq!(date_of(86_399_999), "1970-01-01 23:59");
        assert_eq!(date_of(86_400_000), "1970-01-02 00:00");
        assert_eq!(date_of(1_000), "1970-01-01 00:00");
    }

    #[test]
    fn e706_a_name_loses_its_forbidden_scalars() {
        assert_eq!(clean("Marc\u{2019}s iPhone"), "Marc\u{2019}s iPhone");
        assert_eq!(clean("a\u{7}b\u{1b}[31mc"), "ab[31mc");
        // Cf, Zl and Zp go too, as the name rule of the engine says.
        assert_eq!(clean("a\u{202e}b\u{2028}c\u{2066}d"), "abcd");
    }

    #[test]
    fn e706_an_asker_is_named_by_its_id_or_eight_characters() {
        let id = "12345678-90ab-4cde-8f01-234567890abc";
        assert!(names_asker(id, id));
        assert!(names_asker(id, "12345678"));
        assert!(!names_asker(id, "1234567"), "seven characters is not enough");
        assert!(!names_asker(id, "123456789"), "nine characters is not eight");
        assert!(!names_asker(id, "87654321"), "another eight characters");
        let letters = "abcdef12-90ab-4cde-8f01-234567890abc";
        assert!(!names_asker(letters, "ABCDEF12"), "an upper-case prefix does not name it");
    }

    #[test]
    fn e706_token_list_writes_the_token_and_keyed_forms() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let laptop = new_id();
        devices.issue(&laptop, "laptop").expect("a token device");
        let old = new_id();
        devices.issue(&old, "old").expect("a token device");
        devices.revoke(&old).expect("revoke");
        let phone = new_id();
        devices
            .store_paired(&bastion_net::devices::PairedDevice {
                device_id: phone.clone(),
                name: "Marc\u{2019}s iPhone".to_string(),
                kind: pb::DeviceKind::Phone,
                public_key: {
                    let mut key = vec![4u8; 65];
                    key[1] = 9;
                    key
                },
                paired_ms: 1_794_400_000_000,
                approved_by: bastion_net::devices::CLI_DEVICE_ID.to_string(),
            })
            .expect("a keyed device");
        assert_eq!(
            token_list(&paths).expect("the list"),
            vec![
                format!("{laptop}  laptop  token  -  -"),
                format!("{old}  old  token  -  -  revoked"),
                format!("{phone}  Marc\u{2019}s iPhone  key  phone  2026-11-11 12:26"),
            ]
        );
        let empty = tempfile::tempdir().expect("temp dir");
        assert!(token_list(&Paths::new(empty.path())).expect("the list").is_empty());
    }

    #[test]
    fn e706_token_list_cleans_a_name_from_the_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let id = new_id();
        devices.issue(&id, "a\u{1b}[2K\r\u{7}\n").expect("a token device");
        assert_eq!(token_list(&paths).expect("the list"), vec![format!("{id}  a[2K  token  -  -")]);
    }

    #[test]
    fn e706_token_list_cleans_a_device_id() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let id = new_id();
        devices.issue(&id, "phone").expect("a token device");
        // A hand-edited file: the ID itself carries control characters.
        let file = paths.devices_file();
        let mut json: serde_json::Value = serde_json::from_slice(&std::fs::read(&file).expect("read")).expect("JSON");
        json["devices"][0]["device_id"] = serde_json::json!("id\u{1b}[31mRED\nfake");
        std::fs::write(&file, serde_json::to_vec(&json).expect("encodes")).expect("write");
        assert_eq!(
            token_list(&paths).expect("the list"),
            vec!["id[31mREDfake  phone  token  -  -".to_string()]
        );
    }

    #[test]
    fn e706_a_keyed_entry_with_no_time_prints_a_dash() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let phone = new_id();
        devices
            .store_paired(&bastion_net::devices::PairedDevice {
                device_id: phone.clone(),
                name: "Phone".to_string(),
                kind: pb::DeviceKind::Phone,
                public_key: {
                    let mut key = vec![4u8; 65];
                    key[1] = 9;
                    key
                },
                paired_ms: 0,
                approved_by: bastion_net::devices::CLI_DEVICE_ID.to_string(),
            })
            .expect("a keyed device");
        assert_eq!(
            token_list(&paths).expect("the list"),
            vec![format!("{phone}  Phone  key  phone  -")]
        );
    }

    #[test]
    fn e706_an_error_of_token_list_names_the_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(paths.state()).expect("state");
        std::fs::write(paths.devices_file(), b"not JSON").expect("write");
        let error = token_list(&paths).expect_err("a file that does not parse fails");
        assert!(error.contains(&paths.devices_file().display().to_string()), "{error}");
    }

    #[test]
    fn e706_offer_line_cleans_names_and_keeps_the_empty_machine_form() {
        let offer = pb::PairOfferInfo {
            offer_id: "offer-1".to_string(),
            expires_ms: 600_000,
            created_by: String::new(),
            asker: Some(pb::PairAsker {
                device_id: "abc\u{1b}[31m".to_string(),
                name: "Phone\u{202e}".to_string(),
                kind: pb::DeviceKind::Phone as i32,
                machine: "m\u{7}".to_string(),
                asked_ms: 0,
                connected: true,
            }),
        };
        assert_eq!(
            offer_line(&offer, 0),
            "Offer offer-1: Phone (phone, m) asks, device abc[31m, connected"
        );
        let mut no_machine = offer;
        no_machine.asker.as_mut().expect("an asker").machine = String::new();
        assert_eq!(
            offer_line(&no_machine, 0),
            "Offer offer-1: Phone (phone) asks, device abc[31m, connected"
        );
    }
}

#[cfg(test)]
mod e717_tests {
    use super::*;
    use std::os::unix::ffi::OsStrExt;

    /// 7.5, finding 9: the key ID of a name `AuthKey_<KEY_ID>.p8`, and no
    /// key ID from any other name.
    #[test]
    fn e717_key_id_from_name() {
        assert_eq!(key_id_from_name(Path::new("AuthKey_ABCDE12345.p8")).as_deref(), Some("ABCDE12345"));
        assert_eq!(
            key_id_from_name(Path::new("/keys/of apple/AuthKey_ABCDE12345.p8")).as_deref(),
            Some("ABCDE12345"),
            "the name, not the folders"
        );
        assert_eq!(
            key_id_from_name(Path::new("AuthKey_X.p8")).as_deref(),
            Some("X"),
            "the engine checks the ID"
        );
        let non_utf8 = std::ffi::OsStr::from_bytes(b"AuthKey_\xffBCDE12345.p8");
        for (what, path) in [
            ("no ID", Path::new("AuthKey_.p8")),
            ("another extension", Path::new("AuthKey_X.P8")),
            ("another prefix", Path::new("authkey_ABCDE12345.p8")),
            ("another name", Path::new("key.p8")),
            ("a folder path", Path::new("/keys/")),
            ("the root", Path::new("/")),
            ("a folder of that name", Path::new("AuthKey_ABCDE12345.p8/..")),
            ("a name that is not UTF-8", Path::new(non_utf8)),
        ] {
            assert_eq!(key_id_from_name(path), None, "{what}");
        }
    }

    /// Finding 7: a file of the frame limit is read; one byte more is
    /// refused with a text of its own, which holds nothing of the file.
    #[tokio::test]
    async fn e717_a_key_file_larger_than_a_frame_is_refused() {
        let dir = tempfile::tempdir().expect("temp dir");
        let limit = bastion_core::limits::MAX_MESSAGE_FRAME;
        let file = dir.path().join("AuthKey_ABCDE12345.p8");
        std::fs::write(&file, "k".repeat(limit)).expect("a file at the limit");
        assert_eq!(read_key_file(&file).await.expect("at the limit").len(), limit);
        std::fs::write(&file, "k".repeat(limit + 1)).expect("one byte more");
        assert_eq!(
            read_key_file(&file).await.expect_err("one byte more"),
            format!("{} is too large to be a push key", file.display())
        );
        std::fs::write(&file, "k".repeat(limit * 4)).expect("much more");
        assert_eq!(
            read_key_file(&file).await.expect_err("much more"),
            format!("{} is too large to be a push key", file.display())
        );
    }

    /// Finding 7: what is not a regular file is refused before a byte is
    /// read (a device that never ends, a folder).
    #[tokio::test]
    async fn e717_only_a_regular_file_is_read() {
        let dir = tempfile::tempdir().expect("temp dir");
        for path in [Path::new("/dev/zero"), dir.path()] {
            assert_eq!(
                read_key_file(path).await.expect_err("not a file"),
                format!("{} is not a regular file", path.display())
            );
        }
        let missing = dir.path().join("AuthKey_ABCDE12345.p8");
        let error = read_key_file(&missing).await.expect_err("missing");
        assert!(error.starts_with(&format!("{}: ", missing.display())), "{error}");
    }

    /// 7.5: a file that is not text is "<file>: <cause>", and the error holds
    /// no line of what the file holds.
    #[tokio::test]
    async fn e717_a_key_file_that_is_not_text_names_no_byte() {
        let dir = tempfile::tempdir().expect("temp dir");
        let file = dir.path().join("AuthKey_ABCDE12345.p8");
        let body = "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg";
        let mut bytes = format!("-----BEGIN PRIVATE KEY-----\n{body}\n").into_bytes();
        bytes.push(0xff);
        std::fs::write(&file, &bytes).expect("a file");
        let error = read_key_file(&file).await.expect_err("not UTF-8");
        assert!(error.starts_with(&format!("{}: ", file.display())), "{error}");
        assert!(!error.contains(body) && !error.contains("BEGIN"), "{error}");
    }
}
