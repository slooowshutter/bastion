//! Shared change S1 (lead). The protocol version of one connection
//! (CONTRACTS-7.md section 2): the choice of the version, the reject with
//! the range of the host, and what a connection of version 1 never gets.
//!
//! What the host does with what it does not know (CONTRACTS-7.md 2.5):
//! `prost` drops an unknown field (CONTRACTS.md 13, decision 3), and keeps an
//! unknown enum value as its number; a `ClientMessage` whose arm is unknown
//! reads as one with no body, which `conn.rs` takes as a bad frame; a
//! `Command` with no body answers `INVALID_ARGUMENT` in the registry. So no
//! code of this file keeps or reads them.

use pitwall_core::EngineError;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::host_event::Event;
use pitwall_protocol::pb::{self, RejectCode};
use pitwall_protocol::{PROTOCOL_VERSION, PROTOCOL_VERSION_MIN};

/// What the host does with the version range of a `hello` or a
/// `pair_request` (CONTRACTS-7.md 2.2).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Choice {
    /// The version of the connection: `welcome.protocol`.
    Speak(u32),
    /// `protocol_min` above `protocol`, or `protocol` 0: `goodbye`
    /// `BAD_FRAME`, close.
    BadRange,
    /// No version in common: `reject(...)`, close.
    NoCommon,
}

/// The range of the client: `protocol` is its highest version,
/// `protocol_min` its lowest, and 0 there (a client of version 1) means the
/// same as `protocol`.
fn client_range(protocol: u32, protocol_min: u32) -> (u32, u32) {
    let cmin = if protocol_min == 0 { protocol } else { protocol_min };
    (cmin, protocol)
}

/// Chooses the version of a connection, before any check of the device
/// (CONTRACTS-7.md 2.2, steps 1 to 3).
pub fn choose(protocol: u32, protocol_min: u32) -> Choice {
    let (cmin, cmax) = client_range(protocol, protocol_min);
    if cmax == 0 || cmin > cmax {
        return Choice::BadRange;
    }
    let version = cmax.min(PROTOCOL_VERSION);
    if version < cmin.max(PROTOCOL_VERSION_MIN) {
        return Choice::NoCommon;
    }
    Choice::Speak(version)
}

/// The `reject` `UPDATE_REQUIRED` of a client with no version in common
/// (CONTRACTS-7.md 2.2 step 3). The range of the host goes only to a client
/// that said 2 or more: a client of version 1 knows no such field (2.4).
pub fn reject(protocol: u32, protocol_min: u32, host_build: &str) -> pb::Reject {
    let (cmin, cmax) = client_range(protocol, protocol_min);
    let range = cmax >= 2;
    pb::Reject {
        code: RejectCode::UpdateRequired as i32,
        message: format!("This client speaks protocol {cmin} to {cmax}, this host {PROTOCOL_VERSION_MIN} to {PROTOCOL_VERSION}."),
        host_build: host_build.to_string(),
        protocol_min: if range { PROTOCOL_VERSION_MIN } else { 0 },
        protocol_max: if range { PROTOCOL_VERSION } else { 0 },
        signature: Vec::new(),
    }
}

/// `INVALID_ARGUMENT` for a command that is new in protocol 2 on a
/// connection of version 1 (CONTRACTS-7.md 2.4). `Ok` for any other.
pub fn check_command(version: u32, command: &pb::Command) -> Result<(), EngineError> {
    let new_in_2 = matches!(
        command.body,
        Some(
            Body::AnswerPair(_)
                | Body::RegisterPush(_)
                | Body::RemovePush(_)
                | Body::SetPresence(_)
                | Body::SetPushKey(_)
                | Body::BeginPairing(_)
                | Body::EndPairing(_)
        )
    );
    if version < 2 && new_in_2 {
        return Err(EngineError::invalid("This command needs protocol 2."));
    }
    Ok(())
}

/// The numbers of one subscription of the `host` stream (CONTRACTS-7.md
/// 2.4). On version 2 an event keeps the number of the engine. On version 1
/// the pairing offer and its events are not sent, and each event that is
/// sent has the number of the one before plus 1, from the `seq` of the
/// snapshot, so a client of version 1 sees no gap (CONTRACTS.md 6.1 rule 4).
///
/// The count belongs to one subscription, never to the engine: two clients
/// of different versions each see their own numbers grow by 1. A position
/// that a client of version 1 sends back holds its own numbers. Nothing maps
/// them back: the `host` stream reads no position, and every subscribe gets
/// a full snapshot (CONTRACTS.md 6.1 rule 6, 6.4), so a resume starts a new
/// count from the `seq` of its new snapshot.
#[derive(Debug)]
pub struct HostNumbers {
    version: u32,
    last: u64,
}

impl HostNumbers {
    /// Starts the count of a subscription at the `seq` of its snapshot, and
    /// takes out of the snapshot what the version of the connection does not
    /// have.
    pub fn start(version: u32, seq: u64, snapshot: &mut pb::HostSnapshot) -> HostNumbers {
        if version < 2 {
            snapshot.pair_offer = None;
        }
        HostNumbers { version, last: seq }
    }

    /// The `seq` to send an event of the engine with, or `None` when this
    /// connection does not get it. `seq` is the number of the engine.
    pub fn number(&mut self, seq: u64, event: &Event) -> Option<u64> {
        if self.version >= 2 {
            self.last = seq;
            return Some(seq);
        }
        if matches!(event, Event::PairOfferUpserted(_) | Event::PairOfferEnded(_)) {
            return None;
        }
        self.last += 1;
        Some(self.last)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e702_unit_a_version_2_count_follows_the_engine() {
        let mut snapshot = pb::HostSnapshot {
            pair_offer: Some(pb::PairOfferInfo::default()),
            ..Default::default()
        };
        let mut numbers = HostNumbers::start(2, 7, &mut snapshot);
        assert!(snapshot.pair_offer.is_some(), "version 2 keeps the offer");
        let offer = Event::PairOfferEnded(pb::PairOfferEnded::default());
        assert_eq!(numbers.number(8, &offer), Some(8));
        assert_eq!(numbers.number(9, &Event::TerminalRemoved(pb::TerminalRemoved::default())), Some(9));
    }

    /// `ring` is a dependency for the cards of part 7; this proves it builds.
    #[test]
    fn e702_unit_ring_builds() {
        assert_eq!(ring::digest::digest(&ring::digest::SHA256, b"").as_ref().len(), 32);
    }

    #[test]
    fn e702_unit_check_command_lets_old_commands_pass() {
        let old = pb::Command {
            command_id: String::new(),
            body: Some(Body::ListTerminals(pb::ListTerminals {})),
        };
        assert!(check_command(1, &old).is_ok());
        let none = pb::Command::default();
        assert!(check_command(1, &none).is_ok(), "no body: the registry answers it");
        let new = pb::Command {
            command_id: String::new(),
            body: Some(Body::BeginPairing(pb::BeginPairing {})),
        };
        assert!(check_command(2, &new).is_ok());
        let error = check_command(1, &new).expect_err("refused on version 1");
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
    }
}
