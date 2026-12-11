//! Immutable raw notes. Captured `.tw` envelopes are never rewritten.

use crate::crypto::CryptoError;
use crate::error::VaultError;
use crate::ids::{generate_hex32, parse_hex32};

const NOTE_MAGIC: &[u8; 4] = b"NTE1";

/// Opaque note id (32 hex chars from 16 random bytes).
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct NoteId(String);

impl NoteId {
    pub fn generate() -> Self {
        Self(generate_hex32())
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }

    pub fn parse(s: &str) -> Result<Self, VaultError> {
        parse_hex32(s)
            .map(Self)
            .ok_or(VaultError::InvalidNoteId)
    }
}

impl std::fmt::Display for NoteId {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

/// Captured text, stored verbatim. Never mutated after capture.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Note {
    pub id: NoteId,
    pub raw_text: String,
    pub captured_at: u64,
}

/// Encode `id`, `raw_text`, and `captured_at` for the ciphertext payload.
pub(crate) fn encode_note(note: &Note) -> Vec<u8> {
    let id_bytes = note.id.as_str().as_bytes();
    let text_bytes = note.raw_text.as_bytes();
    let mut out = Vec::with_capacity(4 + 32 + 8 + text_bytes.len());
    out.extend_from_slice(NOTE_MAGIC);
    debug_assert_eq!(id_bytes.len(), 32);
    out.extend_from_slice(id_bytes);
    out.extend_from_slice(&note.captured_at.to_be_bytes());
    out.extend_from_slice(text_bytes);
    out
}

/// Decode a note payload. Accepts current `NTE1` envelopes and Demo v1
/// `title_len | title | body` payloads (body becomes `raw_text`).
pub(crate) fn decode_note(
    id: &NoteId,
    captured_at: u64,
    bytes: &[u8],
) -> Result<Note, VaultError> {
    if bytes.starts_with(NOTE_MAGIC) {
        return decode_nte1(id, bytes);
    }
    decode_legacy(id, captured_at, bytes)
}

fn decode_nte1(expected_id: &NoteId, bytes: &[u8]) -> Result<Note, VaultError> {
    // magic(4) + id(32) + captured_at(8) + raw_text
    if bytes.len() < 4 + 32 + 8 {
        return Err(VaultError::Crypto(CryptoError::InvalidEnvelope));
    }
    let id_str = std::str::from_utf8(&bytes[4..36])
        .map_err(|_| VaultError::Crypto(CryptoError::InvalidEnvelope))?;
    let id = NoteId::parse(id_str)?;
    if &id != expected_id {
        return Err(VaultError::Crypto(CryptoError::InvalidEnvelope));
    }
    let captured_at = u64::from_be_bytes(
        bytes[36..44]
            .try_into()
            .map_err(|_| VaultError::Crypto(CryptoError::InvalidEnvelope))?,
    );
    let raw_text = std::str::from_utf8(&bytes[44..])
        .map_err(|_| VaultError::Crypto(CryptoError::InvalidEnvelope))?
        .to_string();
    Ok(Note {
        id,
        raw_text,
        captured_at,
    })
}

fn decode_legacy(id: &NoteId, captured_at: u64, bytes: &[u8]) -> Result<Note, VaultError> {
    if bytes.len() < 4 {
        return Err(VaultError::Crypto(CryptoError::InvalidEnvelope));
    }
    let title_len = u32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]) as usize;
    if 4 + title_len > bytes.len() {
        return Err(VaultError::Crypto(CryptoError::InvalidEnvelope));
    }
    let _title = std::str::from_utf8(&bytes[4..4 + title_len])
        .map_err(|_| VaultError::Crypto(CryptoError::InvalidEnvelope))?;
    let raw_text = std::str::from_utf8(&bytes[4 + title_len..])
        .map_err(|_| VaultError::Crypto(CryptoError::InvalidEnvelope))?
        .to_string();
    Ok(Note {
        id: id.clone(),
        raw_text,
        captured_at,
    })
}

pub(crate) fn reject_empty(raw_text: &str) -> Result<(), VaultError> {
    if raw_text.chars().all(char::is_whitespace) {
        return Err(VaultError::EmptyBody);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nte1_round_trip_preserves_verbatim_text() {
        let note = Note {
            id: NoteId::generate(),
            raw_text: "  keep  spaces\nand trailing\n".into(),
            captured_at: 1_700_000_000,
        };
        let bytes = encode_note(&note);
        assert!(bytes.starts_with(NOTE_MAGIC));
        let decoded = decode_note(&note.id, 0, &bytes).unwrap();
        assert_eq!(decoded, note);
    }

    #[test]
    fn legacy_payload_reads_body_as_raw_text() {
        let id = NoteId::generate();
        let title = "Hello world";
        let body = "Hello world\n\nMore markdown here.";
        let title_bytes = title.as_bytes();
        let mut bytes = Vec::new();
        bytes.extend_from_slice(&(title_bytes.len() as u32).to_be_bytes());
        bytes.extend_from_slice(title_bytes);
        bytes.extend_from_slice(body.as_bytes());
        let note = decode_note(&id, 42, &bytes).unwrap();
        assert_eq!(note.id, id);
        assert_eq!(note.raw_text, body);
        assert_eq!(note.captured_at, 42);
    }

    #[test]
    fn mismatched_id_is_corrupt() {
        let note = Note {
            id: NoteId::generate(),
            raw_text: "x".into(),
            captured_at: 1,
        };
        let bytes = encode_note(&note);
        let other = NoteId::generate();
        assert!(decode_note(&other, 1, &bytes).is_err());
    }
}
