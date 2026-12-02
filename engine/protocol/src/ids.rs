//! Card E2. IDs and stream names. CONTRACTS.md section 3.

use std::fmt;

/// Makes a new random ID: UUID version 4, lower case, with hyphens, 36
/// characters. Used for commands, terminals, devices, sessions and hosts.
pub fn new_id() -> String {
    uuid::Uuid::new_v4().to_string()
}

/// True when `id` has exactly the form that `new_id` makes: 36 characters,
/// lower-case hex digits, hyphens at 8, 13, 18 and 23, version digit 4.
pub fn is_valid_id(id: &str) -> bool {
    let bytes = id.as_bytes();
    if bytes.len() != 36 {
        return false;
    }
    bytes.iter().enumerate().all(|(i, b)| match i {
        8 | 13 | 18 | 23 => *b == b'-',
        14 => *b == b'4',
        _ => matches!(*b, b'0'..=b'9' | b'a'..=b'f'),
    })
}

/// True for a UUID of any version in lower case: 36 characters, hyphens at
/// 8, 13, 18 and 23, lower-case hex digits elsewhere. The ID of an idea and
/// of a talk, which a phone makes (CONTRACTS-10.md 2.2, CONTRACTS-11.md 3.2).
pub fn is_lower_uuid(id: &str) -> bool {
    id.len() == 36
        && id.bytes().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => matches!(b, b'0'..=b'9' | b'a'..=b'f'),
        })
}

/// The name of a stream in `subscribe`.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum StreamName {
    /// "host"
    Host,
    /// "term:<terminal_id>"
    Terminal(String),
    /// "git:<workspace_id>" (part 2)
    Git(String),
    /// "session:<chat_id>" (part 3)
    Session(String),
    /// "device": the requests of the device tool for the device of this
    /// connection (part 4, CONTRACTS-4.md section 2)
    Device,
    /// "phone": the live requests of Phone Bridge for the phone of this
    /// connection (part 26, CONTRACTS-26.md section 4)
    Phone,
    /// "talk:<talk_id>": one part of a talk with the voice agent (part 11,
    /// CONTRACTS-11.md 3.1). The ID is a UUID in lower case, of any version.
    Talk(String),
    /// "dictate:<id>": the mic of a composer, its words back (part 28,
    /// CONTRACTS-28.md 2). The ID is a UUID in lower case, of any version.
    Dictate(String),
}

impl StreamName {
    /// Reads a stream name. `None` for any other text, and for a terminal ID
    /// that `is_valid_id` refuses.
    pub fn parse(name: &str) -> Option<StreamName> {
        if name == "host" {
            return Some(StreamName::Host);
        }
        if name == "device" {
            return Some(StreamName::Device);
        }
        if name == "phone" {
            return Some(StreamName::Phone);
        }
        let (kind, id) = name.split_once(':')?;
        if kind == "talk" {
            return is_lower_uuid(id).then(|| StreamName::Talk(id.to_string()));
        }
        if kind == "dictate" {
            return is_lower_uuid(id).then(|| StreamName::Dictate(id.to_string()));
        }
        if !is_valid_id(id) {
            return None;
        }
        match kind {
            "term" => Some(StreamName::Terminal(id.to_string())),
            "git" => Some(StreamName::Git(id.to_string())),
            "session" => Some(StreamName::Session(id.to_string())),
            _ => None,
        }
    }
}

impl fmt::Display for StreamName {
    /// Writes the name as `parse` reads it.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            StreamName::Host => f.write_str("host"),
            StreamName::Terminal(id) => write!(f, "term:{id}"),
            StreamName::Git(id) => write!(f, "git:{id}"),
            StreamName::Session(id) => write!(f, "session:{id}"),
            StreamName::Device => f.write_str("device"),
            StreamName::Phone => f.write_str("phone"),
            StreamName::Talk(id) => write!(f, "talk:{id}"),
            StreamName::Dictate(id) => write!(f, "dictate:{id}"),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e31_a_git_stream_name_is_read_and_written() {
        let id = new_id();
        let name = format!("git:{id}");
        assert_eq!(StreamName::parse(&name), Some(StreamName::Git(id)));
        assert_eq!(StreamName::parse(&name).map(|n| n.to_string()), Some(name));
        assert_eq!(StreamName::parse("git:not-an-id"), None);
    }

    #[test]
    fn e37_a_session_stream_name_is_read_and_written() {
        let id = new_id();
        let name = format!("session:{id}");
        assert_eq!(StreamName::parse(&name), Some(StreamName::Session(id)));
        assert_eq!(StreamName::parse(&name).map(|n| n.to_string()), Some(name));
        assert_eq!(StreamName::parse("session:not-an-id"), None);
        assert_eq!(StreamName::parse("chat:11111111-1111-4111-8111-111111111111"), None);
    }

    #[test]
    fn e1101_a_talk_stream_name_is_a_lower_case_uuid_of_any_version() {
        for id in [new_id(), "0b6c3a52-9d4e-7f1a-8c2b-7e5d6f8a9b01".to_string()] {
            let name = format!("talk:{id}");
            assert_eq!(StreamName::parse(&name), Some(StreamName::Talk(id)));
            assert_eq!(StreamName::parse(&name).map(|n| n.to_string()), Some(name));
        }
        assert_eq!(StreamName::parse("talk:0B6C3A52-9D4E-4F1A-8C2B-7E5D6F8A9B01"), None);
        assert_eq!(StreamName::parse("talk:not-a-uuid"), None);
        assert_eq!(StreamName::parse("talk"), None);
    }

    #[test]
    fn e2801_a_dictate_stream_name_is_a_lower_case_uuid_of_any_version() {
        for id in [new_id(), "0b6c3a52-9d4e-7f1a-8c2b-7e5d6f8a9b01".to_string()] {
            let name = format!("dictate:{id}");
            assert_eq!(StreamName::parse(&name), Some(StreamName::Dictate(id)));
            assert_eq!(StreamName::parse(&name).map(|n| n.to_string()), Some(name));
        }
        assert_eq!(StreamName::parse("dictate:0B6C3A52-9D4E-4F1A-8C2B-7E5D6F8A9B01"), None);
        assert_eq!(StreamName::parse("dictate:not-a-uuid"), None);
        assert_eq!(StreamName::parse("dictate"), None);
    }

    #[test]
    fn e419_device_stream_name() {
        assert_eq!(StreamName::parse("device"), Some(StreamName::Device));
        assert_eq!(StreamName::Device.to_string(), "device");
        assert_eq!(StreamName::parse("device:11111111-1111-4111-8111-111111111111"), None);
        assert_eq!(StreamName::parse("Device"), None);
    }

    #[test]
    fn e02_new_id_is_version_4_lower_case_and_unique() {
        let id = new_id();
        assert!(is_valid_id(&id), "{id}");
        assert_eq!(id.as_bytes()[14], b'4', "version digit");
        assert_eq!(id, id.to_lowercase());
    }

    #[test]
    fn e02_valid_ids_at_the_boundaries() {
        assert!(is_valid_id("00000000-0000-4000-8000-000000000000"));
        assert!(is_valid_id("ffffffff-ffff-4fff-bfff-ffffffffffff"));
        assert!(!is_valid_id("ffffffff-ffff-4fff-bfff-fffffffffff"), "35 chars");
        assert!(!is_valid_id("ffffffff-ffff-4fff-bfff-fffffffffffff"), "37 chars");
        assert!(!is_valid_id("ffffffff-ffff-5fff-bfff-ffffffffffff"), "version 5");
    }

    #[test]
    fn e02_stream_name_round_trip() {
        let id = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b";
        let term = StreamName::Terminal(id.to_string());
        assert_eq!(StreamName::parse(&term.to_string()), Some(term));
        assert_eq!(StreamName::parse("term:not-an-id"), None);
        assert_eq!(StreamName::parse("host:host"), None);
    }
}
