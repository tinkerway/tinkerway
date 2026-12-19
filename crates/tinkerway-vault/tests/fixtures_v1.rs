//! The committed format v1 test vaults (`fixtures/vault-v1/`) still open with
//! the reference Rust crate, and the broken ones still fail. The Swift package
//! checks the same files against `expected.json`.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use tinkerway_vault::{MasterKey, Vault};

fn fixtures() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/vault-v1")
}

fn key(file: &str) -> MasterKey {
    MasterKey::from_hex(&fs::read_to_string(fixtures().join(file)).unwrap()).unwrap()
}

/// Copy a fixture vault so opening it (which may create `notes/`) leaves the
/// repo untouched.
fn copy(name: &str) -> PathBuf {
    let nanos = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos();
    let dest = std::env::temp_dir().join(format!("tinkerway-fixture-{nanos}-{}", name.replace('/', "-")));
    copy_dir(&fixtures().join(name), &dest);
    dest
}

fn copy_dir(from: &Path, to: &Path) {
    fs::create_dir_all(to).unwrap();
    for entry in fs::read_dir(from).unwrap() {
        let entry = entry.unwrap();
        let target = to.join(entry.file_name());
        if entry.file_type().unwrap().is_dir() {
            copy_dir(&entry.path(), &target);
        } else {
            fs::copy(entry.path(), &target).unwrap();
        }
    }
}

#[test]
fn good_vaults_open_and_match_expected_ids() {
    for name in ["nested", "queued-only", "empty-tree", "legacy-payload"] {
        let dir = copy(name);
        let vault = Vault::open_with_key(&dir, key("test-key.hex")).unwrap();
        let expected = fs::read_to_string(fixtures().join(name).join("expected.json")).unwrap();
        let stream = vault.list_stream().unwrap();
        assert_eq!(stream.len(), expected.matches("\"capturedAt\"").count(), "{name}");
        for item in &stream {
            assert!(expected.contains(&format!("{{\"id\": \"{}\"", item.id)), "{name} {}", item.id);
            let note = vault.read_note(&item.id).unwrap();
            assert_eq!(note.raw_text, item.raw_text);
            if let Some(node_id) = item.node_id() {
                assert!(expected.contains(&format!("\"nodeId\": \"{node_id}\"")), "{name}");
            }
        }
        let tree = vault.list_tree().unwrap();
        for root in &tree {
            assert!(expected.contains(&format!("{{\"id\": \"{}\"", root.id)), "{name}");
        }
        let _ = fs::remove_dir_all(&dir);
    }
}

#[test]
fn tampered_note_fails_to_read() {
    let dir = copy("broken/tampered-note");
    let vault = Vault::open_with_key(&dir, key("test-key.hex")).unwrap();
    let stream = vault.list_stream().unwrap();
    assert_eq!(stream.len(), 2);
    assert!(vault.read_note(&stream[0].id).is_err());
    assert_eq!(vault.read_note(&stream[1].id).unwrap().raw_text, "this note is untouched");
    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn tampered_tree_fails_to_open() {
    let dir = copy("broken/tampered-tree");
    assert!(Vault::open_with_key(&dir, key("test-key.hex")).is_err());
    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn wrong_key_fails_to_open() {
    let dir = copy("broken/wrong-key");
    assert!(Vault::open_with_key(&dir, key("test-key.hex")).is_err());
    let vault = Vault::open_with_key(&dir, key("wrong-test-key.hex")).unwrap();
    assert_eq!(vault.list_tree().unwrap().len(), 1);
    let _ = fs::remove_dir_all(&dir);
}
