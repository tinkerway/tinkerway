//! Vault errors — IO, crypto, keystore, and domain failures.

use std::fmt;
use std::io;

use crate::crypto::CryptoError;
use crate::keystore::KeystoreError;

#[derive(Debug)]
pub enum VaultError {
    Io(io::Error),
    Crypto(CryptoError),
    Keystore(KeystoreError),
    CorruptManifest(String),
    CorruptTree(String),
    InvalidNoteId,
    InvalidNodeId,
    NoteNotFound,
    NodeNotFound,
    EmptyBody,
    Cycle,
    Process(String),
}

impl fmt::Display for VaultError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(e) => write!(f, "{e}"),
            Self::Crypto(e) => write!(f, "{e}"),
            Self::Keystore(e) => write!(f, "{e}"),
            Self::CorruptManifest(msg) => write!(f, "corrupt manifest: {msg}"),
            Self::CorruptTree(msg) => write!(f, "corrupt node tree: {msg}"),
            Self::InvalidNoteId => write!(f, "invalid note id"),
            Self::InvalidNodeId => write!(f, "invalid node id"),
            Self::NoteNotFound => write!(f, "note not found"),
            Self::NodeNotFound => write!(f, "node not found"),
            Self::EmptyBody => write!(f, "note body is empty"),
            Self::Cycle => write!(f, "reparent would create a cycle"),
            Self::Process(msg) => write!(f, "process failed: {msg}"),
        }
    }
}

impl std::error::Error for VaultError {}

impl From<io::Error> for VaultError {
    fn from(value: io::Error) -> Self {
        Self::Io(value)
    }
}

impl From<CryptoError> for VaultError {
    fn from(value: CryptoError) -> Self {
        Self::Crypto(value)
    }
}

impl From<KeystoreError> for VaultError {
    fn from(value: KeystoreError) -> Self {
        Self::Keystore(value)
    }
}
