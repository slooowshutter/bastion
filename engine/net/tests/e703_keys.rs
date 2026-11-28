//! Acceptance tests of card E703: the host key and its slot, the code and
//! the pair key, and every HMAC and signed input of CONTRACTS-7.md 3.3,
//! checked against `tests/fixtures/keys/vectors.json` (made with OpenSSL and
//! Python, never by this code) and against `ring` directly.

#[path = "support/p7.rs"]
mod p7;

use std::os::unix::fs::PermissionsExt;

use bastion_core::Paths;
use bastion_net::devices::DeviceStore;
use bastion_net::keys::{self, HostKey, PendingFields};
use bastion_protocol::pb::ErrorCode;
use p7::{Vectors, input, vectors, verifies};

fn mode(path: &std::path::Path) -> u32 {
    std::fs::metadata(path)
        .unwrap_or_else(|e| panic!("{}: {e}", path.display()))
        .permissions()
        .mode()
        & 0o777
}

fn pending_fields<'a>(v: &'a Vectors, addresses: &'a [Vec<u8>]) -> PendingFields<'a> {
    PendingFields {
        host_id: &v.host_id,
        host_key: &v.host.public,
        device_id: &v.device_id,
        device_key: &v.device.public,
        client_nonce: &v.client_nonce,
        host_nonce: &v.host_nonce,
        expires_ms: v.expires_ms,
        addresses,
        host_name: &v.host_name,
    }
}

/// 3.3: every input byte for byte, the reading rule, every HMAC, every
/// signature of the vectors and the short one, and the host's own
/// signatures of each input.
#[test]
fn e703_vectors() {
    let v = vectors();
    let addresses = v.address_bytes();

    assert_eq!(keys::read_code(&v.typed).as_deref(), Some(v.code.as_str()));
    assert_eq!(keys::pair_key(&v.code).to_vec(), v.pair_key);
    assert_eq!(p7::sha256(&v.pair_key_input), v.pair_key, "the vectors agree with themselves");
    let pair_key: [u8; 32] = v.pair_key.clone().try_into().expect("32 bytes");

    let request = keys::request_input(&v.device_id, v.kind, &v.device.public, &v.client_nonce, &v.name).expect("request input");
    assert_eq!(request, v.request_proof.input, "request proof input");
    let pending = keys::pending_input(&pending_fields(&v, &addresses)).expect("pending input");
    assert_eq!(pending, v.pending_proof.input, "pending proof input");
    let cancel = keys::cancel_input(&v.host_id, &v.device_id, &v.client_nonce, &v.host_nonce).expect("cancel input");
    assert_eq!(cancel, v.cancel_proof.input, "cancel proof input");
    let result = keys::result_input(
        &v.host_id,
        &v.device_id,
        &v.device.public,
        &v.client_nonce,
        &v.host_nonce,
        v.outcome,
    )
    .expect("result input");
    assert_eq!(result, v.pair_result.input, "pair result input");
    let host_proof = keys::host_proof_input(&v.host_id, &v.client_nonce, &v.host_nonce, &addresses).expect("host proof input");
    assert_eq!(host_proof, v.host_proof.input, "host proof input");
    let device_proof =
        keys::device_proof_input(&v.host_id, &v.host.public, &v.device_id, &v.client_nonce, &v.host_nonce).expect("device proof input");
    assert_eq!(device_proof, v.device_proof.input, "device proof input");
    let reject = keys::reject_input(&v.host_id, &v.client_nonce, &v.host_nonce, v.reject_code).expect("reject input");
    assert_eq!(reject, v.reject.input, "reject input");

    for row in [&v.request_proof, &v.pending_proof, &v.cancel_proof] {
        assert_eq!(keys::hmac(&pair_key, &row.input).to_vec(), row.output);
        assert!(keys::hmac_verify(&pair_key, &row.input, &row.output));
        let mut flipped = row.output.clone();
        flipped[31] ^= 1;
        assert!(!keys::hmac_verify(&pair_key, &row.input, &flipped), "a changed tag");
        assert!(!keys::hmac_verify(&pair_key, &row.input, &row.output[..31]), "a short tag");
        let mut other_input = row.input.clone();
        other_input[0] ^= 1;
        assert!(!keys::hmac_verify(&pair_key, &other_input, &row.output), "another input");
    }

    for (row, public) in [
        (&v.pair_result, &v.host.public),
        (&v.host_proof, &v.host.public),
        (&v.reject, &v.host.public),
        (&v.device_proof, &v.device.public),
    ] {
        assert!(keys::verify(public, &row.input, &row.output));
        let mut flipped = row.output.clone();
        flipped[10] ^= 1;
        assert!(!keys::verify(public, &row.input, &flipped), "a changed signature");
        assert!(!keys::verify(public, &row.input, &row.output[..63]), "a signature of 63 bytes");
        assert!(!keys::verify(&public[..64], &row.input, &row.output), "a key of 64 bytes");
    }
    assert!(
        !keys::verify(&v.device.public, &v.host_proof.input, &v.host_proof.output),
        "the other key"
    );
    assert!(
        keys::verify(&v.host.public, &v.host_proof.input, &v.short_signature),
        "the short signature"
    );
    assert!(
        v.short_signature[0] == 0 || v.short_signature[32] == 0,
        "the short signature has an r or an s below 2^248"
    );

    let host = HostKey::from_pkcs8(&v.host.pkcs8).expect("the host key of the vectors");
    assert_eq!(host.public_key(), v.host.public);
    assert_eq!(host.fingerprint(), v.host_fingerprint);
    assert_eq!(keys::fingerprint(&v.host.public), v.host_fingerprint);
    for message in [&result, &host_proof, &reject] {
        let signature = host.sign(message).expect("signs");
        assert_eq!(signature.len(), 64);
        assert!(keys::verify(&v.host.public, message, &signature));
        assert!(verifies(&v.host.public, message, &signature), "ring verifies it too");
        let again = host.sign(message).expect("signs again");
        assert_ne!(signature, again, "a fresh random nonce for each signature");
    }
    let device = HostKey::from_pkcs8(&v.device.pkcs8).expect("the device key of the vectors reads as a key");
    let signature = device.sign(&device_proof).expect("signs");
    assert!(verifies(&v.device.public, &device_proof, &signature));
}

/// The keys of 3.1: a key that is not a point of the curve, or not 65 bytes,
/// fails; the forms of the vectors pass.
#[test]
fn e703_public_key_form() {
    let v = vectors();
    assert!(keys::is_valid_public_key(&v.host.public));
    assert!(keys::is_valid_public_key(&v.device.public));
    assert!(!keys::is_valid_public_key(&v.host.public[..64]));
    assert!(!keys::is_valid_public_key(&[v.host.public.clone(), vec![0]].concat()));
    let mut not_on_curve = vec![4u8];
    not_on_curve.extend([0u8; 64]);
    assert!(!keys::is_valid_public_key(&not_on_curve));
    let mut compressed_tag = v.host.public.clone();
    compressed_tag[0] = 2;
    assert!(!keys::is_valid_public_key(&compressed_tag));
    assert!(!keys::verify(&not_on_curve, &v.host_proof.input, &v.host_proof.output));
    assert!(HostKey::from_pkcs8(b"not a key").is_err());
    assert_eq!(keys::fingerprint(&v.host.public).len(), 64);
    let nonce = keys::nonce();
    assert_eq!(nonce.len(), 32);
    assert_ne!(nonce, keys::nonce(), "a nonce is made for one use");
    assert_eq!(keys::address_bytes("100.64.0.1".parse().expect("v4")), vec![100, 64, 0, 1]);
    assert_eq!(
        keys::address_bytes("fd7a:115c:a1e0::1".parse().expect("v6")),
        p7::ip_bytes("fd7a:115c:a1e0::1".parse().expect("v6"))
    );
}

/// Every builder checks its lengths, each limit at its limit (3.3).
#[test]
fn e703_input_lengths_checked() {
    let v = vectors();
    let key = &v.device.public;
    let nonce = &v.client_nonce;
    let id = v.device_id.as_str();
    let invalid = |result: Result<Vec<u8>, bastion_core::EngineError>, what: &str| match result {
        Err(error) => assert_eq!(error.code, ErrorCode::InvalidArgument, "{what}: {error:?}"),
        Ok(bytes) => panic!("{what}: built {} bytes", bytes.len()),
    };
    invalid(keys::request_input(&id[..35], 1, key, nonce, "x"), "an ID of 35 bytes");
    invalid(keys::request_input(id, 1, &key[..64], nonce, "x"), "a key of 64 bytes");
    invalid(keys::request_input(id, 1, key, &nonce[..31], "x"), "a nonce of 31 bytes");
    invalid(
        keys::request_input(id, 1, key, &[nonce.clone(), vec![0]].concat(), "x"),
        "a nonce of 33 bytes",
    );
    invalid(keys::request_input(id, 1, key, nonce, ""), "an empty name");
    invalid(keys::request_input(id, 1, key, nonce, &"a".repeat(41)), "a name of 41 characters");
    invalid(keys::request_input(id, 256, key, nonce, "x"), "a kind of 256");
    invalid(keys::request_input(id, -1, key, nonce, "x"), "a kind of -1");
    // 40 characters of 4 bytes: 160 bytes, the longest name that fits.
    let longest = "\u{1F600}".repeat(40);
    let built = keys::request_input(id, 1, key, nonce, &longest).expect("40 characters");
    assert_eq!(built, input::request(id, 1, key, nonce, &longest));
    assert_eq!(built[built.len() - 161], 160, "N holds the byte count, not the character count");

    let eight: Vec<Vec<u8>> = (1..=8).map(|i| vec![100, 64, 0, i]).collect();
    let built = keys::host_proof_input(&v.host_id, nonce, nonce, &eight).expect("8 addresses");
    assert_eq!(built, input::host_proof(&v.host_id, nonce, nonce, &eight));
    let nine: Vec<Vec<u8>> = (1..=9).map(|i| vec![100, 64, 0, i]).collect();
    invalid(keys::host_proof_input(&v.host_id, nonce, nonce, &nine), "9 addresses");
    invalid(keys::host_proof_input(&v.host_id, nonce, nonce, &[]), "no address");
    invalid(
        keys::host_proof_input(&v.host_id, nonce, nonce, &[vec![1, 2, 3, 4, 5]]),
        "an address of 5 bytes",
    );
    let addresses = v.address_bytes();
    let long_host = "h".repeat(41);
    let mut fields = pending_fields(&v, &addresses);
    fields.host_name = &long_host;
    invalid(keys::pending_input(&fields), "a host name of 41 characters");
    let mut fields = pending_fields(&v, &addresses);
    fields.host_key = &v.host.public[..64];
    invalid(keys::pending_input(&fields), "a host key of 64 bytes");
    invalid(keys::cancel_input(&v.host_id, id, nonce, &nonce[..31]), "a host nonce of 31 bytes");
    invalid(keys::result_input(&v.host_id, id, key, nonce, nonce, 256), "an outcome of 256");
    invalid(
        keys::device_proof_input(&v.host_id, &key[..64], id, nonce, nonce),
        "a host key of 64 bytes",
    );
    invalid(keys::reject_input(&v.host_id, nonce, nonce, 300), "a code of 300");
    invalid(keys::reject_input(&v.host_id[..35], nonce, nonce, 1), "a host ID of 35 bytes");
}

/// 3.1: `load_at_start` makes `state/host_key.p8` (mode 0600, in a folder of
/// mode 0700) that `ring` reads, and a second start keeps it.
#[test]
fn e703_host_key_file() {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path());
    let devices = DeviceStore::open(&paths.devices_file()).expect("the store");
    let file = keys::key_file(&paths.state());
    assert_eq!(file, paths.state().join("host_key.p8"));
    keys::load_at_start(&devices).expect("a new key is made");
    let bytes = std::fs::read(&file).expect("the key file exists after the start");
    assert_eq!(mode(&file), 0o600);
    assert_eq!(mode(&paths.state()), 0o700);
    let rng = ring::rand::SystemRandom::new();
    let pair = ring::signature::EcdsaKeyPair::from_pkcs8(&ring::signature::ECDSA_P256_SHA256_FIXED_SIGNING, &bytes, &rng)
        .expect("ring reads the file");
    use ring::signature::KeyPair;
    let public = pair.public_key().as_ref().to_vec();
    assert_eq!(keys::host_key(&devices).expect("the loaded key").public_key(), public);
    assert_eq!(HostKey::from_pkcs8(&bytes).expect("parses").public_key(), public);
    // A second start keeps the key.
    let again = DeviceStore::open(&paths.devices_file()).expect("the store again");
    keys::load_at_start(&again).expect("the key loads");
    assert_eq!(std::fs::read(&file).expect("the key file"), bytes, "the file is never replaced");
    assert_eq!(keys::host_key(&again).expect("the key").public_key(), public);
    // A file written by OpenSSL (the vectors) is read as it is.
    let other = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(other.path());
    std::fs::create_dir_all(paths.state()).expect("state");
    std::fs::write(keys::key_file(&paths.state()), vectors().host.pkcs8).expect("write");
    let devices = DeviceStore::open(&paths.devices_file()).expect("the store");
    keys::load_at_start(&devices).expect("the key of the vectors loads");
    assert_eq!(keys::host_key(&devices).expect("the key").public_key(), vectors().host.public);
}

/// 3.1: a key file that does not parse stops the engine with the text of the
/// contract, and stays as it is.
#[test]
fn e703_bad_key_file_stops() {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path());
    std::fs::create_dir_all(paths.state()).expect("state");
    let file = keys::key_file(&paths.state());
    std::fs::write(&file, b"not a key at all").expect("write");
    let devices = DeviceStore::open(&paths.devices_file()).expect("the store");
    let error = keys::load_at_start(&devices).expect_err("a bad key file stops the start");
    assert!(error.message.starts_with("the host key file does not parse: "), "{}", error.message);
    assert!(
        error
            .message
            .ends_with(". Move it away to make a new key; every paired phone must then pair again."),
        "{}",
        error.message
    );
    assert_eq!(std::fs::read(&file).expect("read"), b"not a key at all", "the file is not replaced");
    let error = keys::host_key(&devices).expect_err("no key on first use either");
    assert!(error.message.starts_with("the host key file does not parse: "));
    assert_eq!(std::fs::read(&file).expect("read"), b"not a key at all");
}

/// 3.1: with no `load_at_start`, the first use loads or makes the key and
/// fills the slot, which every clone of the store shares; later uses read no
/// file.
#[test]
fn e703_key_loads_on_first_use() {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path());
    let devices = DeviceStore::open(&paths.devices_file()).expect("the store");
    let clone = devices.clone();
    let file = keys::key_file(&paths.state());
    let first = keys::host_key(&devices).expect("made on first use");
    assert!(file.exists(), "the first use made the file");
    assert_eq!(mode(&file), 0o600);
    let public = first.public_key();
    std::fs::remove_file(&file).expect("remove");
    let second = keys::host_key(&devices).expect("the slot holds it");
    assert!(std::ptr::eq(first, second), "the same key, from the slot");
    assert_eq!(keys::host_key(&clone).expect("a clone shares the slot").public_key(), public);
    assert!(!file.exists(), "no file was read or written again");
}

/// 4.2: the code is 12 digits of Crockford base32 from the low 60 bits; the
/// reading rule.
#[test]
fn e703_code_form() {
    assert_eq!(keys::code_of(0), "000000000000");
    assert_eq!(keys::code_of(u64::MAX), "ZZZZZZZZZZZZ");
    assert_eq!(keys::code_of((1 << 60) | 5), "000000000005", "the top 4 bits are not used");
    assert_eq!(keys::code_of(1 << 59), "G00000000000");
    assert_eq!(keys::code_of(31), "00000000000Z");
    assert_eq!(keys::code_of(0x0123_4567_89AB_CDEF), "28T5CY4TQKFF");
    let alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    let mut seen = std::collections::HashSet::new();
    for _ in 0..1000 {
        let code = keys::new_code();
        assert_eq!(code.chars().count(), 12, "{code}");
        assert!(code.chars().all(|c| alphabet.contains(c)), "{code}");
        assert_eq!(keys::read_code(&code).as_deref(), Some(code.as_str()));
        seen.insert(code);
    }
    assert!(seen.len() > 990, "codes are random: {} of 1000 differ", seen.len());

    assert_eq!(keys::read_code("k7qd-m2xr-9ftp").as_deref(), Some("K7QDM2XR9FTP"));
    assert_eq!(keys::read_code("K7QD M2XR 9FTP").as_deref(), Some("K7QDM2XR9FTP"));
    assert_eq!(keys::read_code(" k7qd-m2xr 9ftp ").as_deref(), Some("K7QDM2XR9FTP"));
    assert_eq!(keys::read_code("ooooiiiillll").as_deref(), Some("000011111111"));
    assert_eq!(keys::read_code("K7QDM2XR9FTU"), None, "U is not in the alphabet");
    assert_eq!(keys::read_code("K7QDM2XR9FT"), None, "11 characters");
    assert_eq!(keys::read_code("K7QDM2XR9FTPP"), None, "13 characters");
    assert_eq!(keys::read_code("K7QD_M2XR_9FTP"), None);
    assert_eq!(keys::read_code(""), None);
    assert_eq!(keys::read_code("K7QDM2XR9FT\u{00C9}"), None);
    assert_eq!(keys::pair_key("K7QDM2XR9FTP").to_vec(), p7::pair_key("K7QDM2XR9FTP"));
}

/// 3.1: two first uses at the same moment, with no key file, give one key:
/// the one in the file, the same in every clone of the store.
#[test]
fn e703_first_uses_at_once_give_one_key() {
    for _ in 0..5 {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let devices = DeviceStore::open(&paths.devices_file()).expect("the store");
        let start = std::sync::Barrier::new(8);
        let publics: Vec<Vec<u8>> = std::thread::scope(|scope| {
            let handles: Vec<_> = (0..8)
                .map(|_| {
                    let (devices, start) = (devices.clone(), &start);
                    scope.spawn(move || {
                        start.wait();
                        keys::host_key(&devices).expect("a key").public_key()
                    })
                })
                .collect();
            handles.into_iter().map(|h| h.join().expect("the thread")).collect()
        });
        assert!(publics.windows(2).all(|w| w[0] == w[1]), "one key for every first use");
        let file = std::fs::read(keys::key_file(&paths.state())).expect("the key file");
        let from_file = HostKey::from_pkcs8(&file).expect("the file parses");
        assert_eq!(from_file.public_key(), publics[0], "the key of the slot is the key of the file");
    }
}

/// The inputs that `support/p7.rs` builds by hand (used by the tests of
/// E705, E714, E715 and E716) are the inputs of the vectors, byte for byte,
/// so a later edit of a helper cannot drift from 3.3. Passes with no card.
#[test]
fn e703_support_inputs_match_vectors() {
    let v = vectors();
    let addresses = v.address_bytes();
    assert_eq!(p7::pair_key(&v.code), v.pair_key);
    assert_eq!(
        input::request(&v.device_id, v.kind, &v.device.public, &v.client_nonce, &v.name),
        v.request_proof.input
    );
    let pending = bastion_protocol::pb::PairPending {
        host_id: v.host_id.clone(),
        host_key: v.host.public.clone(),
        host_nonce: v.host_nonce.clone(),
        expires_ms: v.expires_ms,
        addresses: addresses.clone(),
        host_name: v.host_name.clone(),
        ..Default::default()
    };
    assert_eq!(
        input::pending(&pending, &v.device_id, &v.device.public, &v.client_nonce),
        v.pending_proof.input
    );
    assert_eq!(
        input::cancel(&v.host_id, &v.device_id, &v.client_nonce, &v.host_nonce),
        v.cancel_proof.input
    );
    assert_eq!(
        input::result(
            &v.host_id,
            &v.device_id,
            &v.device.public,
            &v.client_nonce,
            &v.host_nonce,
            v.outcome
        ),
        v.pair_result.input
    );
    assert_eq!(
        input::host_proof(&v.host_id, &v.client_nonce, &v.host_nonce, &addresses),
        v.host_proof.input
    );
    assert_eq!(
        input::device_proof(&v.host_id, &v.host.public, &v.device_id, &v.client_nonce, &v.host_nonce),
        v.device_proof.input
    );
    assert_eq!(
        input::reject(&v.host_id, &v.client_nonce, &v.host_nonce, v.reject_code),
        v.reject.input
    );
    for row in [&v.request_proof, &v.pending_proof, &v.cancel_proof] {
        assert_eq!(p7::hmac(&v.pair_key, &row.input), row.output);
    }
    let phone = p7::Phone::of_vectors(&v);
    assert_eq!(phone.proof(&v.code), v.request_proof.output);
    assert!(phone.pending_holds(
        &v.code,
        &bastion_protocol::pb::PairPending {
            proof: v.pending_proof.output.clone(),
            ..pending.clone()
        }
    ));
    assert_eq!(phone.cancel_proof(&v.code, &pending), v.cancel_proof.output);
}
