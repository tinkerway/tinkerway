//! Encrypted node tree index. Separate from raw `.tw` note files.

use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};

use crate::crypto::{self, MasterKey};
use crate::error::VaultError;
use crate::node::{Node, NodeId, TreeNode};
use crate::note::NoteId;
use crate::util::write_atomic;

pub(crate) const TREE_FILE: &str = "tree.tw";
const TREE_MAGIC: &str = "TWTREE";
const TREE_VERSION: u32 = 1;

#[derive(Debug, Clone, Default)]
pub(crate) struct NodeTree {
    nodes: HashMap<NodeId, Node>,
    root_ids: Vec<NodeId>,
}

impl NodeTree {
    pub(crate) fn empty() -> Self {
        Self::default()
    }

    pub(crate) fn load_or_empty(root: &Path, key: &MasterKey) -> Result<Self, VaultError> {
        let path = tree_path(root);
        if !path.is_file() {
            return Ok(Self::empty());
        }
        let envelope = fs::read(&path)?;
        let plaintext = crypto::open(key, &envelope)?;
        parse_tree(&plaintext)
    }

    pub(crate) fn save(&self, root: &Path, key: &MasterKey) -> Result<(), VaultError> {
        let plaintext = render_tree(self);
        let envelope = crypto::seal(key, &plaintext)?;
        write_atomic(&tree_path(root), &envelope)
    }

    pub(crate) fn get(&self, id: &NodeId) -> Option<&Node> {
        self.nodes.get(id)
    }

    pub(crate) fn node_for_source(&self, note_id: &NoteId) -> Option<&Node> {
        self.nodes
            .values()
            .find(|n| n.source_note_id == *note_id)
    }

    pub(crate) fn insert(&mut self, node: Node) -> Result<(), VaultError> {
        if self.nodes.contains_key(&node.id) {
            return Err(VaultError::CorruptTree("duplicate node id".into()));
        }
        if self.node_for_source(&node.source_note_id).is_some() {
            return Err(VaultError::CorruptTree(
                "source note already has a node".into(),
            ));
        }
        match &node.parent_id {
            None => {
                self.root_ids.push(node.id.clone());
            }
            Some(parent_id) => {
                let parent = self
                    .nodes
                    .get_mut(parent_id)
                    .ok_or(VaultError::NodeNotFound)?;
                parent.child_ids.push(node.id.clone());
            }
        }
        self.nodes.insert(node.id.clone(), node);
        Ok(())
    }

    pub(crate) fn reparent(
        &mut self,
        id: &NodeId,
        new_parent: Option<&NodeId>,
    ) -> Result<(), VaultError> {
        if !self.nodes.contains_key(id) {
            return Err(VaultError::NodeNotFound);
        }
        if new_parent == Some(id) {
            return Err(VaultError::Cycle);
        }
        if let Some(parent) = new_parent {
            if !self.nodes.contains_key(parent) {
                return Err(VaultError::NodeNotFound);
            }
            if self.is_ancestor(id, parent) {
                return Err(VaultError::Cycle);
            }
        }

        let current_parent = self.nodes.get(id).and_then(|n| n.parent_id.clone());
        if current_parent.as_ref() == new_parent {
            return Ok(());
        }

        self.detach(id);
        if let Some(parent_id) = new_parent {
            if let Some(parent) = self.nodes.get_mut(parent_id) {
                parent.child_ids.push(id.clone());
            }
        } else {
            self.root_ids.push(id.clone());
        }
        if let Some(node) = self.nodes.get_mut(id) {
            node.parent_id = new_parent.cloned();
        }
        Ok(())
    }

    pub(crate) fn forest(&self) -> Result<Vec<TreeNode>, VaultError> {
        let mut visiting = HashSet::new();
        self.root_ids
            .iter()
            .map(|id| self.build_entry(id, &mut visiting))
            .collect()
    }

    fn is_ancestor(&self, ancestor: &NodeId, node: &NodeId) -> bool {
        let mut cur = Some(node.clone());
        let mut guard = 0usize;
        while let Some(id) = cur {
            if &id == ancestor {
                return true;
            }
            cur = self.nodes.get(&id).and_then(|n| n.parent_id.clone());
            guard += 1;
            if guard > self.nodes.len() + 1 {
                return true;
            }
        }
        false
    }

    fn detach(&mut self, id: &NodeId) {
        let parent_id = self.nodes.get(id).and_then(|n| n.parent_id.clone());
        match parent_id {
            Some(pid) => {
                if let Some(parent) = self.nodes.get_mut(&pid) {
                    parent.child_ids.retain(|c| c != id);
                }
            }
            None => self.root_ids.retain(|r| r != id),
        }
    }

    fn build_entry(
        &self,
        id: &NodeId,
        visiting: &mut HashSet<NodeId>,
    ) -> Result<TreeNode, VaultError> {
        if !visiting.insert(id.clone()) {
            return Err(VaultError::CorruptTree("cycle in node tree".into()));
        }
        let node = self
            .nodes
            .get(id)
            .ok_or_else(|| VaultError::CorruptTree(format!("missing node {}", id.as_str())))?;
        let mut children = Vec::with_capacity(node.child_ids.len());
        for child_id in &node.child_ids {
            children.push(self.build_entry(child_id, visiting)?);
        }
        visiting.remove(id);
        Ok(TreeNode::from_node(node, children))
    }
}

fn tree_path(root: &Path) -> PathBuf {
    root.join(TREE_FILE)
}

fn render_tree(tree: &NodeTree) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(format!("{TREE_MAGIC} {TREE_VERSION}\n").as_bytes());
    let mut roots = String::from("R");
    for id in &tree.root_ids {
        roots.push(' ');
        roots.push_str(id.as_str());
    }
    roots.push('\n');
    out.extend_from_slice(roots.as_bytes());

    let mut ids: Vec<&NodeId> = tree.nodes.keys().collect();
    ids.sort_by(|a, b| a.as_str().cmp(b.as_str()));
    for id in ids {
        let node = &tree.nodes[id];
        let parent = node
            .parent_id
            .as_ref()
            .map(|p| p.as_str().to_string())
            .unwrap_or_else(|| "-".into());
        let mut line = format!(
            "N {} {} {} {} {}",
            node.id.as_str(),
            node.created_at,
            node.source_note_id.as_str(),
            parent,
            node.child_ids.len()
        );
        for child in &node.child_ids {
            line.push(' ');
            line.push_str(child.as_str());
        }
        line.push('\n');
        out.extend_from_slice(line.as_bytes());
        let title = node.title.as_bytes();
        out.extend_from_slice(format!("{}\n", title.len()).as_bytes());
        out.extend_from_slice(title);
        out.push(b'\n');
    }
    out
}

fn parse_tree(bytes: &[u8]) -> Result<NodeTree, VaultError> {
    let text = std::str::from_utf8(bytes)
        .map_err(|_| VaultError::CorruptTree("tree is not utf-8".into()))?;
    let mut cursor = 0usize;
    let header = read_line(text, &mut cursor)
        .ok_or_else(|| VaultError::CorruptTree("empty tree".into()))?;
    let mut header_parts = header.split_whitespace();
    let magic = header_parts
        .next()
        .ok_or_else(|| VaultError::CorruptTree("missing magic".into()))?;
    if magic != TREE_MAGIC {
        return Err(VaultError::CorruptTree(format!("bad magic {magic}")));
    }
    let version: u32 = header_parts
        .next()
        .ok_or_else(|| VaultError::CorruptTree("missing version".into()))?
        .parse()
        .map_err(|_| VaultError::CorruptTree("bad version".into()))?;
    if version != TREE_VERSION {
        return Err(VaultError::CorruptTree(format!(
            "unsupported tree version {version}"
        )));
    }

    let roots_line = read_line(text, &mut cursor)
        .ok_or_else(|| VaultError::CorruptTree("missing roots".into()))?;
    let mut root_parts = roots_line.split_whitespace();
    let tag = root_parts
        .next()
        .ok_or_else(|| VaultError::CorruptTree("missing roots tag".into()))?;
    if tag != "R" {
        return Err(VaultError::CorruptTree(format!("expected R, got {tag}")));
    }
    let mut root_ids = Vec::new();
    for id in root_parts {
        root_ids.push(NodeId::parse(id)?);
    }

    let mut nodes = HashMap::new();
    while cursor < text.len() {
        let line = match read_line(text, &mut cursor) {
            Some(l) if !l.trim().is_empty() => l,
            Some(_) => continue,
            None => break,
        };
        let mut cols = line.split_whitespace();
        let tag = cols
            .next()
            .ok_or_else(|| VaultError::CorruptTree("empty node line".into()))?;
        if tag != "N" {
            return Err(VaultError::CorruptTree(format!("expected N, got {tag}")));
        }
        let id = NodeId::parse(
            cols.next()
                .ok_or_else(|| VaultError::CorruptTree("node missing id".into()))?,
        )?;
        let created_at: u64 = cols
            .next()
            .ok_or_else(|| VaultError::CorruptTree("node missing created_at".into()))?
            .parse()
            .map_err(|_| VaultError::CorruptTree("bad created_at".into()))?;
        let source = NoteId::parse(
            cols.next()
                .ok_or_else(|| VaultError::CorruptTree("node missing source".into()))?,
        )?;
        let parent_raw = cols
            .next()
            .ok_or_else(|| VaultError::CorruptTree("node missing parent".into()))?;
        let parent_id = if parent_raw == "-" {
            None
        } else {
            Some(NodeId::parse(parent_raw)?)
        };
        let child_count: usize = cols
            .next()
            .ok_or_else(|| VaultError::CorruptTree("node missing child count".into()))?
            .parse()
            .map_err(|_| VaultError::CorruptTree("bad child count".into()))?;
        let mut child_ids = Vec::with_capacity(child_count);
        for _ in 0..child_count {
            let cid = cols
                .next()
                .ok_or_else(|| VaultError::CorruptTree("missing child id".into()))?;
            child_ids.push(NodeId::parse(cid)?);
        }
        if cols.next().is_some() {
            return Err(VaultError::CorruptTree("extra child ids".into()));
        }

        let len_line = read_line(text, &mut cursor)
            .ok_or_else(|| VaultError::CorruptTree("missing title length".into()))?;
        let title_len: usize = len_line
            .trim()
            .parse()
            .map_err(|_| VaultError::CorruptTree("bad title length".into()))?;
        if cursor + title_len > text.len() {
            return Err(VaultError::CorruptTree("title overruns tree".into()));
        }
        let title = text[cursor..cursor + title_len].to_string();
        cursor += title_len;
        if cursor < text.len() {
            if text.as_bytes()[cursor] != b'\n' {
                return Err(VaultError::CorruptTree("expected newline after title".into()));
            }
            cursor += 1;
        }

        nodes.insert(
            id.clone(),
            Node {
                id,
                title,
                parent_id,
                child_ids,
                source_note_id: source,
                created_at,
            },
        );
    }

    let tree = NodeTree { nodes, root_ids };
    tree.validate()?;
    Ok(tree)
}

impl NodeTree {
    fn validate(&self) -> Result<(), VaultError> {
        let mut seen_roots = HashSet::new();
        for id in &self.root_ids {
            if !seen_roots.insert(id.clone()) {
                return Err(VaultError::CorruptTree("duplicate root".into()));
            }
            let node = self
                .nodes
                .get(id)
                .ok_or_else(|| VaultError::CorruptTree("root missing node".into()))?;
            if node.parent_id.is_some() {
                return Err(VaultError::CorruptTree("root has a parent".into()));
            }
        }
        for (id, node) in &self.nodes {
            if node.id != *id {
                return Err(VaultError::CorruptTree("node id mismatch".into()));
            }
            match &node.parent_id {
                None => {
                    if !self.root_ids.contains(id) {
                        return Err(VaultError::CorruptTree("orphan root node".into()));
                    }
                }
                Some(pid) => {
                    let parent = self
                        .nodes
                        .get(pid)
                        .ok_or_else(|| VaultError::CorruptTree("parent missing".into()))?;
                    if !parent.child_ids.contains(id) {
                        return Err(VaultError::CorruptTree(
                            "parent child_ids missing node".into(),
                        ));
                    }
                }
            }
            for child in &node.child_ids {
                let child_node = self
                    .nodes
                    .get(child)
                    .ok_or_else(|| VaultError::CorruptTree("child missing".into()))?;
                if child_node.parent_id.as_ref() != Some(id) {
                    return Err(VaultError::CorruptTree("child parent_id mismatch".into()));
                }
            }
        }
        Ok(())
    }
}

fn read_line<'a>(text: &'a str, cursor: &mut usize) -> Option<&'a str> {
    if *cursor >= text.len() {
        return None;
    }
    let rest = &text[*cursor..];
    match rest.find('\n') {
        Some(i) => {
            let line = &rest[..i];
            *cursor += i + 1;
            Some(line)
        }
        None => {
            let line = rest;
            *cursor = text.len();
            Some(line)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::note::NoteId;

    fn sample() -> (NodeTree, NodeId, NodeId) {
        let parent = Node {
            id: NodeId::generate(),
            title: "Parent".into(),
            parent_id: None,
            child_ids: Vec::new(),
            source_note_id: NoteId::generate(),
            created_at: 10,
        };
        let child = Node {
            id: NodeId::generate(),
            title: "Child\nwith newline".into(),
            parent_id: Some(parent.id.clone()),
            child_ids: Vec::new(),
            source_note_id: NoteId::generate(),
            created_at: 11,
        };
        let parent_id = parent.id.clone();
        let child_id = child.id.clone();
        let mut tree = NodeTree::empty();
        tree.insert(parent).unwrap();
        tree.insert(child).unwrap();
        (tree, parent_id, child_id)
    }

    #[test]
    fn render_parse_roundtrip_keeps_order_and_newlines() {
        let (tree, parent_id, child_id) = sample();
        let bytes = render_tree(&tree);
        let parsed = parse_tree(&bytes).unwrap();
        assert_eq!(parsed.root_ids, vec![parent_id.clone()]);
        assert_eq!(
            parsed.get(&parent_id).unwrap().child_ids,
            vec![child_id.clone()]
        );
        assert_eq!(
            parsed.get(&child_id).unwrap().title,
            "Child\nwith newline"
        );
        let forest = parsed.forest().unwrap();
        assert_eq!(forest.len(), 1);
        assert_eq!(forest[0].children.len(), 1);
        assert_eq!(forest[0].children[0].id, child_id);
    }

    #[test]
    fn reparent_to_root_and_back() {
        let (mut tree, parent_id, child_id) = sample();
        tree.reparent(&child_id, None).unwrap();
        assert_eq!(tree.root_ids, vec![parent_id.clone(), child_id.clone()]);
        assert!(tree.get(&parent_id).unwrap().child_ids.is_empty());
        tree.reparent(&child_id, Some(&parent_id)).unwrap();
        assert_eq!(tree.root_ids, vec![parent_id.clone()]);
        assert_eq!(tree.get(&parent_id).unwrap().child_ids, vec![child_id]);
    }

    #[test]
    fn rejects_cycle() {
        let (mut tree, parent_id, child_id) = sample();
        let err = tree.reparent(&parent_id, Some(&child_id)).unwrap_err();
        assert!(matches!(err, VaultError::Cycle));
    }
}
