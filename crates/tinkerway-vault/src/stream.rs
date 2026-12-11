//! Append-only input stream: every capture, with organization status.
//!
//! Raw `.tw` notes never leave this history. Conversion only links a derived
//! node; it does not move or rewrite the source.

use crate::node::NodeId;
use crate::note::NoteId;

/// Whether a capture is still waiting or already linked to a derived node.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum StreamStatus {
    /// No derived node yet.
    Queued,
    /// Linked to the node produced from this capture.
    Organized { node_id: NodeId, title: String },
}

impl StreamStatus {
    pub fn is_queued(&self) -> bool {
        matches!(self, Self::Queued)
    }

    pub fn node_id(&self) -> Option<&NodeId> {
        match self {
            Self::Queued => None,
            Self::Organized { node_id, .. } => Some(node_id),
        }
    }

    pub fn node_title(&self) -> Option<&str> {
        match self {
            Self::Queued => None,
            Self::Organized { title, .. } => Some(title),
        }
    }
}

/// One row of the input stream: immutable note data plus organization status.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StreamItem {
    pub id: NoteId,
    pub raw_text: String,
    pub captured_at: u64,
    pub status: StreamStatus,
}

impl StreamItem {
    pub fn is_queued(&self) -> bool {
        self.status.is_queued()
    }

    pub fn node_id(&self) -> Option<&NodeId> {
        self.status.node_id()
    }

    pub fn node_title(&self) -> Option<&str> {
        self.status.node_title()
    }
}
