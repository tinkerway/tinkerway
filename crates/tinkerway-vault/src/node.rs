//! Derived nodes. Structure lives in the encrypted tree index, not in `.tw` files.

use crate::error::VaultError;
use crate::ids::{generate_hex32, parse_hex32};
use crate::note::NoteId;

/// Opaque node id (32 hex chars from 16 random bytes).
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct NodeId(String);

impl NodeId {
    pub fn generate() -> Self {
        Self(generate_hex32())
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }

    pub fn parse(s: &str) -> Result<Self, VaultError> {
        parse_hex32(s)
            .map(Self)
            .ok_or(VaultError::InvalidNodeId)
    }
}

impl std::fmt::Display for NodeId {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

/// Derived view of a captured note, with ordered nesting.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Node {
    pub id: NodeId,
    pub title: String,
    pub parent_id: Option<NodeId>,
    pub child_ids: Vec<NodeId>,
    pub source_note_id: NoteId,
    pub created_at: u64,
}

/// Nested tree row for listing. `children` follows `child_ids` order.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TreeNode {
    pub id: NodeId,
    pub title: String,
    pub parent_id: Option<NodeId>,
    pub child_ids: Vec<NodeId>,
    pub source_note_id: NoteId,
    pub created_at: u64,
    pub children: Vec<TreeNode>,
}

impl TreeNode {
    pub fn from_node(node: &Node, children: Vec<TreeNode>) -> Self {
        Self {
            id: node.id.clone(),
            title: node.title.clone(),
            parent_id: node.parent_id.clone(),
            child_ids: node.child_ids.clone(),
            source_note_id: node.source_note_id.clone(),
            created_at: node.created_at,
            children,
        }
    }
}
