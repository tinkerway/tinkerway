//! Encrypted note vault — AES-256-GCM envelopes (`.tw`) + Keychain master key.
//!
//! Raw notes are immutable. The input stream lists every capture in order.
//! Derived nodes and nesting live in a separate encrypted tree index. No UI
//! dependency — the Tauri shell calls these APIs.

mod crypto;
mod error;
mod ids;
mod keystore;
mod migrate;
mod node;
mod note;
mod paths;
mod processor;
mod store;
mod stream;
mod tree;
mod util;

pub use crypto::{MasterKey, open as open_envelope, seal};
pub use error::VaultError;
pub use keystore::{KEYCHAIN_SERVICE, KEYCHAIN_USER, load_or_create_master_key};
pub use migrate::{LEGACY_WORKSPACE_DIR, migrate_legacy_workspace};
pub use node::{Node, NodeId, TreeNode};
pub use note::{Note, NoteId};
pub use paths::{app_data_dir, default_vault_root};
pub use processor::{DefaultNoteProcessor, NoteProcessor, ProcessOutput, title_from_body};
pub use store::Vault;
pub use stream::{StreamItem, StreamStatus};
