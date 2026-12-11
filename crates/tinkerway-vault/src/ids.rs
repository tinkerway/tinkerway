//! Shared 32-hex id helpers (16 random bytes).

use rand::RngCore;

use crate::crypto::hex_encode;

pub(crate) fn generate_hex32() -> String {
    let mut bytes = [0u8; 16];
    rand::rngs::OsRng.fill_bytes(&mut bytes);
    hex_encode(&bytes)
}

pub(crate) fn parse_hex32(s: &str) -> Option<String> {
    let s = s.trim();
    if s.len() != 32 || !s.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    Some(s.to_ascii_lowercase())
}
