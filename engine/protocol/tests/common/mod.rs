//! Shared by the card tests of this crate: the golden frames and a small
//! random number source with a fixed seed.
#![allow(dead_code)]

use std::path::PathBuf;

pub fn frames_dir() -> PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/frames")
}

/// The entries of `manifest.json`.
pub fn manifest() -> Vec<serde_json::Value> {
    let text = std::fs::read(frames_dir().join("manifest.json")).expect("manifest.json");
    serde_json::from_slice::<serde_json::Value>(&text)
        .expect("manifest is JSON")
        .as_array()
        .expect("a list")
        .clone()
}

/// The bytes of one golden frame.
pub fn golden(file: &str) -> Vec<u8> {
    std::fs::read(frames_dir().join(file)).unwrap_or_else(|e| panic!("{file}: {e}"))
}

/// xorshift64*: the same numbers at every run.
pub struct Rng(pub u64);

impl Rng {
    pub fn next(&mut self) -> u64 {
        self.0 ^= self.0 >> 12;
        self.0 ^= self.0 << 25;
        self.0 ^= self.0 >> 27;
        self.0.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }

    pub fn below(&mut self, limit: u64) -> u64 {
        self.next() % limit
    }

    pub fn bytes(&mut self, len: usize) -> Vec<u8> {
        (0..len).map(|_| self.next() as u8).collect()
    }
}
