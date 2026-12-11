//! Vault store: append-only encrypted notes + encrypted node tree index.

use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::crypto::MasterKey;
use crate::error::VaultError;
use crate::keystore;
use crate::node::{Node, NodeId, TreeNode};
use crate::note::{self, Note, NoteId};
use crate::processor::NoteProcessor;
use crate::stream::{StreamItem, StreamStatus};
use crate::tree::NodeTree;
use crate::util::{now_unix, write_atomic};

const MANIFEST_NAME: &str = "manifest";
const NOTES_DIR: &str = "notes";
const MANIFEST_VERSION: u32 = 1;
const MANIFEST_MAGIC: &str = "TWMANIFEST";
const AEAD_ID: &str = "aes-256-gcm";
const NOTE_EXT: &str = "tw";

struct ManifestEntry {
    id: NoteId,
    captured_at: u64,
}

struct Manifest {
    version: u32,
    aead: String,
    notes: Vec<ManifestEntry>,
}

/// Unlocked vault handle. Holds the master key in memory for the session.
pub struct Vault {
    root: PathBuf,
    key: MasterKey,
    manifest: Manifest,
    tree: NodeTree,
}

impl Vault {
    /// Unlock the default vault root using the OS keychain master key.
    pub fn unlock_default() -> Result<Self, VaultError> {
        let root = crate::paths::default_vault_root().ok_or_else(|| {
            VaultError::Io(io::Error::new(
                io::ErrorKind::NotFound,
                "could not resolve Application Support / XDG data dir",
            ))
        })?;
        let key = keystore::load_or_create_master_key()?;
        Self::open_with_key(root, key)
    }

    /// Open (or create) a vault at `root` with an explicit master key.
    /// Prefer this in unit tests / Linux CI so Keychain is not required.
    pub fn open_with_key(root: impl Into<PathBuf>, key: MasterKey) -> Result<Self, VaultError> {
        let root = root.into();
        fs::create_dir_all(root.join(NOTES_DIR))?;
        let manifest = load_or_init_manifest(&root)?;
        let tree = NodeTree::load_or_empty(&root, &key)?;
        Ok(Self {
            root,
            key,
            manifest,
            tree,
        })
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    /// List captured notes newest-first. One decrypt per note.
    pub fn list_notes(&self) -> Result<Vec<Note>, VaultError> {
        let mut out = Vec::with_capacity(self.manifest.notes.len());
        for entry in &self.manifest.notes {
            match self.read_note(&entry.id) {
                Ok(note) => out.push(note),
                Err(_) => out.push(Note {
                    id: entry.id.clone(),
                    raw_text: String::new(),
                    captured_at: entry.captured_at,
                }),
            }
        }
        out.sort_by(|a, b| {
            b.captured_at
                .cmp(&a.captured_at)
                .then_with(|| a.id.as_str().cmp(b.id.as_str()))
        });
        Ok(out)
    }

    /// Captures that do not yet have a derived node.
    pub fn list_unprocessed(&self) -> Result<Vec<Note>, VaultError> {
        Ok(self
            .list_notes()?
            .into_iter()
            .filter(|n| self.tree.node_for_source(&n.id).is_none())
            .collect())
    }

    /// Full append-only input stream: every capture, oldest first.
    ///
    /// Converted notes stay in the stream as [`StreamStatus::Organized`]. Raw
    /// `.tw` files are only read — never moved or rewritten.
    pub fn list_stream(&self) -> Result<Vec<StreamItem>, VaultError> {
        let mut items = Vec::with_capacity(self.manifest.notes.len());
        for (index, entry) in self.manifest.notes.iter().enumerate() {
            let note = match self.read_note(&entry.id) {
                Ok(note) => note,
                Err(_) => Note {
                    id: entry.id.clone(),
                    raw_text: String::new(),
                    captured_at: entry.captured_at,
                },
            };
            let status = match self.tree.node_for_source(&note.id) {
                Some(node) => StreamStatus::Organized {
                    node_id: node.id.clone(),
                    title: node.title.clone(),
                },
                None => StreamStatus::Queued,
            };
            items.push((
                index,
                StreamItem {
                    id: note.id,
                    raw_text: note.raw_text,
                    captured_at: note.captured_at,
                    status,
                },
            ));
        }
        items.sort_by(|a, b| {
            a.1.captured_at
                .cmp(&b.1.captured_at)
                .then(a.0.cmp(&b.0))
        });
        Ok(items.into_iter().map(|(_, item)| item).collect())
    }

    pub fn read_note(&self, id: &NoteId) -> Result<Note, VaultError> {
        if !self.manifest.notes.iter().any(|n| n.id == *id) {
            return Err(VaultError::NoteNotFound);
        }
        let path = self.note_path(id);
        if !path.is_file() {
            return Err(VaultError::NoteNotFound);
        }
        let envelope = fs::read(path)?;
        let plaintext = crate::crypto::open(&self.key, &envelope)?;
        let captured_at = self
            .manifest
            .notes
            .iter()
            .find(|n| n.id == *id)
            .map(|n| n.captured_at)
            .unwrap_or(0);
        note::decode_note(id, captured_at, &plaintext)
    }

    /// Capture raw text verbatim into a new `.tw` envelope. Never rewritten.
    pub fn capture_note(&mut self, raw_text: &str) -> Result<NoteId, VaultError> {
        note::reject_empty(raw_text)?;
        let id = NoteId::generate();
        let captured_at = now_unix()?;
        let note = Note {
            id: id.clone(),
            raw_text: raw_text.to_string(),
            captured_at,
        };
        self.write_new_note(&note)?;
        self.manifest.notes.push(ManifestEntry {
            id: id.clone(),
            captured_at,
        });
        save_manifest(&self.root, &self.manifest)?;
        Ok(id)
    }

    /// Alias used by legacy migrate. Same as [`Self::capture_note`].
    pub fn create_note(&mut self, body: &str) -> Result<NoteId, VaultError> {
        self.capture_note(body)
    }

    /// Single-pass conversion: derive a root node from an immutable note.
    /// Idempotent — a note already in the tree returns its existing node.
    pub fn process_note(
        &mut self,
        note_id: &NoteId,
        processor: &dyn NoteProcessor,
    ) -> Result<NodeId, VaultError> {
        if let Some(existing) = self.tree.node_for_source(note_id) {
            return Ok(existing.id.clone());
        }
        self.derive_node(note_id, None, processor)
    }

    /// Capture a new note, convert it, and attach it as an ordered child.
    pub fn add_subnode(
        &mut self,
        parent_id: &NodeId,
        raw_text: &str,
        processor: &dyn NoteProcessor,
    ) -> Result<NodeId, VaultError> {
        if self.tree.get(parent_id).is_none() {
            return Err(VaultError::NodeNotFound);
        }
        let note_id = self.capture_note(raw_text)?;
        self.derive_node(&note_id, Some(parent_id), processor)
    }

    pub fn reparent_node(
        &mut self,
        node_id: &NodeId,
        new_parent_id: Option<&NodeId>,
    ) -> Result<(), VaultError> {
        self.tree.reparent(node_id, new_parent_id)?;
        self.tree.save(&self.root, &self.key)
    }

    pub fn list_tree(&self) -> Result<Vec<TreeNode>, VaultError> {
        self.tree.forest()
    }

    pub fn get_node(&self, id: &NodeId) -> Result<Node, VaultError> {
        self.tree.get(id).cloned().ok_or(VaultError::NodeNotFound)
    }

    /// Immutable source note for a derived node.
    pub fn get_source(&self, node_id: &NodeId) -> Result<Note, VaultError> {
        let node = self.tree.get(node_id).ok_or(VaultError::NodeNotFound)?;
        self.read_note(&node.source_note_id)
    }

    fn derive_node(
        &mut self,
        note_id: &NoteId,
        parent_id: Option<&NodeId>,
        processor: &dyn NoteProcessor,
    ) -> Result<NodeId, VaultError> {
        let note = self.read_note(note_id)?;
        let output = processor.process(&note)?;
        let node = Node {
            id: NodeId::generate(),
            title: output.title,
            parent_id: parent_id.cloned(),
            child_ids: Vec::new(),
            source_note_id: note.id,
            created_at: now_unix()?,
        };
        let id = node.id.clone();
        self.tree.insert(node)?;
        self.tree.save(&self.root, &self.key)?;
        Ok(id)
    }

    fn note_path(&self, id: &NoteId) -> PathBuf {
        self.root
            .join(NOTES_DIR)
            .join(format!("{}.{NOTE_EXT}", id.as_str()))
    }

    fn write_new_note(&self, note: &Note) -> Result<(), VaultError> {
        let path = self.note_path(&note.id);
        if path.exists() {
            return Err(VaultError::Io(io::Error::new(
                io::ErrorKind::AlreadyExists,
                "note file already exists",
            )));
        }
        let plaintext = note::encode_note(note);
        let envelope = crate::crypto::seal(&self.key, &plaintext)?;
        write_atomic(&path, &envelope)
    }
}

fn load_or_init_manifest(root: &Path) -> Result<Manifest, VaultError> {
    let path = root.join(MANIFEST_NAME);
    if !path.exists() {
        let manifest = Manifest {
            version: MANIFEST_VERSION,
            aead: AEAD_ID.into(),
            notes: Vec::new(),
        };
        save_manifest(root, &manifest)?;
        return Ok(manifest);
    }
    let text = fs::read_to_string(&path)?;
    parse_manifest(&text)
}

fn save_manifest(root: &Path, manifest: &Manifest) -> Result<(), VaultError> {
    write_atomic(&root.join(MANIFEST_NAME), render_manifest(manifest).as_bytes())
}

fn render_manifest(manifest: &Manifest) -> String {
    let mut out = format!(
        "{MANIFEST_MAGIC} {} {}\n",
        manifest.version, manifest.aead
    );
    for n in &manifest.notes {
        out.push_str(&format!("{} {}\n", n.id.as_str(), n.captured_at));
    }
    out
}

fn parse_manifest(text: &str) -> Result<Manifest, VaultError> {
    let mut lines = text.lines().filter(|l| !l.trim().is_empty());
    let header = lines
        .next()
        .ok_or_else(|| VaultError::CorruptManifest("empty manifest".into()))?;
    let mut parts = header.split_whitespace();
    let magic = parts
        .next()
        .ok_or_else(|| VaultError::CorruptManifest("missing magic".into()))?;
    if magic != MANIFEST_MAGIC {
        return Err(VaultError::CorruptManifest(format!("bad magic {magic}")));
    }
    let version: u32 = parts
        .next()
        .ok_or_else(|| VaultError::CorruptManifest("missing version".into()))?
        .parse()
        .map_err(|_| VaultError::CorruptManifest("bad version".into()))?;
    let aead = parts
        .next()
        .ok_or_else(|| VaultError::CorruptManifest("missing aead".into()))?;
    if aead != AEAD_ID {
        return Err(VaultError::CorruptManifest(format!("unsupported aead {aead}")));
    }
    let mut notes = Vec::new();
    for line in lines {
        let mut cols = line.split_whitespace();
        let id_str = cols
            .next()
            .ok_or_else(|| VaultError::CorruptManifest("note missing id".into()))?;
        let captured_at = cols.next().and_then(|s| s.parse().ok()).unwrap_or(0);
        notes.push(ManifestEntry {
            id: NoteId::parse(id_str)?,
            captured_at,
        });
    }
    Ok(Manifest {
        version,
        aead: aead.to_string(),
        notes,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::MasterKey;
    use crate::processor::DefaultNoteProcessor;
    use crate::tree::TREE_FILE;
    use std::env;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_vault() -> PathBuf {
        let mut dir = env::temp_dir();
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        dir.push(format!("tinkerway-vault-test-{nanos}"));
        dir
    }

    fn note_file(root: &Path, id: &NoteId) -> PathBuf {
        root.join(NOTES_DIR).join(format!("{}.{NOTE_EXT}", id.as_str()))
    }

    #[test]
    fn capture_is_verbatim_and_immutable() {
        let dir = temp_vault();
        let key = MasterKey::generate();
        let mut vault = Vault::open_with_key(&dir, key.clone()).unwrap();
        let processor = DefaultNoteProcessor;
        let raw = "  keep  this\nexactly\n";
        let id = vault.capture_note(raw).unwrap();
        let path = note_file(&dir, &id);
        let before = fs::read(&path).unwrap();
        assert!(before.starts_with(b"TW01"));
        assert!(!String::from_utf8_lossy(&before).contains("keep  this"));

        let note = vault.read_note(&id).unwrap();
        assert_eq!(note.raw_text, raw);

        let node_id = vault.process_note(&id, &processor).unwrap();
        vault
            .add_subnode(&node_id, "child thought", &processor)
            .unwrap();
        let child = &vault.list_tree().unwrap()[0].children[0];
        vault.reparent_node(&child.id, None).unwrap();
        vault.get_source(&node_id).unwrap();

        let after = fs::read(&path).unwrap();
        assert_eq!(before, after);
        assert!(path.is_file());
        assert_eq!(vault.read_note(&id).unwrap().raw_text, raw);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn process_is_deterministic_and_idempotent() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let processor = DefaultNoteProcessor;
        let id = vault
            .capture_note("  Meet  on 2024-1-5 about rust")
            .unwrap();
        let a = vault.process_note(&id, &processor).unwrap();
        let b = vault.process_note(&id, &processor).unwrap();
        assert_eq!(a, b);
        let node = vault.get_node(&a).unwrap();
        assert_eq!(node.title, "Meet on 2024-01-05 about rust");
        assert_eq!(node.source_note_id, id);
        assert!(node.parent_id.is_none());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn nesting_keeps_child_order() {
        let dir = temp_vault();
        let key = MasterKey::generate();
        let mut vault = Vault::open_with_key(&dir, key.clone()).unwrap();
        let p = DefaultNoteProcessor;
        let root = vault.capture_note("Project").unwrap();
        let root_node = vault.process_note(&root, &p).unwrap();
        let a = vault.add_subnode(&root_node, "first child", &p).unwrap();
        let b = vault.add_subnode(&root_node, "second child", &p).unwrap();
        let c = vault.add_subnode(&root_node, "third child", &p).unwrap();
        drop(vault);
        let vault = Vault::open_with_key(&dir, key).unwrap();
        let forest = vault.list_tree().unwrap();
        assert_eq!(forest.len(), 1);
        let kids: Vec<_> = forest[0]
            .children
            .iter()
            .map(|n| (n.id.clone(), n.title.as_str()))
            .collect();
        assert_eq!(
            kids,
            vec![
                (a.clone(), "first child"),
                (b.clone(), "second child"),
                (c.clone(), "third child"),
            ]
        );
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn reparent_moves_node_and_preserves_source() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let p = DefaultNoteProcessor;
        let left_note = vault.capture_note("Left").unwrap();
        let left = vault.process_note(&left_note, &p).unwrap();
        let right_note = vault.capture_note("Right").unwrap();
        let right = vault.process_note(&right_note, &p).unwrap();
        let child = vault.add_subnode(&left, "move me", &p).unwrap();
        let source_before = vault.get_source(&child).unwrap();

        vault.reparent_node(&child, Some(&right)).unwrap();
        let forest = vault.list_tree().unwrap();
        assert!(forest.iter().find(|n| n.id == left).unwrap().children.is_empty());
        let right_node = forest.iter().find(|n| n.id == right).unwrap();
        assert_eq!(right_node.children.len(), 1);
        assert_eq!(right_node.children[0].id, child);
        assert_eq!(right_node.children[0].parent_id.as_ref(), Some(&right));

        let source_after = vault.get_source(&child).unwrap();
        assert_eq!(source_before, source_after);
        assert_eq!(source_after.raw_text, "move me");

        vault.reparent_node(&child, None).unwrap();
        let roots: Vec<_> = vault.list_tree().unwrap().into_iter().map(|n| n.id).collect();
        assert_eq!(roots, vec![left, right, child]);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn reparent_rejects_cycles() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let p = DefaultNoteProcessor;
        let root_note = vault.capture_note("Root").unwrap();
        let root = vault.process_note(&root_note, &p).unwrap();
        let child = vault.add_subnode(&root, "Child", &p).unwrap();
        let err = vault.reparent_node(&root, Some(&child)).unwrap_err();
        assert!(matches!(err, VaultError::Cycle));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn get_source_reads_immutable_raw_note() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let p = DefaultNoteProcessor;
        let raw = "Original words.\nNot the title.";
        let note_id = vault.capture_note(raw).unwrap();
        let node_id = vault.process_note(&note_id, &p).unwrap();
        let source = vault.get_source(&node_id).unwrap();
        assert_eq!(source.id, note_id);
        assert_eq!(source.raw_text, raw);
        assert_eq!(vault.get_node(&node_id).unwrap().title, "Original words.");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn unprocessed_inbox_then_convert() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let p = DefaultNoteProcessor;
        let a = vault.capture_note("inbox a").unwrap();
        let b = vault.capture_note("inbox b").unwrap();
        assert_eq!(vault.list_unprocessed().unwrap().len(), 2);
        vault.process_note(&a, &p).unwrap();
        let leftover: Vec<_> = vault
            .list_unprocessed()
            .unwrap()
            .into_iter()
            .map(|n| n.id)
            .collect();
        assert_eq!(leftover, vec![b]);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn stream_is_chronological_oldest_first() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let first = vault.capture_note("first capture").unwrap();
        let second = vault.capture_note("second capture").unwrap();
        let third = vault.capture_note("third capture").unwrap();

        let stream = vault.list_stream().unwrap();
        let ids: Vec<_> = stream.iter().map(|item| item.id.clone()).collect();
        assert_eq!(ids, vec![first, second, third]);
        assert!(stream.iter().all(|item| item.is_queued()));
        for window in stream.windows(2) {
            assert!(window[0].captured_at <= window[1].captured_at);
        }
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn stream_marks_queued_and_organized_with_node_link() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let p = DefaultNoteProcessor;
        let queued_id = vault.capture_note("still waiting").unwrap();
        let organized_id = vault
            .capture_note("  Meet  on 2024-1-5 about rust")
            .unwrap();
        let later_id = vault.capture_note("after the meeting").unwrap();
        let node_id = vault.process_note(&organized_id, &p).unwrap();

        let stream = vault.list_stream().unwrap();
        assert_eq!(stream.len(), 3);
        assert_eq!(stream[0].id, queued_id);
        assert_eq!(stream[0].raw_text, "still waiting");
        assert!(matches!(stream[0].status, StreamStatus::Queued));
        assert_eq!(stream[1].id, organized_id);
        assert_eq!(stream[1].raw_text, "  Meet  on 2024-1-5 about rust");
        match &stream[1].status {
            StreamStatus::Organized {
                node_id: linked,
                title,
            } => {
                assert_eq!(linked, &node_id);
                assert_eq!(title, "Meet on 2024-01-05 about rust");
            }
            StreamStatus::Queued => panic!("expected organized status"),
        }
        assert_eq!(stream[1].node_id(), Some(&node_id));
        assert_eq!(
            stream[1].node_title(),
            Some("Meet on 2024-01-05 about rust")
        );
        assert_eq!(stream[2].id, later_id);
        assert!(stream[2].is_queued());

        let leftover: Vec<_> = vault
            .list_unprocessed()
            .unwrap()
            .into_iter()
            .map(|n| n.id)
            .collect();
        assert_eq!(leftover.len(), 2);
        assert!(leftover.contains(&queued_id));
        assert!(leftover.contains(&later_id));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn stream_keeps_organized_items_and_nested_children() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let p = DefaultNoteProcessor;
        let parent_note = vault.capture_note("Project").unwrap();
        let parent_node = vault.process_note(&parent_note, &p).unwrap();
        let child_node = vault
            .add_subnode(&parent_node, "first child", &p)
            .unwrap();
        let child_source = vault.get_source(&child_node).unwrap();

        let stream = vault.list_stream().unwrap();
        assert_eq!(stream.len(), 2);
        assert_eq!(stream[0].id, parent_note);
        assert_eq!(stream[0].node_id(), Some(&parent_node));
        assert_eq!(stream[0].node_title(), Some("Project"));
        assert_eq!(stream[1].id, child_source.id);
        assert_eq!(stream[1].raw_text, "first child");
        assert_eq!(stream[1].node_id(), Some(&child_node));
        assert_eq!(stream[1].node_title(), Some("first child"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn listing_the_stream_does_not_rewrite_raw_notes() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let p = DefaultNoteProcessor;
        let raw = "  keep  this\nexactly\n";
        let id = vault.capture_note(raw).unwrap();
        let path = note_file(&dir, &id);
        let before = fs::read(&path).unwrap();

        let _ = vault.list_stream().unwrap();
        vault.process_note(&id, &p).unwrap();
        let stream = vault.list_stream().unwrap();
        assert_eq!(stream.len(), 1);
        assert_eq!(stream[0].raw_text, raw);
        assert!(!stream[0].is_queued());

        let after = fs::read(&path).unwrap();
        assert_eq!(before, after);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn tree_index_is_ciphertext_separate_from_notes() {
        let dir = temp_vault();
        let key = MasterKey::generate();
        let mut vault = Vault::open_with_key(&dir, key.clone()).unwrap();
        let p = DefaultNoteProcessor;
        let secret = vault.capture_note("secret tree title").unwrap();
        vault.process_note(&secret, &p).unwrap();
        let tree_bytes = fs::read(dir.join(TREE_FILE)).unwrap();
        assert!(tree_bytes.starts_with(b"TW01"));
        assert!(!tree_bytes.windows(6).any(|w| w == b"secret"));
        assert!(Vault::open_with_key(&dir, MasterKey::generate()).is_err());
        let reopened = Vault::open_with_key(&dir, key).unwrap();
        assert_eq!(reopened.list_tree().unwrap()[0].title, "secret tree title");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn rejects_empty() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        assert!(matches!(
            vault.capture_note("   "),
            Err(VaultError::EmptyBody)
        ));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn disk_is_ciphertext() {
        let dir = temp_vault();
        let key = MasterKey::generate();
        let mut vault = Vault::open_with_key(&dir, key.clone()).unwrap();
        let id = vault.capture_note("super secret content").unwrap();
        let path = note_file(&dir, &id);
        let bytes = fs::read(&path).unwrap();
        assert!(!bytes.windows(6).any(|w| w == b"secret"));

        let vault2 = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        assert!(vault2.read_note(&id).is_err());

        let _ = fs::remove_dir_all(&dir);
    }

    struct FailProcessor;

    impl NoteProcessor for FailProcessor {
        fn process(&self, _note: &Note) -> Result<crate::processor::ProcessOutput, VaultError> {
            Err(VaultError::Process("nope".into()))
        }
    }

    #[test]
    fn processor_error_does_not_write_a_node() {
        let dir = temp_vault();
        let mut vault = Vault::open_with_key(&dir, MasterKey::generate()).unwrap();
        let id = vault.capture_note("ok").unwrap();
        assert!(vault.process_note(&id, &FailProcessor).is_err());
        assert!(vault.list_tree().unwrap().is_empty());
        assert_eq!(vault.list_unprocessed().unwrap()[0].id, id);
        let _ = fs::remove_dir_all(&dir);
    }
}
